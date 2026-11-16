-- 35: Devletler arası diplomasi: barış antlaşması ve askeri ittifak.
--   * Antlaşma meclis kanunuyla önerilir ('treaty'), karşı devletin meclisi kanunla kabul eder ('treaty_accept');
--     iki taraftan biri kanunla feshedebilir ('treaty_end'). Öneri treaty_offer_days içinde kabul edilmezse düşer.
--   * Yürürlükteki her antlaşma saldırmazlık içerir: taraflar birbirine savaş ilan edemez.
--   * İttifakta, müttefik devletin tarafında savaşan alliance_damage_bonus kadar fazla hasar verir ve
--     müttefikin iline saldırılınca vatandaşlar bildirim alır.

insert into public.game_config (key, value, note) values
  ('treaty_peace_days', 7, 'barış antlaşması süresi (gün)'),
  ('treaty_alliance_days', 14, 'askeri ittifak süresi (gün)'),
  ('treaty_offer_days', 3, 'antlaşma önerisinin geçerlilik süresi (gün)'),
  ('alliance_damage_bonus', 0.10, 'müttefik tarafında savaşana hasar bonusu')
on conflict (key) do nothing;

alter table public.laws drop constraint if exists laws_kind_check;
alter table public.laws add constraint laws_kind_check
  check (kind in ('war', 'tax', 'build', 'develop', 'transfer', 'treaty', 'treaty_accept', 'treaty_end'));

create table if not exists public.treaties (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('peace', 'alliance')),
  state_a bigint not null references public.states (id) on delete cascade,
  state_b bigint not null references public.states (id) on delete cascade,
  status text not null default 'proposed' check (status in ('proposed', 'active', 'ended', 'expired')),
  proposed_at timestamptz not null default now(),
  starts_at timestamptz,
  ends_at timestamptz,
  ended_at timestamptz,
  ended_by bigint references public.states (id) on delete set null,
  check (state_a <> state_b)
);
-- Aynı iki devlet arasında aynı türden en fazla bir açık (önerilmiş/yürürlükte) antlaşma
create unique index if not exists treaties_open_pair_idx on public.treaties (least(state_a, state_b), greatest(state_a, state_b), kind)
  where status in ('proposed', 'active');
create index if not exists treaties_a_idx on public.treaties (state_a, status);
create index if not exists treaties_b_idx on public.treaties (state_b, status);
create index if not exists treaties_ended_by_idx on public.treaties (ended_by);
alter table public.treaties enable row level security;
drop policy if exists treaties_read on public.treaties;
create policy treaties_read on public.treaties for select to authenticated using (true);
revoke insert, update, delete on public.treaties from anon, authenticated;
revoke all on public.treaties from anon;

-- Süresi dolanları kapatır (tembel; ilgili her işlemde çağrılır)
create or replace function private.expire_treaties()
returns void
language sql
security definer
set search_path = ''
as $$
  update public.treaties set status = 'expired', ended_at = coalesce(ends_at, now())
  where (status = 'active' and ends_at <= now())
     or (status = 'proposed' and proposed_at + make_interval(days => private.cfg('treaty_offer_days')::integer) <= now());
$$;

create or replace function private.has_treaty(p_a bigint, p_b bigint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_a is not null and p_b is not null and exists (
    select 1 from public.treaties t
    where t.status = 'active' and t.ends_at > now()
      and least(t.state_a, t.state_b) = least(p_a, p_b) and greatest(t.state_a, t.state_b) = greatest(p_a, p_b));
$$;

create or replace function private.is_ally(p_a bigint, p_b bigint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_a is not null and p_b is not null and p_a <> p_b and exists (
    select 1 from public.treaties t
    where t.kind = 'alliance' and t.status = 'active' and t.ends_at > now()
      and least(t.state_a, t.state_b) = least(p_a, p_b) and greatest(t.state_a, t.state_b) = greatest(p_a, p_b));
$$;

-- Bir devletin başkanı ve milletvekilleri
create or replace function private.notify_legislators(p_state bigint, p_kind text, p_params jsonb)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.notifications (player_id, kind, params, route)
  select x.player_id, p_kind, p_params, '/siyaset'
  from (select leader_id as player_id from public.states where id = p_state and leader_id is not null
        union select player_id from public.parliament_seats where state_id = p_state) x;
$$;

-- Kanun önerilirken antlaşma parametrelerini doğrular, başlığı üretir
create or replace function private.check_treaty_law(p_state bigint, p_kind text, p_params jsonb, out params jsonb, out title text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_other public.states;
  t public.treaties;
  v_type text;
begin
  perform private.expire_treaties();
  if p_kind = 'treaty' then
    v_type := p_params->>'type';
    if v_type not in ('peace', 'alliance') then
      raise exception 'antlaşma türü seç' using errcode = 'P0001';
    end if;
    select * into v_other from public.states where id = (p_params->>'state_id')::bigint;
    if not found then
      raise exception 'devlet seç' using errcode = 'P0001';
    end if;
    if v_other.id = p_state then
      raise exception 'kendi devletinle antlaşma yapamazsın' using errcode = 'P0001';
    end if;
    if v_other.leader_id is null and not exists (select 1 from public.parliament_seats where state_id = v_other.id) then
      raise exception 'bu devletin yönetimi yok, antlaşmayı kabul edecek kimse yok' using errcode = 'P0001';
    end if;
    if exists (select 1 from public.treaties where status in ('proposed', 'active') and kind = v_type
               and least(state_a, state_b) = least(p_state, v_other.id) and greatest(state_a, state_b) = greatest(p_state, v_other.id)) then
      raise exception 'bu devletle bu türde açık bir antlaşma zaten var' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('state_id', v_other.id, 'type', v_type);
    title := v_other.name || ' ile ' || case v_type when 'peace' then 'barış antlaşması' else 'askeri ittifak' end || ' önerisi';
  else
    select * into t from public.treaties where id = (p_params->>'treaty_id')::bigint;
    if not found then
      raise exception 'antlaşma bulunamadı' using errcode = 'P0001';
    end if;
    if p_kind = 'treaty_accept' then
      if t.status <> 'proposed' or t.state_b <> p_state then
        raise exception 'kabul edilecek bir öneri değil' using errcode = 'P0001';
      end if;
      title := (select name from public.states where id = t.state_a) || ' ile '
               || case t.kind when 'peace' then 'barış antlaşmasını' else 'askeri ittifakı' end || ' kabul';
    else
      if t.status <> 'active' or p_state not in (t.state_a, t.state_b) then
        raise exception 'feshedilecek yürürlükte bir antlaşma değil' using errcode = 'P0001';
      end if;
      title := (select name from public.states where id = case when t.state_a = p_state then t.state_b else t.state_a end) || ' ile '
               || case t.kind when 'peace' then 'barış antlaşmasının' else 'askeri ittifakın' end || ' feshi';
    end if;
    params := jsonb_build_object('treaty_id', t.id);
  end if;
end;
$$;

-- Kabul edilen antlaşma kanununu uygular (apply_law içinden; hata kanunu 'failed' yapar)
create or replace function private.apply_treaty_law(l public.laws)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  t public.treaties;
  v_other bigint;
  v_days integer;
begin
  perform private.expire_treaties();
  if l.kind = 'treaty' then
    v_other := (l.params->>'state_id')::bigint;
    if exists (select 1 from public.treaties where status in ('proposed', 'active') and kind = l.params->>'type'
               and least(state_a, state_b) = least(l.state_id, v_other) and greatest(state_a, state_b) = greatest(l.state_id, v_other)) then
      raise exception 'bu devletle bu türde açık bir antlaşma zaten var';
    end if;
    insert into public.treaties (kind, state_a, state_b) values (l.params->>'type', l.state_id, v_other) returning * into t;
    perform private.notify_legislators(v_other, 'treaty_offer', jsonb_build_object('kind', t.kind,
      'state', (select name from public.states where id = l.state_id)));
  elsif l.kind = 'treaty_accept' then
    select * into t from public.treaties where id = (l.params->>'treaty_id')::bigint for update;
    if not found or t.status <> 'proposed' or t.state_b <> l.state_id then
      raise exception 'öneri artık geçerli değil';
    end if;
    v_days := private.cfg(case t.kind when 'peace' then 'treaty_peace_days' else 'treaty_alliance_days' end)::integer;
    update public.treaties set status = 'active', starts_at = now(), ends_at = now() + make_interval(days => v_days)
      where id = t.id;
    perform private.notify_legislators(t.state_a, 'treaty_signed', jsonb_build_object('kind', t.kind,
      'state', (select name from public.states where id = t.state_b), 'days', v_days));
    perform private.notify_legislators(t.state_b, 'treaty_signed', jsonb_build_object('kind', t.kind,
      'state', (select name from public.states where id = t.state_a), 'days', v_days));
  else
    select * into t from public.treaties where id = (l.params->>'treaty_id')::bigint for update;
    if not found or t.status <> 'active' or l.state_id not in (t.state_a, t.state_b) then
      raise exception 'antlaşma zaten yürürlükte değil';
    end if;
    update public.treaties set status = 'ended', ended_at = now(), ended_by = l.state_id where id = t.id;
    v_other := case when t.state_a = l.state_id then t.state_b else t.state_a end;
    perform private.notify_legislators(v_other, 'treaty_ended', jsonb_build_object('kind', t.kind,
      'state', (select name from public.states where id = l.state_id)));
  end if;
end;
$$;

-- Diplomasi ekranı: devletimin antlaşmaları, gelen/giden öneriler, diğer devletler ve dünyadaki ittifaklar
create or replace function public.diplomacy_overview()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_state bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.expire_treaties();
  v_state := private.citizen_state(v_uid);
  return jsonb_build_object(
    'state_id', v_state,
    'can_legislate', v_state is not null and private.can_legislate(v_uid, v_state),
    'peace_days', private.cfg('treaty_peace_days'),
    'alliance_days', private.cfg('treaty_alliance_days'),
    'offer_days', private.cfg('treaty_offer_days'),
    'alliance_bonus', private.cfg('alliance_damage_bonus'),
    'mine', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', t.id, 'kind', t.kind, 'status', t.status,
        'direction', case when t.state_a = v_state then 'out' else 'in' end,
        'other', jsonb_build_object('id', o.id, 'name', o.name, 'color', o.color),
        'proposed_at', t.proposed_at, 'ends_at', t.ends_at,
        'expires_at', t.proposed_at + make_interval(days => private.cfg('treaty_offer_days')::integer),
        'pending_law', exists (select 1 from public.laws l where l.state_id = v_state and l.status = 'voting'
                               and l.kind in ('treaty_accept', 'treaty_end') and (l.params->>'treaty_id')::bigint = t.id))
        order by t.status, t.proposed_at desc)
      from public.treaties t
      join public.states o on o.id = case when t.state_a = v_state then t.state_b else t.state_a end
      where v_state in (t.state_a, t.state_b) and t.status in ('proposed', 'active')), '[]'::jsonb),
    'states', coalesce((
      select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'color', s.color,
        'managed', s.leader_id is not null or exists (select 1 from public.parliament_seats ps where ps.state_id = s.id),
        'neighbor', exists (select 1 from public.region_neighbors k
                            join public.regions ra on ra.id = k.a join public.regions rb on rb.id = k.b
                            where (ra.state_id = s.id and rb.state_id = v_state) or (rb.state_id = s.id and ra.state_id = v_state)))
        order by s.name)
      from public.states s where s.id is distinct from v_state
        and exists (select 1 from public.regions g where g.state_id = s.id)), '[]'::jsonb),
    'world', coalesce((
      select jsonb_agg(jsonb_build_object('kind', t.kind, 'a', sa.name, 'b', sb.name, 'a_color', sa.color, 'b_color', sb.color, 'ends_at', t.ends_at)
        order by t.starts_at desc)
      from (select * from public.treaties where status = 'active' and ends_at > now() order by starts_at desc limit 30) t
      join public.states sa on sa.id = t.state_a join public.states sb on sb.id = t.state_b), '[]'::jsonb));
end;
$$;

revoke all on function private.expire_treaties(), private.has_treaty(bigint, bigint), private.is_ally(bigint, bigint),
  private.notify_legislators(bigint, text, jsonb), private.check_treaty_law(bigint, text, jsonb),
  private.apply_treaty_law(public.laws) from public, anon, authenticated;
revoke all on function public.diplomacy_overview() from public, anon;
grant execute on function public.diplomacy_overview() to authenticated;

-- ── Kanun önerme ve uygulama: antlaşma türleri ve savaşta antlaşma kontrolü
CREATE OR REPLACE FUNCTION public.propose_law(p_kind text, p_params jsonb)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_state bigint;
  g public.regions;
  v_title text;
  v_params jsonb := coalesce(p_params, '{}'::jsonb);
  v_pct integer;
  v_target uuid;
  v_amount numeric;
  v_id bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.clean_citizenship(v_uid);
  v_state := private.citizen_state(v_uid);
  if v_state is null or not private.can_legislate(v_uid, v_state) then
    raise exception 'kanunu milletvekilleri ve başkan önerir' using errcode = 'P0001';
  end if;
  if (select count(*) from public.laws where state_id = v_state and status = 'voting') >= private.cfg('law_max_open') then
    raise exception 'aynı anda en fazla % kanun oylanabilir', private.cfg('law_max_open') using errcode = 'P0001';
  end if;

  if p_kind = 'tax' then
    v_pct := (v_params->>'pct')::integer;
    if v_pct is null or v_pct < 0 or v_pct > 50 then
      raise exception 'vergi 0-50 arası olmalı' using errcode = 'P0001';
    end if;
    v_params := jsonb_build_object('pct', v_pct);
    v_title := 'Çalışma vergisi %' || v_pct;
  elsif p_kind in ('war', 'build', 'develop') then
    select * into g from public.regions where id = (v_params->>'region_id')::bigint;
    if not found then
      raise exception 'il seç' using errcode = 'P0001';
    end if;
    if p_kind = 'war' then
      if g.state_id = v_state then
        raise exception 'bu il zaten bizim' using errcode = 'P0001';
      end if;
      if not exists (select 1 from public.region_neighbors k
                     join public.regions n on n.id = case when k.a = g.id then k.b else k.a end
                     where (k.a = g.id or k.b = g.id) and n.state_id = v_state) then
        raise exception 'yalnız komşu ile savaşılır' using errcode = 'P0001';
      end if;
      if private.has_treaty(v_state, g.state_id) then
        raise exception 'bu devletle antlaşmamız var' using errcode = 'P0001';
      end if;
      v_params := jsonb_build_object('region_id', g.id);
      v_title := g.name || ' iline savaş ilanı';
    else
      if g.state_id is distinct from v_state then
        raise exception 'yalnız kendi illerimize yatırım yapılır' using errcode = 'P0001';
      end if;
      if p_kind = 'build' then
        if v_params->>'index' not in ('health', 'education', 'military', 'development') then
          raise exception 'endeks seç' using errcode = 'P0001';
        end if;
        v_params := jsonb_build_object('region_id', g.id, 'index', v_params->>'index');
        v_title := g.name || ' · ' || case v_params->>'index' when 'health' then 'hastane (sağlık +1)'
          when 'education' then 'okul (eğitim +1)' when 'military' then 'askeri üs (askeri +1)' else 'altyapı (kalkınma +1)' end;
      else
        if not exists (select 1 from public.region_resources where region_id = g.id and resource = v_params->>'resource') then
          raise exception 'kaynak seç' using errcode = 'P0001';
        end if;
        v_params := jsonb_build_object('region_id', g.id, 'resource', v_params->>'resource');
        v_title := g.name || ' · ' || (select name from public.resources where key = v_params->>'resource') || ' araştırması (+1)';
      end if;
    end if;
  elsif p_kind in ('treaty', 'treaty_accept', 'treaty_end') then
    select x.params, x.title into v_params, v_title from private.check_treaty_law(v_state, p_kind, v_params) x;

  elsif p_kind = 'transfer' then
    select id into v_target from public.players where nickname_lower = lower(trim(v_params->>'nickname'));
    v_amount := round((v_params->>'amount')::numeric, case when v_params->>'item' = 'money' then 0 else 2 end);
    if v_target is null then
      raise exception 'oyuncu bulunamadı' using errcode = 'P0001';
    end if;
    if v_amount is null or v_amount <= 0 then
      raise exception 'miktar geçersiz' using errcode = 'P0001';
    end if;
    if not exists (select 1 from public.resources where key = v_params->>'item') and v_params->>'item' is distinct from 'money' then
      raise exception 'aktarılacak şeyi seç' using errcode = 'P0001';
    end if;
    v_params := jsonb_build_object('player_id', v_target, 'item', v_params->>'item', 'amount', v_amount);
    v_title := (select nickname from public.players where id = v_target) || ' oyuncusuna ' || v_amount || ' '
               || coalesce((select name from public.resources where key = v_params->>'item'), 'para') || ' aktarımı';
  else
    raise exception 'kanun türü geçersiz' using errcode = 'P0001';
  end if;

  insert into public.laws (state_id, kind, params, title, proposed_by, ends_at)
    values (v_state, p_kind, v_params, v_title, v_uid, now() + make_interval(secs => private.cfg('law_vote_sec')))
    returning id into v_id;
  -- Öneren evet oyu verir
  insert into public.law_votes (law_id, voter_id, yes) values (v_id, v_uid, true);
  update public.laws set yes = 1 where id = v_id;
  perform private.settle_law(v_id);
  return v_id;
end;
$function$;

CREATE OR REPLACE FUNCTION private.apply_law(p_law bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  l public.laws;
  g public.regions;
  v_cost_gold numeric;
  v_cost_ore numeric;
  v_level integer;
  v_col text;
  v_res text;
  v_target uuid;
  v_amount numeric;
  v_item text;
begin
  select * into l from public.laws where id = p_law for update;
  -- Aynı kanun iki kez uygulanmasın (eşzamanlı çağrılar)
  if not found or l.status <> 'voting' then
    return;
  end if;
  begin
    if l.kind = 'tax' then
      update public.states set work_tax_pct = (l.params->>'pct')::smallint where id = l.state_id;

    elsif l.kind = 'war' then
      select * into g from public.regions where id = (l.params->>'region_id')::bigint;
      if g.state_id = l.state_id then
        raise exception 'il zaten bizim';
      end if;
      if not exists (select 1 from public.region_neighbors k
                     join public.regions n on n.id = case when k.a = g.id then k.b else k.a end
                     where (k.a = g.id or k.b = g.id) and n.state_id = l.state_id) then
        raise exception 'il artık komşumuz değil';
      end if;
      if exists (select 1 from public.wars where region_id = g.id and finished_at is null) then
        raise exception 'bu ilde zaten savaş var';
      end if;
      if private.has_treaty(l.state_id, g.state_id) then
        raise exception 'bu devletle antlaşmamız var';
      end if;
      update public.state_budget set amount = amount - private.cfg('war_declare_gold')
        where state_id = l.state_id and item = 'gold' and amount >= private.cfg('war_declare_gold');
      if not found then
        raise exception 'bütçede yeterli altın yok';
      end if;
      insert into public.wars (kind, region_id, attacker_state_id, defender_state_id, started_by, ends_at)
        values ('attack', g.id, l.state_id, g.state_id, l.proposed_by, now() + make_interval(secs => private.cfg('war_duration_sec')));

    elsif l.kind = 'build' then
      select * into g from public.regions where id = (l.params->>'region_id')::bigint for update;
      if g.state_id is distinct from l.state_id then
        raise exception 'il artık bizim değil';
      end if;
      v_col := l.params->>'index';
      v_level := case v_col when 'health' then g.health_index when 'education' then g.education_index
                            when 'military' then g.military_index else g.development_index end + 1;
      if v_level > 11 then
        raise exception 'endeks en üstte';
      end if;
      v_cost_gold := private.cfg('build_gold_per_level') * v_level;
      v_cost_ore := private.cfg('build_ore_per_level') * v_level;
      update public.state_budget set amount = amount - v_cost_gold
        where state_id = l.state_id and item = 'gold' and amount >= v_cost_gold;
      if not found then raise exception 'bütçede yeterli altın yok (% gerekli)', v_cost_gold; end if;
      update public.state_budget set amount = amount - v_cost_ore
        where state_id = l.state_id and item = 'ore' and amount >= v_cost_ore;
      if not found then raise exception 'bütçede yeterli cevher yok (% gerekli)', v_cost_ore; end if;
      update public.regions set
        health_index = case when v_col = 'health' then v_level else health_index end,
        education_index = case when v_col = 'education' then v_level else education_index end,
        military_index = case when v_col = 'military' then v_level else military_index end,
        development_index = case when v_col = 'development' then v_level else development_index end
        where id = g.id;

    elsif l.kind = 'develop' then
      v_res := l.params->>'resource';
      select * into g from public.regions where id = (l.params->>'region_id')::bigint;
      if g.state_id is distinct from l.state_id then
        raise exception 'il artık bizim değil';
      end if;
      select idx + 1 into v_level from public.region_resources where region_id = g.id and resource = v_res for update;
      if v_level is null or v_level > 10 then
        raise exception 'kaynak endeksi en üstte';
      end if;
      v_cost_gold := private.cfg('develop_gold_per_level') * v_level;
      update public.state_budget set amount = amount - v_cost_gold
        where state_id = l.state_id and item = 'gold' and amount >= v_cost_gold;
      if not found then raise exception 'bütçede yeterli altın yok (% gerekli)', v_cost_gold; end if;
      update public.region_resources rr set idx = v_level,
        reserve_max = v_level * (select reserve_base from public.resources where key = v_res)
        where rr.region_id = g.id and rr.resource = v_res;
      -- Kaynak yeni bulunduysa devlet fabrikası açılır
      insert into public.factories (owner_id, region_id, resource, name, level, wage_pct)
        select null, g.id, v_res, g.name || ' ' || r.name || ' Tesisi', 1, private.cfg('state_factory_wage_pct')::smallint
        from public.resources r where r.key = v_res
          and not exists (select 1 from public.factories f where f.region_id = g.id and f.resource = v_res and f.owner_id is null);

    elsif l.kind in ('treaty', 'treaty_accept', 'treaty_end') then
      perform private.apply_treaty_law(l);

    elsif l.kind = 'transfer' then
      v_target := (l.params->>'player_id')::uuid;
      v_amount := (l.params->>'amount')::numeric;
      v_item := l.params->>'item';
      update public.state_budget set amount = amount - v_amount
        where state_id = l.state_id and item = v_item and amount >= v_amount;
      if not found then raise exception 'bütçede yeterli % yok', v_item; end if;
      perform private.change_item(v_target, v_item, v_amount, 'state_transfer', jsonb_build_object('law', l.id));
    end if;
    update public.laws set status = 'passed', finished_at = now() where id = l.id;
  exception when others then
    update public.laws set status = 'failed', finished_at = now(), note = sqlerrm where id = l.id;
  end;
end;
$function$;

-- ── Savaşta ittifak bonusu
CREATE OR REPLACE FUNCTION public.hit_war(p_war bigint, p_side text, p_energy integer, p_weapon text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  w public.wars;
  v_step integer := private.cfg('work_energy')::integer;
  v_hits integer;
  v_damage bigint;
  v_xp integer;
  v_gold numeric := 0;
  v_side text := p_side;
  v_army bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if p_energy is null or p_energy < v_step or p_energy % v_step <> 0 then
    raise exception 'enerji % katı olmalı', v_step using errcode = 'P0001';
  end if;
  perform private.resolve_wars();
  perform private.assert_not_traveling(v_uid);
  p := private.refresh_energy(v_uid);
  if p.energy < p_energy then
    raise exception 'yetersiz enerji' using errcode = 'P0001';
  end if;
  select * into w from public.wars where id = p_war for update;
  if not found or w.finished_at is not null or (w.ends_at is not null and w.ends_at <= now()) then
    raise exception 'savaş bitti' using errcode = 'P0001';
  end if;
  if w.kind = 'training' then
    v_side := 'attacker';
  elsif v_side not in ('attacker', 'defender') then
    raise exception 'taraf seç' using errcode = 'P0001';
  end if;

  v_hits := p_energy / v_step;
  if p_weapon is not null then
    if not exists (select 1 from public.weapons where key = p_weapon) then
      raise exception 'geçersiz silah' using errcode = 'P0001';
    end if;
    perform private.change_item(v_uid, p_weapon, -v_hits, 'war_use', jsonb_build_object('war', w.id));
  end if;
  v_damage := round(private.damage_per_10(p, p_weapon) * v_hits);
  -- Savunan taraf ilin askeri seviyesi kadar bonus alır (kale avantajı)
  if v_side = 'defender' and w.kind <> 'training' then
    v_damage := round(v_damage * (1 + coalesce((select military_index from public.regions where id = w.region_id), 0)
                                      * coalesce(private.cfg('defense_bonus_per_military'), 0.03)));
  end if;
  -- Ordu emrine uyan askere hasar bonusu
  select a.id into v_army
    from public.army_members m join public.armies a on a.id = m.army_id
    where m.player_id = v_uid;
  if v_army is not null and exists (select 1 from public.armies a
                                    where a.id = v_army and a.target_war_id = w.id and a.target_side = v_side) then
    v_damage := round(v_damage * (1 + private.cfg('army_order_bonus')));
  end if;
  -- Müttefik devletin tarafında savaşana bonus (kendi devleti değilse)
  if w.kind <> 'training' and private.is_ally(private.citizen_state(v_uid),
       case when v_side = 'attacker' then w.attacker_state_id else w.defender_state_id end) then
    v_damage := round(v_damage * (1 + coalesce(private.cfg('alliance_damage_bonus'), 0)));
  end if;
  v_xp := (private.cfg('war_xp_per_10') * v_hits)::integer;

  update public.players set energy = energy - p_energy where id = v_uid;
  perform private.add_xp(v_uid, v_xp);
  if w.kind = 'training' then
    v_gold := round(private.cfg('training_gold_per_10') * v_hits, 2);
    if v_gold > 0 then
      perform private.change_balance(v_uid, 'gold', v_gold, 'training_war', jsonb_build_object('war', w.id));
    end if;
  end if;

  if v_side = 'attacker' then
    update public.wars set attacker_damage = attacker_damage + v_damage where id = w.id;
  else
    update public.wars set defender_damage = defender_damage + v_damage where id = w.id;
  end if;
  insert into public.war_damage (war_id, player_id, side, damage)
    values (w.id, v_uid, v_side, v_damage)
    on conflict (war_id, player_id, side) do update set damage = public.war_damage.damage + excluded.damage;

  if v_army is not null then
    update public.armies set total_damage = total_damage + v_damage where id = v_army;
    update public.army_members set damage = damage + v_damage where player_id = v_uid;
  end if;

  return jsonb_build_object('damage', v_damage, 'xp', v_xp, 'gold', v_gold, 'side', v_side);
end;
$function$;

-- ── Savaş bildirimi: müttefikler de duysun
create or replace function private.trg_notify_war_start()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_region text;
begin
  if new.kind <> 'training' and new.defender_state_id is not null then
    select name into v_region from public.regions where id = new.region_id;
    insert into public.notifications (player_id, kind, params, route)
    select p.id, 'war_attacked', jsonb_build_object('war', new.id, 'kind', new.kind, 'region', v_region), '/savas'
    from public.players p join public.regions g on g.id = p.home_region_id
    where g.state_id = new.defender_state_id
    order by p.seen_at desc
    limit 500;
    -- Savunan devletin müttefiklerinin vatandaşları
    insert into public.notifications (player_id, kind, params, route)
    select p.id, 'ally_attacked', jsonb_build_object('war', new.id, 'region', v_region,
             'ally', (select name from public.states where id = new.defender_state_id)), '/savas'
    from public.players p join public.regions g on g.id = p.home_region_id
    where private.is_ally(g.state_id, new.defender_state_id) and g.state_id <> new.defender_state_id
    order by p.seen_at desc
    limit 500;
  end if;
  return new;
end;
$$;
