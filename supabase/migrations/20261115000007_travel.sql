-- =====================================================================
-- Harita ve seyahat
--   regions.lat/lon: il merkezi; mesafe büyük daire (haversine) ile km.
--   region_neighbors: kara sınırı ya da boğaz geçişi olan iller (savaş için).
--   Seyahat: para = travel_money_base + km × travel_money_per_km,
--            süre  = max(travel_min_sec, km × travel_sec_per_km).
--   Yoldayken çalışılamaz, işe girilemez, fabrika kurulamaz. Kalan süre altınla bitirilebilir.
-- =====================================================================

alter table public.regions add column lat numeric(8, 4), add column lon numeric(8, 4);

create table public.region_neighbors (
  a bigint not null references public.regions (id) on delete cascade,
  b bigint not null references public.regions (id) on delete cascade,
  primary key (a, b),
  check (a < b)
);
create index region_neighbors_b_idx on public.region_neighbors (b);
alter table public.region_neighbors enable row level security;
create policy region_neighbors_read on public.region_neighbors for select to authenticated using (true);
revoke insert, update, delete on public.region_neighbors from anon, authenticated;
revoke all on public.region_neighbors from anon;

alter table public.players
  add column travel_to bigint references public.regions (id),
  add column travel_started_at timestamptz,
  add column travel_arrives_at timestamptz;
create index players_travel_to_idx on public.players (travel_to);
grant select (travel_to) on public.players to authenticated;

create or replace function private.distance_km(p_from bigint, p_to bigint)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select round((2 * 6371 * asin(sqrt(
           power(sin(radians(b.lat - a.lat) / 2), 2)
           + cos(radians(a.lat)) * cos(radians(b.lat)) * power(sin(radians(b.lon - a.lon) / 2), 2))))::numeric, 0)
  from public.regions a, public.regions b
  where a.id = p_from and b.id = p_to;
$$;

create or replace function private.travel_quote(p_from bigint, p_to bigint)
returns table (km numeric, seconds integer, money bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  km := coalesce(private.distance_km(p_from, p_to), 0);
  seconds := greatest(private.cfg('travel_min_sec'), ceil(km * private.cfg('travel_sec_per_km')))::integer;
  money := (private.cfg('travel_money_base') + km * private.cfg('travel_money_per_km'))::bigint;
  return next;
end;
$$;

-- Varış zamanı geldiyse oyuncuyu hedefe yerleştirir.
create or replace function private.complete_travel(p_player uuid)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.players
    set region_id = travel_to, travel_to = null, travel_started_at = null, travel_arrives_at = null
    where id = p_player and travel_to is not null and travel_arrives_at <= now();
  return found;
end;
$$;

create or replace function private.assert_not_traveling(p_player uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.complete_travel(p_player);
  if exists (select 1 from public.players where id = p_player and travel_to is not null) then
    raise exception 'yoldasın, varınca yapabilirsin' using errcode = 'P0001';
  end if;
end;
$$;

revoke all on function private.distance_km(bigint, bigint), private.travel_quote(bigint, bigint),
  private.complete_travel(uuid), private.assert_not_traveling(uuid) from public, anon, authenticated;

-- Ekranların ihtiyaç duyduğu güncel durum: perk ve seyahat tamamlanır, enerji yenilenir.
create or replace function public.get_me()
returns public.players
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.complete_perk((select auth.uid()));
  perform private.complete_travel((select auth.uid()));
  return private.refresh_energy((select auth.uid()));
end;
$$;

-- Haritada seçilen bölgenin bilgisi ve oraya gitmenin bedeli.
create or replace function public.region_info(p_region bigint)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  g public.regions;
  q record;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into p from public.players where id = v_uid;
  select * into g from public.regions where id = p_region;
  if not found then
    raise exception 'bölge bulunamadı';
  end if;
  perform private.refill_reserves(g.id);
  select * into q from private.travel_quote(p.region_id, g.id);
  return jsonb_build_object(
    'id', g.id, 'name', g.name,
    'state', (select s.name from public.states s where s.id = g.state_id),
    'is_capital', exists (select 1 from public.states s where s.capital_region_id = g.id),
    'indexes', jsonb_build_object('health', g.health_index, 'education', g.education_index,
                                  'military', g.military_index, 'development', g.development_index),
    'resources', coalesce((
      select jsonb_agg(jsonb_build_object('key', rr.resource, 'idx', rr.idx) order by r.sort)
      from public.region_resources rr join public.resources r on r.key = rr.resource
      where rr.region_id = g.id), '[]'::jsonb),
    'factories', (select count(*) from public.factories where region_id = g.id),
    'present', (select count(*) from public.players where region_id = g.id),
    'residents', (select count(*) from public.players where home_region_id = g.id),
    'neighbors', coalesce((
      select jsonb_agg(n.name order by n.name)
      from public.region_neighbors k
      join public.regions n on n.id = case when k.a = g.id then k.b else k.a end
      where k.a = g.id or k.b = g.id), '[]'::jsonb),
    'travel', jsonb_build_object('km', q.km, 'seconds', q.seconds, 'money', q.money)
  );
end;
$$;

create or replace function public.travel(p_region bigint)
returns public.players
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  q record;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.assert_not_traveling(v_uid);
  select * into p from public.players where id = v_uid for update;
  if p.region_id = p_region then
    raise exception 'zaten buradasın' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.regions where id = p_region) then
    raise exception 'bölge bulunamadı';
  end if;
  select * into q from private.travel_quote(p.region_id, p_region);
  perform private.change_balance(v_uid, 'money', -q.money, 'travel',
    jsonb_build_object('from', p.region_id, 'to', p_region, 'km', q.km));
  update public.players
    set travel_to = p_region, travel_started_at = now(), travel_arrives_at = now() + make_interval(secs => q.seconds)
    where id = v_uid
    returning * into p;
  return p;
end;
$$;

-- Kalan yolculuğu altınla bitirir: başlayan her 10 dakika için travel_rush_gold_per_10min altın.
create or replace function public.rush_travel()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  v_cost integer;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into p from public.players where id = v_uid for update;
  if p.travel_to is null then
    raise exception 'yolculuk yok' using errcode = 'P0001';
  end if;
  v_cost := greatest(1, ceil(extract(epoch from (p.travel_arrives_at - now())) / 600.0)::integer)
            * private.cfg('travel_rush_gold_per_10min')::integer;
  perform private.change_balance(v_uid, 'gold', -v_cost, 'travel_rush', jsonb_build_object('to', p.travel_to));
  update public.players set travel_arrives_at = now() where id = v_uid;
  perform private.complete_travel(v_uid);
  return v_cost;
end;
$$;

-- Yoldayken çalışma, işe girme ve fabrika kurma engellenir.
create or replace function public.work(p_energy integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  f public.factories;
  v_step integer := private.cfg('work_energy')::integer;
  v_tax_pct numeric := private.cfg('work_tax_pct');
  v_unit_value numeric;
  v_state bigint;
  v_reserve numeric;
  v_units numeric;
  v_wage_units numeric;
  v_tax_units numeric;
  v_owner_units numeric;
  v_wage_money bigint := 0;
  v_wage_gold numeric := 0;
  v_ref jsonb;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if p_energy is null or p_energy < v_step or p_energy % v_step <> 0 then
    raise exception 'enerji % katı olmalı', v_step using errcode = 'P0001';
  end if;

  perform private.assert_not_traveling(v_uid);
  p := private.refresh_energy(v_uid); -- oyuncu satırını kilitler
  if p.factory_id is null then
    raise exception 'bir fabrikada çalışmıyorsun' using errcode = 'P0001';
  end if;
  if p.energy < p_energy then
    raise exception 'yetersiz enerji' using errcode = 'P0001';
  end if;
  select * into f from public.factories where id = p.factory_id;
  if f.region_id <> p.region_id then
    raise exception 'fabrika bulunduğun bölgede değil' using errcode = 'P0001';
  end if;

  perform private.refill_reserves(f.region_id);
  select rr.reserve into v_reserve from public.region_resources rr
    where rr.region_id = f.region_id and rr.resource = f.resource for update;
  select unit_value into v_unit_value from public.resources where key = f.resource;
  select state_id into v_state from public.regions where id = f.region_id;

  v_units := floor(private.work_units(p, f) * (p_energy / v_step) * 100) / 100;
  v_units := least(v_units, coalesce(v_reserve, 0));
  if v_units <= 0 then
    raise exception 'bölgede bu kaynak bugünlük tükendi' using errcode = 'P0001';
  end if;

  v_wage_units := floor(v_units * f.wage_pct) / 100.0;
  v_tax_units := case when v_state is null then 0 else floor(v_units * v_tax_pct) / 100.0 end;
  v_owner_units := greatest(0, v_units - v_wage_units - v_tax_units);
  v_ref := jsonb_build_object('factory', f.id, 'resource', f.resource, 'units', round(v_units, 2));

  update public.region_resources set reserve = reserve - v_units
    where region_id = f.region_id and resource = f.resource;
  update public.players set energy = energy - p_energy, work_exp = work_exp + p_energy where id = v_uid;

  -- İşçinin maaşı
  if f.resource = 'gold' then
    v_wage_gold := v_wage_units;
    perform private.change_item(v_uid, 'gold', v_wage_gold, 'work_wage', v_ref);
  else
    v_wage_money := floor(v_wage_units * v_unit_value);
    perform private.change_item(v_uid, 'money', v_wage_money, 'work_wage', v_ref);
  end if;

  -- Devletin vergisi
  if v_tax_units > 0 then
    perform private.state_add(v_state, f.resource, v_tax_units);
  end if;

  -- Fabrika sahibinin payı (devlet fabrikasında devlete)
  if v_owner_units > 0 then
    if f.owner_id is not null then
      perform private.change_item(f.owner_id, f.resource, v_owner_units, 'factory_output', v_ref);
    elsif v_state is not null then
      perform private.state_add(v_state, f.resource, v_owner_units);
    end if;
  end if;

  perform private.add_xp(v_uid, (private.cfg('work_xp') * p_energy / v_step)::integer);

  return jsonb_build_object(
    'resource', f.resource, 'units', round(v_units, 2), 'energy_spent', p_energy,
    'wage_money', v_wage_money, 'wage_gold', round(v_wage_gold, 2),
    'tax_units', round(v_tax_units, 2), 'owner_units', round(v_owner_units, 2),
    'xp', (private.cfg('work_xp') * p_energy / v_step)::integer);
end;
$$;

create or replace function public.join_factory(p_factory bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.assert_not_traveling(v_uid);
  select * into p from public.players where id = v_uid for update;
  if not exists (select 1 from public.factories where id = p_factory and region_id = p.region_id) then
    raise exception 'fabrika bu bölgede değil' using errcode = 'P0001';
  end if;
  update public.players set factory_id = p_factory where id = v_uid;
end;
$$;

create or replace function public.build_factory(p_resource text, p_name text, p_wage_pct integer)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  v_id bigint;
  v_name text := trim(p_name);
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.assert_not_traveling(v_uid);
  select * into p from public.players where id = v_uid for update;
  if not exists (select 1 from public.region_resources
                 where region_id = p.region_id and resource = p_resource and idx > 0) then
    raise exception 'bu bölgede bu kaynak yok' using errcode = 'P0001';
  end if;
  if char_length(v_name) not between 3 and 30 then
    raise exception 'fabrika adı 3-30 karakter olmalı' using errcode = 'P0001';
  end if;
  if p_wage_pct is null or p_wage_pct < 0 or p_wage_pct > 100 - private.cfg('work_tax_pct') then
    raise exception 'maaş oranı geçersiz' using errcode = 'P0001';
  end if;
  if (select count(*) from public.factories where owner_id = v_uid) >= private.cfg('factory_max_per_player') then
    raise exception 'fabrika sınırına ulaştın' using errcode = 'P0001';
  end if;

  perform private.change_balance(v_uid, 'money', -private.cfg('factory_build_money'), 'factory_build', jsonb_build_object('resource', p_resource));
  perform private.change_balance(v_uid, 'gold', -private.cfg('factory_build_gold'), 'factory_build', jsonb_build_object('resource', p_resource));

  insert into public.factories (owner_id, region_id, resource, name, wage_pct)
    values (v_uid, p.region_id, p_resource, v_name, p_wage_pct)
    returning id into v_id;
  return v_id;
end;
$$;

revoke all on function public.region_info(bigint), public.travel(bigint), public.rush_travel() from public, anon;
grant execute on function public.region_info(bigint), public.travel(bigint), public.rush_travel() to authenticated;

insert into public.game_config (key, value, note) values
  ('travel_money_base', 1000, 'seyahat sabit ücreti'),
  ('travel_money_per_km', 15, 'km başına seyahat ücreti'),
  ('travel_sec_per_km', 1.5, 'km başına seyahat süresi (sn)'),
  ('travel_min_sec', 120, 'en kısa seyahat süresi (sn)'),
  ('travel_rush_gold_per_10min', 1, 'kalan yolculuğu altınla bitirme: başlayan her 10 dk için')
on conflict (key) do update set value = excluded.value, note = excluded.note;
