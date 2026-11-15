-- =====================================================================
-- Faz 1 ekonomi: kaynaklar, bölge rezervleri, fabrikalar, istihdam, depo, devlet bütçesi
--
-- Çalışma formülü (10 enerji başına üretim, kaynak birimi):
--   değer = work_base_value
--         × (1 + (fabrika seviyesi − 1) × factory_level_bonus)
--         × (1 + dayanıklılık × work_endurance_bonus)
--         × (1 + min(work_exp_bonus_max, çalışma tecrübesi / work_exp_full))
--         × (bölge kaynak endeksi / 5)
--   birim = değer / kaynağın referans değeri
-- Üretim paylaşımı: işçi maaş %'si, devlet vergi %'si, kalan fabrika sahibine
-- (devlet fabrikasında devlete). Altın madeninde maaş altın, diğerlerinde para ödenir.
-- Bölge rezervi üretim kadar azalır ve her gün (İstanbul saatiyle) dolar.
-- Faz 2'de günlük dolum yerini devletin "kaynak araştırması" kararına bırakacak.
-- =====================================================================

-- Eski geçici çalışma (bölgesiz altın madeni) kaldırılıyor.
drop function if exists public.do_work();
alter table public.regions
  drop column if exists gold_reserve,
  drop column if exists gold_reserve_max,
  drop column if exists oil_reserve,
  drop column if exists ore_reserve;
delete from public.game_config where key in ('work_money', 'work_gold');

-- ---------------------------------------------------------------------
-- Tablolar
-- ---------------------------------------------------------------------
create table public.resources (
  key text primary key check (key in ('gold', 'oil', 'ore', 'uranium', 'diamonds')),
  name text not null,
  unit_value numeric not null check (unit_value > 0), -- maaş ve üretim hesabındaki referans değer (para)
  sort smallint not null default 0
);

create table public.region_resources (
  region_id bigint not null references public.regions (id) on delete cascade,
  resource text not null references public.resources (key),
  idx smallint not null check (idx between 0 and 10),
  reserve numeric(18, 2) not null default 0 check (reserve >= 0),
  reserve_max numeric(18, 2) not null default 0 check (reserve_max >= 0),
  refilled_on date,
  primary key (region_id, resource)
);
create index region_resources_resource_idx on public.region_resources (resource);

create table public.factories (
  id bigint generated always as identity primary key,
  owner_id uuid references public.players (id) on delete set null, -- null: devlet fabrikası
  region_id bigint not null references public.regions (id),
  resource text not null references public.resources (key),
  name text not null check (char_length(name) between 3 and 30),
  level integer not null default 1 check (level >= 1),
  wage_pct smallint not null check (wage_pct between 0 and 100),
  created_at timestamptz not null default now()
);
create index factories_region_idx on public.factories (region_id);
create index factories_owner_idx on public.factories (owner_id);
create index factories_resource_idx on public.factories (resource);

alter table public.players
  add column factory_id bigint references public.factories (id) on delete set null,
  add column work_exp bigint not null default 0 check (work_exp >= 0);
create index players_factory_id_idx on public.players (factory_id);

-- Oyuncu deposu (petrol, cevher, uranyum, elmas). Para ve altın players tablosunda.
create table public.player_resources (
  player_id uuid not null references public.players (id) on delete cascade,
  resource text not null references public.resources (key) check (resource <> 'gold'),
  amount numeric(18, 2) not null default 0 check (amount >= 0),
  primary key (player_id, resource)
);
create index player_resources_resource_idx on public.player_resources (resource);

-- Devlet bütçesi: para, altın ve kaynaklar tek tabloda.
create table public.state_budget (
  state_id bigint not null references public.states (id) on delete cascade,
  item text not null check (item in ('money', 'gold', 'oil', 'ore', 'uranium', 'diamonds')),
  amount numeric(20, 2) not null default 0 check (amount >= 0),
  primary key (state_id, item)
);

-- Defter artık kaynak hareketlerini de tutar.
alter table public.ledger drop constraint if exists ledger_currency_check;
alter table public.ledger add constraint ledger_currency_check
  check (currency in ('money', 'gold', 'oil', 'ore', 'uranium', 'diamonds'));

-- ---------------------------------------------------------------------
-- RLS
-- ---------------------------------------------------------------------
alter table public.resources enable row level security;
alter table public.region_resources enable row level security;
alter table public.factories enable row level security;
alter table public.player_resources enable row level security;
alter table public.state_budget enable row level security;

create policy resources_read on public.resources for select to authenticated using (true);
create policy region_resources_read on public.region_resources for select to authenticated using (true);
create policy factories_read on public.factories for select to authenticated using (true);
create policy player_resources_read_own on public.player_resources for select to authenticated
  using ((select auth.uid()) = player_id);
create policy state_budget_read on public.state_budget for select to authenticated using (true);

revoke insert, update, delete on public.resources, public.region_resources, public.factories,
  public.player_resources, public.state_budget from anon, authenticated;
revoke all on public.resources, public.region_resources, public.factories,
  public.player_resources, public.state_budget from anon;

-- İşyeri herkese açık bilgidir (Rival Regions'ta profilde görünür).
grant select (factory_id) on public.players to authenticated;

-- ---------------------------------------------------------------------
-- Yardımcılar
-- ---------------------------------------------------------------------

-- Para/altın için change_balance'a, kaynaklar için depoya yazar; hepsi deftere düşer.
create or replace function private.change_item(p_player uuid, p_item text, p_amount numeric, p_reason text, p_ref jsonb default null)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_after numeric;
begin
  if p_amount = 0 then
    return null;
  end if;
  if p_item in ('money', 'gold') then
    return private.change_balance(p_player, p_item, p_amount, p_reason, p_ref);
  end if;
  insert into public.player_resources (player_id, resource, amount)
    values (p_player, p_item, 0)
    on conflict (player_id, resource) do nothing;
  update public.player_resources set amount = amount + p_amount
    where player_id = p_player and resource = p_item and amount + p_amount >= 0
    returning amount into v_after;
  if v_after is null then
    raise exception 'yetersiz kaynak' using errcode = 'P0001';
  end if;
  insert into public.ledger (player_id, currency, amount, balance_after, reason, ref)
    values (p_player, p_item, p_amount, v_after, p_reason, p_ref);
  return v_after;
end;
$$;

create or replace function private.state_add(p_state bigint, p_item text, p_amount numeric)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.state_budget (state_id, item, amount)
    values (p_state, p_item, p_amount)
    on conflict (state_id, item) do update set amount = public.state_budget.amount + excluded.amount;
$$;

-- Bölge rezervlerini gün değiştiyse doldurur.
create or replace function private.refill_reserves(p_region bigint)
returns void
language sql
security definer
set search_path = ''
as $$
  update public.region_resources
    set reserve = reserve_max, refilled_on = (now() at time zone 'Europe/Istanbul')::date
    where region_id = p_region
      and (refilled_on is null or refilled_on < (now() at time zone 'Europe/Istanbul')::date);
$$;

-- Bir oyuncunun bir fabrikada 10 enerjiyle üreteceği kaynak birimi (rezerv sınırı hariç).
create or replace function private.work_units(p public.players, f public.factories)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select private.cfg('work_base_value')
       * (1 + (f.level - 1) * private.cfg('factory_level_bonus'))
       * (1 + p.endurance * private.cfg('work_endurance_bonus'))
       * (1 + least(private.cfg('work_exp_bonus_max'), p.work_exp / private.cfg('work_exp_full')))
       * rr.idx / 5.0
       / r.unit_value
  from public.region_resources rr
  join public.resources r on r.key = rr.resource
  where rr.region_id = f.region_id and rr.resource = f.resource;
$$;

revoke all on function private.change_item(uuid, text, numeric, text, jsonb), private.state_add(bigint, text, numeric),
  private.refill_reserves(bigint), private.work_units(public.players, public.factories)
  from public, anon, authenticated;

-- Yeni oyuncu bölgesinin devlet altın madeninde işe başlar, böylece ilk dakikadan çalışabilir.
create or replace function public.create_player(p_nickname text, p_home_region bigint)
returns public.players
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
  if not exists (select 1 from public.regions where id = p_home_region and is_starter) then
    raise exception 'bu bölgede başlanamaz';
  end if;
  insert into public.players (id, nickname, home_region_id, region_id, energy, money, factory_id)
    values (v_uid, trim(p_nickname), p_home_region, p_home_region,
            private.cfg('energy_max')::integer, private.cfg('start_money')::bigint,
            (select id from public.factories
              where region_id = p_home_region and owner_id is null and resource = 'gold'
              order by id limit 1))
    returning * into p;
  insert into public.daily_rewards (player_id) values (v_uid);
  return p;
end;
$$;

-- ---------------------------------------------------------------------
-- Oyun fonksiyonları
-- ---------------------------------------------------------------------

-- Ekonomi ekranının tüm verisi tek çağrıda.
create or replace function public.economy_overview()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  v_tax numeric := private.cfg('work_tax_pct');
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into p from public.players where id = v_uid;
  if not found then
    raise exception 'oyuncu bulunamadı';
  end if;
  perform private.refill_reserves(p.region_id);

  return jsonb_build_object(
    'region', (select jsonb_build_object('id', g.id, 'name', g.name) from public.regions g where g.id = p.region_id),
    'tax_pct', v_tax,
    'employed_factory_id', p.factory_id,
    'resources', coalesce((
      select jsonb_agg(jsonb_build_object(
        'key', r.key, 'name', r.name, 'unit_value', r.unit_value,
        'idx', rr.idx, 'reserve', rr.reserve, 'reserve_max', rr.reserve_max) order by r.sort)
      from public.resources r
      join public.region_resources rr on rr.resource = r.key and rr.region_id = p.region_id), '[]'::jsonb),
    'factories', coalesce((
      select jsonb_agg(x order by (x->>'per10_value')::numeric desc, (x->>'id')::bigint)
      from (
        select jsonb_build_object(
          'id', f.id, 'name', f.name, 'resource', f.resource, 'level', f.level, 'wage_pct', f.wage_pct,
          'is_state', f.owner_id is null, 'is_own', f.owner_id = v_uid,
          'owner', (select o.nickname from public.players o where o.id = f.owner_id),
          'workers', (select count(*) from public.players w where w.factory_id = f.id),
          'per10_units', round(u.units, 2),
          'per10_wage', case when f.resource = 'gold'
                             then floor(u.units * f.wage_pct) / 100.0
                             else floor(u.units * f.wage_pct / 100.0 * r.unit_value) end,
          'per10_value', u.units * f.wage_pct / 100.0 * r.unit_value
        ) as x
        from public.factories f
        join public.resources r on r.key = f.resource
        cross join lateral (select private.work_units(p, f) as units) u
        where f.region_id = p.region_id
      ) s), '[]'::jsonb),
    'storage', coalesce((
      select jsonb_agg(jsonb_build_object('resource', pr.resource, 'amount', pr.amount))
      from public.player_resources pr where pr.player_id = v_uid and pr.amount > 0), '[]'::jsonb),
    'my_factories', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', f.id, 'name', f.name, 'resource', f.resource, 'level', f.level, 'wage_pct', f.wage_pct,
        'region', g.name, 'workers', (select count(*) from public.players w where w.factory_id = f.id)) order by f.id)
      from public.factories f join public.regions g on g.id = f.region_id
      where f.owner_id = v_uid), '[]'::jsonb)
  );
end;
$$;

-- Bulunduğun bölgedeki bir fabrikada işe girer (öncekinden ayrılır).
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
  select * into p from public.players where id = v_uid for update;
  if not exists (select 1 from public.factories where id = p_factory and region_id = p.region_id) then
    raise exception 'fabrika bu bölgede değil' using errcode = 'P0001';
  end if;
  update public.players set factory_id = p_factory where id = v_uid;
end;
$$;

create or replace function public.leave_factory()
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is null then
    raise exception 'giriş gerekli';
  end if;
  update public.players set factory_id = null where id = (select auth.uid());
end;
$$;

-- Çalışır. p_energy: harcanacak enerji (work_energy'nin katı).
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

-- Bulunduğun bölgede fabrika kurar.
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

-- Fabrika seviyesi yükseltir. Maliyet: para = factory_upgrade_money × seviye², altın = factory_upgrade_gold × seviye.
create or replace function public.upgrade_factory(p_factory bigint)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  f public.factories;
  v_ref jsonb;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into f from public.factories where id = p_factory and owner_id = v_uid for update;
  if not found then
    raise exception 'bu fabrika senin değil' using errcode = 'P0001';
  end if;
  if f.level >= private.cfg('factory_max_level') then
    raise exception 'fabrika en üst seviyede' using errcode = 'P0001';
  end if;
  v_ref := jsonb_build_object('factory', f.id, 'level', f.level + 1);
  perform private.change_balance(v_uid, 'money', -(private.cfg('factory_upgrade_money') * f.level::numeric ^ 2), 'factory_upgrade', v_ref);
  perform private.change_balance(v_uid, 'gold', -(private.cfg('factory_upgrade_gold') * f.level), 'factory_upgrade', v_ref);
  update public.factories set level = level + 1 where id = f.id returning level into f.level;
  return f.level;
end;
$$;

create or replace function public.set_factory_wage(p_factory bigint, p_wage_pct integer)
returns void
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
  if p_wage_pct is null or p_wage_pct < 0 or p_wage_pct > 100 - private.cfg('work_tax_pct') then
    raise exception 'maaş oranı geçersiz' using errcode = 'P0001';
  end if;
  update public.factories set wage_pct = p_wage_pct where id = p_factory and owner_id = v_uid;
  if not found then
    raise exception 'bu fabrika senin değil' using errcode = 'P0001';
  end if;
end;
$$;

revoke all on function public.economy_overview(), public.join_factory(bigint), public.leave_factory(),
  public.work(integer), public.build_factory(text, text, integer), public.upgrade_factory(bigint),
  public.set_factory_wage(bigint, integer) from public, anon;
grant execute on function public.economy_overview(), public.join_factory(bigint), public.leave_factory(),
  public.work(integer), public.build_factory(text, text, integer), public.upgrade_factory(bigint),
  public.set_factory_wage(bigint, integer) to authenticated;
