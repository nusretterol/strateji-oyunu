-- "Perk" adı oyuncuya "stat" olarak görünür; "Sen yokken" raporu ve manşetler.

-- 1) Stat adlandırması: sunucu mesajları ve görev metinleri
create or replace function public.start_perk(p_perk text, p_paid_with text)
returns public.perk_training
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  v_current integer;
  v_edu integer;
  q record;
  t public.perk_training;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if p_perk not in ('strength', 'education', 'endurance') or p_paid_with not in ('money', 'gold') then
    raise exception 'geçersiz seçim';
  end if;
  perform private.complete_perk(v_uid);
  select * into p from public.players where id = v_uid for update;
  if exists (select 1 from public.perk_training where player_id = v_uid) then
    raise exception 'zaten bir stat eğitiliyor' using errcode = 'P0001';
  end if;

  v_current := case p_perk when 'strength' then p.strength when 'education' then p.education else p.endurance end;
  if v_current + 1 > private.cfg('perk_max')::integer then
    raise exception 'stat tavanda';
  end if;
  select education_index into v_edu from public.regions where id = p.region_id;
  select * into q from private.perk_quote(v_current + 1, v_edu, p_paid_with, private.is_premium(p));

  if p_paid_with = 'gold' then
    perform private.change_balance(v_uid, 'gold', -q.gold_cost, 'perk', jsonb_build_object('perk', p_perk, 'level', v_current + 1));
  else
    perform private.change_balance(v_uid, 'money', -q.money_cost, 'perk', jsonb_build_object('perk', p_perk, 'level', v_current + 1));
  end if;

  insert into public.perk_training (player_id, perk, target_level, paid_with, ends_at)
    values (v_uid, p_perk, v_current + 1, p_paid_with, now() + make_interval(secs => q.seconds))
    returning * into t;
  return t;
end;
$$;

update public.daily_quests set title = 'Bir stat eğitimi başlat', route = '/statlar' where key = 'perk';
update public.tutorial_steps set title = 'Bir stat eğit',
  hint = 'Güç savaşta, Dayanıklılık fabrikada işe yarar. Statlar sekmesinden başlat.', route = '/statlar'
  where step = 3;

-- 2) Oyuncuya özel olay günlüğü (sen yokken olanlar)
create table public.player_events (
  id bigint generated always as identity primary key,
  player_id uuid not null references public.players (id) on delete cascade,
  kind text not null,
  params jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);
create index player_events_player_idx on public.player_events (player_id, created_at desc);
alter table public.player_events enable row level security;

alter table public.players add column seen_at timestamptz not null default now();

-- Stat eğitimi bitince olay yazılır.
create or replace function private.complete_perk(p_player uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  t public.perk_training;
begin
  delete from public.perk_training
    where player_id = p_player and ends_at <= now()
    returning * into t;
  if not found then
    return false;
  end if;
  update public.players set
    strength = case when t.perk = 'strength' then t.target_level else strength end,
    education = case when t.perk = 'education' then t.target_level else education end,
    endurance = case when t.perk = 'endurance' then t.target_level else endurance end
  where id = p_player;
  insert into public.player_events (player_id, kind, params, created_at)
    values (p_player, 'stat_done', jsonb_build_object('stat', t.perk, 'level', t.target_level), t.ends_at);
  return true;
end;
$$;

-- 3) Manşetler: savaşlar, devrimler, seçimler, vergi kanunları
create or replace function private.headlines(p_since timestamptz, p_limit integer)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(h.item order by h.at desc), '[]'::jsonb)
  from (
    select x.at, x.item from (
      select w.started_at as at,
             jsonb_build_object('at', w.started_at, 'kind', case w.kind when 'revolution' then 'revolution_started' else 'war_started' end,
               'region', r.name, 'attacker', sa.name, 'defender', sd.name) as item
        from public.wars w
        join public.regions r on r.id = w.region_id
        left join public.states sa on sa.id = w.attacker_state_id
        left join public.states sd on sd.id = w.defender_state_id
        where w.kind <> 'training' and w.started_at > p_since
      union all
      select w.finished_at,
             jsonb_build_object('at', w.finished_at, 'kind', 'war_ended', 'war', w.kind, 'winner', w.winner,
               'region', r.name, 'attacker', sa.name, 'defender', sd.name,
               'new_state', case when w.kind = 'revolution' and w.winner = 'attacker' then r.name || ' Cumhuriyeti' end)
        from public.wars w
        join public.regions r on r.id = w.region_id
        left join public.states sa on sa.id = w.attacker_state_id
        left join public.states sd on sd.id = w.defender_state_id
        where w.kind <> 'training' and w.finished_at > p_since
      union all
      select e.finished_at,
             case e.kind
               when 'president' then jsonb_build_object('at', e.finished_at, 'kind', 'president_elected', 'state', s.name,
                 'name', (select x->>'candidate' from jsonb_array_elements(coalesce(e.result, '[]'::jsonb)) x where (x->>'winner')::boolean limit 1))
               else jsonb_build_object('at', e.finished_at, 'kind', 'parliament_elected', 'state', s.name,
                 'name', coalesce(e.result, '[]'::jsonb)->0->>'party')
             end
        from public.elections e
        join public.states s on s.id = e.state_id
        where e.finished_at > p_since and jsonb_array_length(coalesce(e.result, '[]'::jsonb)) > 0
      union all
      select l.finished_at,
             jsonb_build_object('at', l.finished_at, 'kind', 'tax_changed', 'state', s.name, 'pct', (l.params->>'pct')::integer)
        from public.laws l
        join public.states s on s.id = l.state_id
        where l.kind = 'tax' and l.status = 'passed' and l.finished_at > p_since
    ) x
    order by x.at desc
    limit p_limit
  ) h;
$$;

create or replace function public.headlines()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.resolve_wars();
  return private.headlines(now() - interval '2 days', 15);
end;
$$;

-- Uygulama açıkken arada bir çağrılır: oyuncunun son görülme anı.
create or replace function public.touch_seen()
returns void
language sql
security definer
set search_path = ''
as $$
  update public.players set seen_at = now() where id = (select auth.uid());
$$;

-- 4) "Sen yokken" raporu
create or replace function public.away_report()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_since timestamptz;
  v_state bigint;
  v_role text;
  v_duties jsonb := '[]'::jsonb;
  v_n integer;
  v_army record;
  v_war record;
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
        select l.reason, l.currency, sum(l.amount) as total
        from public.ledger l
        where l.player_id = v_uid and l.created_at > v_since
          and ((l.amount > 0 and l.reason in ('factory_output', 'market_sell', 'market_buy', 'market_refund', 'state_transfer'))
               or l.reason like 'admin:%')
        group by l.reason, l.currency
        having sum(l.amount) <> 0
      ) g), '[]'::jsonb),
    'events', coalesce((
      select jsonb_agg(jsonb_build_object('kind', e.kind, 'params', e.params, 'at', e.created_at) order by e.created_at desc)
      from public.player_events e where e.player_id = v_uid and e.created_at > v_since), '[]'::jsonb),
    'laws', coalesce((
      select jsonb_agg(jsonb_build_object('title', l.title, 'status', l.status) order by l.finished_at desc)
      from public.laws l where v_state is not null and l.state_id = v_state and l.finished_at > v_since), '[]'::jsonb),
    'duties', v_duties,
    'headlines', private.headlines(greatest(v_since, now() - interval '3 days'), 15)
  );
end;
$$;

insert into public.game_config (key, value, note) values
  ('away_report_min_sec', 1200, '"Sen yokken" ekranı için en az uzak kalma süresi (sn)')
on conflict (key) do nothing;

revoke all on function private.headlines(timestamptz, integer) from public, anon, authenticated;
revoke all on function public.headlines(), public.touch_seen(), public.away_report() from public, anon;
grant execute on function public.headlines(), public.touch_seen(), public.away_report() to authenticated;
