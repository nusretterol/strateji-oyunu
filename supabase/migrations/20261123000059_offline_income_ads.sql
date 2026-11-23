-- Çevrimdışı kazanç ve ödüllü reklamlar.
-- * Oyuncu en az 1 saat uzak kalıp dönünce seviyesine göre çevrimdışı kazanç alır (en fazla 8 saatlik).
-- * Ödüllü reklam: çevrimdışı kazancı bir kez 2 katına çıkarır ya da süren stat eğitimini kısaltır.
--   Ödülü sunucu verir: AdMob sunucu doğrulaması (admob-ssv kenar fonksiyonu, imzalı) ya da beta süresince
--   ad_trust_client = 1 iken istemcinin bildirimi. Aynı reklam (nonce / transaction_id) iki kez ödül vermez,
--   günlük sınırlar game_config'te.

insert into public.game_config (key, value, note) values
  ('offline_min_hours', 1, 'çevrimdışı kazanç için en az uzak kalma (saat)'),
  ('offline_max_hours', 8, 'çevrimdışı kazancın en fazla sayılan saati'),
  ('offline_money_base', 3000, 'çevrimdışı kazanç: saat başına taban para'),
  ('offline_money_per_level', 300, 'çevrimdışı kazanç: seviye başına saatlik ek'),
  ('ad_perk_minutes', 30, 'reklam: stat eğitiminden düşülen dakika'),
  ('ad_perk_daily', 5, 'reklam: günlük stat hızlandırma hakkı'),
  ('ad_offline_daily', 3, 'reklam: günlük çevrimdışı 2x hakkı'),
  ('ad_trust_client', 1, 'beta: istemcinin reklam bildirimini kabul et (0 = yalnız sunucu doğrulaması)')
on conflict (key) do nothing;

create table if not exists public.offline_income (
  id bigint generated always as identity primary key,
  player_id uuid not null references public.players (id) on delete cascade,
  amount bigint not null,
  hours numeric(4, 1) not null,
  doubled_at timestamptz,
  created_at timestamptz not null default now()
);
create index if not exists offline_income_player_idx on public.offline_income (player_id, created_at desc);
alter table public.offline_income enable row level security;
revoke all on public.offline_income from anon, authenticated;

create table if not exists public.ad_rewards (
  id bigint generated always as identity primary key,
  player_id uuid not null references public.players (id) on delete cascade,
  kind text not null check (kind in ('offline', 'perk')),
  ref bigint,
  nonce text not null,
  transaction_id text unique,
  source text not null check (source in ('ssv', 'client')),
  created_at timestamptz not null default now(),
  unique (player_id, nonce)
);
create index if not exists ad_rewards_player_idx on public.ad_rewards (player_id, kind, created_at desc);
alter table public.ad_rewards enable row level security;
revoke all on public.ad_rewards from anon, authenticated;


-- Uzak kalınan süreye göre çevrimdışı kazanç (away_report çağırır)
create or replace function private.grant_offline_income(p_player uuid, p_since timestamptz)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_hours numeric := extract(epoch from now() - p_since) / 3600.0;
  v_level integer;
  v_amount bigint;
  v_id bigint;
begin
  if p_since is null or v_hours < coalesce(private.cfg('offline_min_hours'), 1) then
    return null;
  end if;
  v_hours := round(least(v_hours, coalesce(private.cfg('offline_max_hours'), 8)), 1);
  select level into v_level from public.players where id = p_player;
  v_amount := floor(v_hours * (coalesce(private.cfg('offline_money_base'), 3000) + v_level * coalesce(private.cfg('offline_money_per_level'), 300)));
  if v_amount <= 0 then
    return null;
  end if;
  insert into public.offline_income (player_id, amount, hours) values (p_player, v_amount, v_hours) returning id into v_id;
  perform private.change_balance(p_player, 'money', v_amount, 'offline_income', jsonb_build_object('offline', v_id, 'hours', v_hours));
  return jsonb_build_object('id', v_id, 'amount', v_amount, 'hours', v_hours);
end;
$$;

-- Ödülü verir (SSV ve istemci yolu ortak). Aynı nonce / işlem iki kez sayılmaz.
create or replace function private.grant_ad_reward(p_player uuid, p_kind text, p_ref bigint, p_nonce text, p_tx text, p_source text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_day timestamptz := date_trunc('day', now() at time zone 'Europe/Istanbul') at time zone 'Europe/Istanbul';
  o public.offline_income;
  v_end timestamptz;
begin
  if p_player is null or p_nonce is null or char_length(p_nonce) not between 8 and 64 then
    raise exception 'geçersiz reklam kaydı' using errcode = 'P0001';
  end if;
  perform 1 from public.players where id = p_player for update;
  if not found then
    raise exception 'oyuncu bulunamadı';
  end if;
  if exists (select 1 from public.ad_rewards where player_id = p_player and nonce = p_nonce)
     or (p_tx is not null and exists (select 1 from public.ad_rewards where transaction_id = p_tx)) then
    return jsonb_build_object('granted', true, 'already', true);
  end if;
  if (select count(*) from public.ad_rewards where player_id = p_player and kind = p_kind and created_at >= v_day)
     >= coalesce(private.cfg(case p_kind when 'perk' then 'ad_perk_daily' else 'ad_offline_daily' end), 0) then
    raise exception 'bugünkü reklam hakkın bitti' using errcode = 'P0001';
  end if;
  if p_kind = 'offline' then
    select * into o from public.offline_income where id = p_ref and player_id = p_player for update;
    if not found or o.doubled_at is not null or o.created_at < now() - interval '1 day' then
      raise exception 'bu kazanç artık katlanamaz' using errcode = 'P0001';
    end if;
    perform private.change_balance(p_player, 'money', o.amount, 'ad_offline_double', jsonb_build_object('offline', o.id));
    update public.offline_income set doubled_at = now() where id = o.id;
  elsif p_kind = 'perk' then
    update public.perk_training set ends_at = greatest(now(), ends_at - make_interval(mins => coalesce(private.cfg('ad_perk_minutes'), 30)::integer))
      where player_id = p_player returning ends_at into v_end;
    if v_end is null then
      raise exception 'süren stat eğitimin yok' using errcode = 'P0001';
    end if;
    if v_end <= now() then
      perform private.complete_perk(p_player);
    end if;
  else
    raise exception 'geçersiz ödül' using errcode = 'P0001';
  end if;
  insert into public.ad_rewards (player_id, kind, ref, nonce, transaction_id, source)
    values (p_player, p_kind, p_ref, p_nonce, p_tx, p_source);
  return jsonb_build_object('granted', true, 'kind', p_kind,
    'amount', case when p_kind = 'offline' then o.amount end, 'ends_at', v_end);
end;
$$;

-- AdMob sunucu doğrulaması (yalnız kenar fonksiyonu, servis rolüyle çağırır)
create or replace function public.ssv_grant_ad_reward(p_user uuid, p_custom text, p_tx text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  c jsonb;
begin
  begin
    c := p_custom::jsonb;
  exception when others then
    return jsonb_build_object('granted', false, 'error', 'custom_data');
  end;
  return private.grant_ad_reward(p_user, c ->> 'k', nullif(c ->> 'r', '')::bigint, c ->> 'n', p_tx, 'ssv');
exception when others then
  return jsonb_build_object('granted', false, 'error', sqlerrm);
end;
$$;
revoke all on function public.ssv_grant_ad_reward(uuid, text, text) from public, anon, authenticated;
grant execute on function public.ssv_grant_ad_reward(uuid, text, text) to service_role;

-- İstemci: reklam bitti. Beta süresince ödülü hemen verir; değilse sunucu doğrulamasını bekler.
create or replace function public.claim_ad_reward(p_kind text, p_ref bigint, p_nonce text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if exists (select 1 from public.ad_rewards where player_id = v_uid and nonce = p_nonce) then
    return jsonb_build_object('granted', true, 'already', true);
  end if;
  if coalesce(private.cfg('ad_trust_client'), 0) = 0 then
    return jsonb_build_object('granted', false, 'pending', true);
  end if;
  return private.grant_ad_reward(v_uid, p_kind, p_ref, p_nonce, null, 'client');
end;
$$;

-- Reklam hakları (ekranlarda kalan hakkı göstermek için)
create or replace function public.ad_offers()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_day timestamptz := date_trunc('day', now() at time zone 'Europe/Istanbul') at time zone 'Europe/Istanbul';
begin
  return jsonb_build_object(
    'perk_minutes', coalesce(private.cfg('ad_perk_minutes'), 30),
    'perk_left', greatest(0, coalesce(private.cfg('ad_perk_daily'), 0)
                   - (select count(*) from public.ad_rewards where player_id = v_uid and kind = 'perk' and created_at >= v_day)),
    'offline_left', greatest(0, coalesce(private.cfg('ad_offline_daily'), 0)
                   - (select count(*) from public.ad_rewards where player_id = v_uid and kind = 'offline' and created_at >= v_day)));
end;
$$;

revoke all on function private.grant_offline_income(uuid, timestamptz), private.grant_ad_reward(uuid, text, bigint, text, text, text)
  from public, anon, authenticated;
revoke all on function public.claim_ad_reward(text, bigint, text), public.ad_offers() from public, anon;
grant execute on function public.claim_ad_reward(text, bigint, text), public.ad_offers() to authenticated;

CREATE OR REPLACE FUNCTION public.away_report()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_since timestamptz;
  v_state bigint;
  v_role text;
  v_duties jsonb := '[]'::jsonb;
  v_n integer;
  v_army record;
  v_war record;
  v_offline jsonb;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select seen_at, role into v_since, v_role from public.players where id = v_uid for update;
  if not found then
    return jsonb_build_object('show', false);
  end if;
  update public.players set seen_at = now() where id = v_uid;

  if now() - v_since < make_interval(secs => coalesce(private.cfg('away_report_min_sec'), 1200)::integer) then
    return jsonb_build_object('show', false);
  end if;

  -- Bekleyen işleri sonuçlandır ki rapor güncel olsun.
  v_state := private.citizen_state(v_uid);
  perform private.complete_perk(v_uid);
  perform private.resolve_wars();
  if v_state is not null then
    perform private.run_elections(v_state);
    perform private.run_laws(v_state);
  end if;

  v_offline := private.grant_offline_income(v_uid, v_since);

  -- Yetkiye göre bilmesi gerekenler
  if v_state is not null and private.can_legislate(v_uid, v_state) then
    select count(*) into v_n from public.laws l
      where l.state_id = v_state and l.status = 'voting'
        and not exists (select 1 from public.law_votes lv where lv.law_id = l.id and lv.voter_id = v_uid);
    if v_n > 0 then
      v_duties := v_duties || jsonb_build_object('kind', 'laws_to_vote', 'n', v_n, 'route', '/siyaset');
    end if;
    v_duties := v_duties || jsonb_build_object('kind', 'state_budget', 'route', '/siyaset',
      'gold', coalesce((select amount from public.state_budget where state_id = v_state and item = 'gold'), 0),
      'money', coalesce((select amount from public.state_budget where state_id = v_state and item = 'money'), 0));
  end if;

  if v_state is not null then
    select count(*) into v_n from public.elections e
      where e.state_id = v_state and e.finished_at is null and e.ends_at > now()
        and not exists (select 1 from public.election_votes ev where ev.election_id = e.id and ev.voter_id = v_uid);
    if v_n > 0 then
      v_duties := v_duties || jsonb_build_object('kind', 'elections_to_vote', 'n', v_n, 'route', '/siyaset');
    end if;
    select count(*) into v_n from public.wars w
      where w.finished_at is null and w.kind <> 'training'
        and (w.defender_state_id = v_state or w.attacker_state_id = v_state);
    if v_n > 0 then
      v_duties := v_duties || jsonb_build_object('kind', 'state_wars', 'n', v_n, 'route', '/savas');
    end if;
  end if;

  select ar.id, ar.name, ar.commander_id, ar.target_war_id, ar.target_side into v_army
    from public.army_members m join public.armies ar on ar.id = m.army_id where m.player_id = v_uid;
  if found then
    select w2.id, r.name as region, w2.kind into v_war
      from public.wars w2 left join public.regions r on r.id = w2.region_id
      where w2.id = v_army.target_war_id and w2.finished_at is null;
    if v_war.id is not null then
      v_duties := v_duties || jsonb_build_object('kind', 'army_order', 'army', v_army.name, 'region', v_war.region,
        'war', v_war.kind, 'side', v_army.target_side, 'route', '/savas');
    elsif v_army.commander_id = v_uid and exists (select 1 from public.wars where finished_at is null and kind <> 'training') then
      v_duties := v_duties || jsonb_build_object('kind', 'army_no_order', 'army', v_army.name, 'route', '/savas');
    end if;
  end if;

  if v_role in ('moderator', 'admin') then
    select count(*) into v_n from public.chat_reports where resolved_at is null;
    if v_n > 0 then
      v_duties := v_duties || jsonb_build_object('kind', 'reports', 'n', v_n, 'route', '/yonetim');
    end if;
  end if;

  return jsonb_build_object(
    'show', true,
    'since', v_since,
    'earnings', coalesce((
      select jsonb_agg(jsonb_build_object('reason', g.reason, 'item', g.currency, 'amount', g.total) order by g.reason, g.currency)
      from (
        select case when l.reason = 'work_wage' then 'auto_work' else l.reason end as reason, l.currency, sum(l.amount) as total
        from public.ledger l
        where l.player_id = v_uid and l.created_at > v_since
          and ((l.amount > 0 and l.reason in ('factory_output', 'market_sell', 'market_buy', 'market_refund', 'state_transfer', 'offline_income'))
               or (l.reason = 'work_wage' and l.ref->>'auto' = 'true')
               or l.reason like 'admin:%')
        group by 1, l.currency
        having sum(l.amount) <> 0
      ) g), '[]'::jsonb),
    'events', coalesce((
      select jsonb_agg(jsonb_build_object('kind', e.kind, 'params', e.params, 'at', e.created_at) order by e.created_at desc)
      from public.player_events e where e.player_id = v_uid and e.created_at > v_since), '[]'::jsonb),
    'laws', coalesce((
      select jsonb_agg(jsonb_build_object('title', l.title, 'status', l.status) order by l.finished_at desc)
      from public.laws l where v_state is not null and l.state_id = v_state and l.finished_at > v_since), '[]'::jsonb),
    'duties', v_duties,
    'offline', v_offline,
    'auto_energy', coalesce((select sum((l.ref->>'energy')::integer) from public.ledger l
      where l.player_id = v_uid and l.created_at > v_since and l.reason = 'work_wage' and l.ref->>'auto' = 'true'), 0),
    'headlines', private.headlines(greatest(v_since, now() - interval '3 days'), 15)
  );
end;
$function$;
