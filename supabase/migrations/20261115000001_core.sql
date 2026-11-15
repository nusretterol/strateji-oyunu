-- =====================================================================
-- Faz 1 çekirdek şema: oyuncu, bölge, devlet, perk, çalışma, günlük ödül
-- Kural: istemci hiçbir tabloya doğrudan yazamaz. Her değişiklik aşağıdaki
-- güvenli fonksiyonlardan geçer ve para/altın hareketleri deftere (ledger) yazılır.
-- =====================================================================

create schema if not exists private;

-- ---------------------------------------------------------------------
-- Ayarlar: ekonomi tablosundaki katsayılar. Yönetim panelinden değiştirilir.
-- ---------------------------------------------------------------------
create table public.game_config (
  key text primary key,
  value numeric not null,
  note text
);

create table public.energy_regen (
  health_index smallint primary key check (health_index between 1 and 11),
  per_10min smallint not null check (per_10min > 0)
);

-- ---------------------------------------------------------------------
-- Dünya
-- ---------------------------------------------------------------------
create table public.states (
  id bigint generated always as identity primary key,
  name text not null unique,
  gov_form text not null default 'presidential'
    check (gov_form in ('presidential', 'parliamentary', 'dictatorship', 'monarchy', 'single_party', 'neutral')),
  capital_region_id bigint,
  created_at timestamptz not null default now()
);

create table public.regions (
  id bigint generated always as identity primary key,
  name text not null unique,
  country text not null,
  state_id bigint references public.states (id),
  health_index smallint not null default 5 check (health_index between 1 and 11),
  education_index smallint not null default 5 check (education_index between 1 and 11),
  military_index smallint not null default 5 check (military_index between 1 and 11),
  development_index smallint not null default 5 check (development_index between 1 and 11),
  gold_reserve integer not null default 0 check (gold_reserve >= 0),
  gold_reserve_max integer not null default 0 check (gold_reserve_max >= 0),
  oil_reserve integer not null default 0 check (oil_reserve >= 0),
  ore_reserve integer not null default 0 check (ore_reserve >= 0),
  is_starter boolean not null default false
);
create index regions_state_id_idx on public.regions (state_id);

alter table public.states
  add constraint states_capital_fk foreign key (capital_region_id) references public.regions (id);
create index states_capital_region_id_idx on public.states (capital_region_id);

-- ---------------------------------------------------------------------
-- Oyuncu
-- ---------------------------------------------------------------------
create table public.players (
  id uuid primary key references auth.users (id) on delete cascade,
  nickname text not null unique check (char_length(nickname) between 3 and 20),
  level integer not null default 1 check (level >= 1),
  xp bigint not null default 0 check (xp >= 0),
  strength integer not null default 30,
  education integer not null default 30,
  endurance integer not null default 30,
  energy integer not null default 200 check (energy >= 0),
  energy_updated_at timestamptz not null default now(),
  money bigint not null default 0 check (money >= 0),
  gold numeric(14, 2) not null default 0 check (gold >= 0),
  premium_until timestamptz,
  home_region_id bigint not null references public.regions (id),
  region_id bigint not null references public.regions (id),
  created_at timestamptz not null default now()
);
create index players_home_region_id_idx on public.players (home_region_id);
create index players_region_id_idx on public.players (region_id);

create table public.perk_training (
  player_id uuid primary key references public.players (id) on delete cascade,
  perk text not null check (perk in ('strength', 'education', 'endurance')),
  target_level integer not null,
  paid_with text not null check (paid_with in ('money', 'gold')),
  started_at timestamptz not null default now(),
  ends_at timestamptz not null
);
create index perk_training_ends_at_idx on public.perk_training (ends_at);

create table public.daily_rewards (
  player_id uuid primary key references public.players (id) on delete cascade,
  streak smallint not null default 0,
  last_claim_date date
);

-- Defter: her para ve altın hareketi geri alınamaz bir kayıt.
create table public.ledger (
  id bigint generated always as identity primary key,
  player_id uuid not null references public.players (id) on delete cascade,
  currency text not null check (currency in ('money', 'gold')),
  amount numeric(18, 2) not null check (amount <> 0),
  balance_after numeric(18, 2) not null,
  reason text not null,
  ref jsonb,
  created_at timestamptz not null default now()
);
create index ledger_player_created_idx on public.ledger (player_id, created_at desc);

-- ---------------------------------------------------------------------
-- RLS: okuma izinleri. Yazma politikası yok; yazma yalnız fonksiyonlarla.
-- ---------------------------------------------------------------------
alter table public.game_config enable row level security;
alter table public.energy_regen enable row level security;
alter table public.states enable row level security;
alter table public.regions enable row level security;
alter table public.players enable row level security;
alter table public.perk_training enable row level security;
alter table public.daily_rewards enable row level security;
alter table public.ledger enable row level security;

create policy game_config_read on public.game_config for select to authenticated using (true);
create policy energy_regen_read on public.energy_regen for select to authenticated using (true);
create policy states_read on public.states for select to authenticated using (true);
create policy regions_read on public.regions for select to authenticated using (true);
create policy players_read_own on public.players for select to authenticated using ((select auth.uid()) = id);
create policy perk_training_read_own on public.perk_training for select to authenticated using ((select auth.uid()) = player_id);
create policy daily_rewards_read_own on public.daily_rewards for select to authenticated using ((select auth.uid()) = player_id);
create policy ledger_read_own on public.ledger for select to authenticated using ((select auth.uid()) = player_id);

revoke insert, update, delete on all tables in schema public from anon, authenticated;

-- Başka oyuncuların herkese açık profili (seviye, takma ad, bölge). Bakiye ve enerji görünmez.
create view public.player_profiles with (security_invoker = false) as
  select id, nickname, level, home_region_id, region_id, created_at from public.players;
revoke all on public.player_profiles from anon;
grant select on public.player_profiles to authenticated;

-- ---------------------------------------------------------------------
-- Yardımcılar (private şeması API'ye açık değildir)
-- ---------------------------------------------------------------------
create or replace function private.cfg(p_key text)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select value from public.game_config where key = p_key;
$$;

create or replace function private.is_premium(p public.players)
returns boolean
language sql
stable
set search_path = ''
as $$
  select p.premium_until is not null and p.premium_until > now();
$$;

-- Enerjiyi son güncellemeden bu yana geçen 10 dakikalık dilimlere göre yeniler.
create or replace function private.refresh_energy(p_player uuid)
returns public.players
language plpgsql
security definer
set search_path = ''
as $$
declare
  p public.players;
  v_rate integer;
  v_max integer;
  v_ticks integer;
begin
  select * into p from public.players where id = p_player for update;
  if not found then
    raise exception 'oyuncu bulunamadı';
  end if;

  select e.per_10min into v_rate
  from public.regions r join public.energy_regen e on e.health_index = r.health_index
  where r.id = p.region_id;

  v_max := case when private.is_premium(p) then private.cfg('energy_max_premium') else private.cfg('energy_max') end;
  v_ticks := floor(extract(epoch from (now() - p.energy_updated_at)) / 600);

  if v_ticks > 0 then
    update public.players
      set energy = greatest(energy, least(v_max, energy + v_ticks * v_rate)),
          energy_updated_at = energy_updated_at + make_interval(secs => v_ticks * 600)
      where id = p_player
      returning * into p;
  end if;
  return p;
end;
$$;

-- Bakiye değiştirir ve deftere yazar. Eksiye düşürmez.
create or replace function private.change_balance(p_player uuid, p_currency text, p_amount numeric, p_reason text, p_ref jsonb default null)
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
  if p_currency = 'money' then
    update public.players set money = money + p_amount::bigint
      where id = p_player and money + p_amount::bigint >= 0
      returning money into v_after;
  elsif p_currency = 'gold' then
    update public.players set gold = gold + p_amount
      where id = p_player and gold + p_amount >= 0
      returning gold into v_after;
  else
    raise exception 'geçersiz para birimi';
  end if;

  if v_after is null then
    raise exception 'yetersiz bakiye' using errcode = 'P0001';
  end if;

  insert into public.ledger (player_id, currency, amount, balance_after, reason, ref)
    values (p_player, p_currency, p_amount, v_after, p_reason, p_ref);
  return v_after;
end;
$$;

create or replace function private.add_xp(p_player uuid, p_xp integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  update public.players set xp = xp + p_xp where id = p_player;
  -- Seviye eşiği: seviye × xp_per_level
  update public.players
    set level = level + 1, xp = xp - level * private.cfg('xp_per_level')::bigint
    where id = p_player and xp >= level * private.cfg('xp_per_level')::bigint;
end;
$$;

-- Perk süresi (saniye) ve maliyet. Ekonomi tablosundaki formülle aynı.
create or replace function private.perk_quote(p_target integer, p_edu_index integer, p_paid_with text, p_premium boolean)
returns table (seconds integer, money_cost bigint, gold_cost integer)
language plpgsql
stable
set search_path = ''
as $$
declare
  v_mult numeric := 1;
  v_k numeric;
begin
  if p_target <= private.cfg('perk_low_threshold_2') then
    v_mult := private.cfg('perk_low_mult_1') * private.cfg('perk_low_mult_2');
  elsif p_target <= private.cfg('perk_low_threshold_1') then
    v_mult := private.cfg('perk_low_mult_1');
  end if;
  v_k := case when p_paid_with = 'gold' then private.cfg('perk_k_gold') else private.cfg('perk_k_money') end;
  seconds := ceil(v_k * p_target ^ 2 * (1 - p_edu_index / 50.0) * v_mult
                  * case when p_premium then private.cfg('perk_premium_mult') else 1 end);
  money_cost := (private.cfg('perk_money_coef') * p_target ^ 2)::bigint;
  gold_cost := ceil(private.cfg('perk_gold_coef') * p_target ^ 2);
  return next;
end;
$$;

revoke all on all functions in schema private from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- İstemcinin çağırabildiği oyun fonksiyonları
-- ---------------------------------------------------------------------

-- İlk girişte karakter oluşturur.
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
  insert into public.players (id, nickname, home_region_id, region_id, energy, money)
    values (v_uid, trim(p_nickname), p_home_region, p_home_region,
            private.cfg('energy_max')::integer, private.cfg('start_money')::bigint)
    returning * into p;
  insert into public.daily_rewards (player_id) values (v_uid);
  return p;
end;
$$;

-- Bölgedeki altın madeninde çalışır.
create or replace function public.do_work()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  v_cost integer := private.cfg('work_energy')::integer;
  v_money bigint := private.cfg('work_money')::bigint;
  v_gold numeric := 0;
  v_reserve integer;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  p := private.refresh_energy(v_uid);
  if p.energy < v_cost then
    raise exception 'yetersiz enerji' using errcode = 'P0001';
  end if;

  update public.regions set gold_reserve = gold_reserve - 1
    where id = p.region_id and gold_reserve > 0
    returning gold_reserve into v_reserve;
  if v_reserve is not null then
    v_gold := private.cfg('work_gold');
  end if;

  update public.players set energy = energy - v_cost where id = v_uid;
  perform private.change_balance(v_uid, 'money', v_money, 'work', jsonb_build_object('region', p.region_id));
  if v_gold > 0 then
    perform private.change_balance(v_uid, 'gold', v_gold, 'work', jsonb_build_object('region', p.region_id));
  end if;
  perform private.add_xp(v_uid, private.cfg('work_xp')::integer);

  return jsonb_build_object('money', v_money, 'gold', v_gold, 'energy_spent', v_cost);
end;
$$;

-- Perk eğitimi başlatır. Aynı anda tek eğitim.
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
    raise exception 'zaten bir perk eğitiliyor' using errcode = 'P0001';
  end if;

  v_current := case p_perk when 'strength' then p.strength when 'education' then p.education else p.endurance end;
  if v_current + 1 > private.cfg('perk_max')::integer then
    raise exception 'perk tavanda';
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

-- Süresi dolan eğitimi tamamlar. Hem istemci hem zamanlayıcı çağırabilir.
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
  return true;
end;
$$;
revoke all on function private.complete_perk(uuid) from public, anon, authenticated;

create or replace function public.finish_perk()
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if (select auth.uid()) is null then
    raise exception 'giriş gerekli';
  end if;
  return private.complete_perk((select auth.uid()));
end;
$$;

-- Kalan süreyi altınla bitirir. Fiyat: her başlayan 10 dakika için perk_rush_gold_per_10min altın.
create or replace function public.rush_perk()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  t public.perk_training;
  v_cost integer;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into t from public.perk_training where player_id = v_uid for update;
  if not found then
    raise exception 'eğitim yok';
  end if;
  v_cost := greatest(1, ceil(extract(epoch from (t.ends_at - now())) / 600.0)::integer)
            * private.cfg('perk_rush_gold_per_10min')::integer;
  perform private.change_balance(v_uid, 'gold', -v_cost, 'perk_rush', jsonb_build_object('perk', t.perk));
  update public.perk_training set ends_at = now() where player_id = v_uid;
  perform private.complete_perk(v_uid);
  return v_cost;
end;
$$;

-- Günlük giriş ödülü: seri 7 günlük döngü, bir gün atlanırsa sıfırlanır.
create or replace function public.claim_daily_reward()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  d public.daily_rewards;
  v_today date := (now() at time zone 'Europe/Istanbul')::date;
  v_streak integer;
  v_gold numeric;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into d from public.daily_rewards where player_id = v_uid for update;
  if not found then
    raise exception 'oyuncu bulunamadı';
  end if;
  if d.last_claim_date = v_today then
    raise exception 'bugünün ödülü alındı' using errcode = 'P0001';
  end if;
  v_streak := case when d.last_claim_date = v_today - 1 then d.streak % 7 + 1 else 1 end;
  v_gold := private.cfg('streak_day_' || v_streak);
  update public.daily_rewards set streak = v_streak, last_claim_date = v_today where player_id = v_uid;
  perform private.change_balance(v_uid, 'gold', v_gold, 'daily_reward', jsonb_build_object('day', v_streak));
  return jsonb_build_object('day', v_streak, 'gold', v_gold);
end;
$$;

-- Ekranların ihtiyaç duyduğu güncel durum (enerji yenilenmiş hali).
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
  return private.refresh_energy((select auth.uid()));
end;
$$;

revoke all on function public.create_player(text, bigint), public.do_work(), public.start_perk(text, text),
  public.finish_perk(), public.rush_perk(), public.claim_daily_reward(), public.get_me() from public, anon;
grant execute on function public.create_player(text, bigint), public.do_work(), public.start_perk(text, text),
  public.finish_perk(), public.rush_perk(), public.claim_daily_reward(), public.get_me() to authenticated;
