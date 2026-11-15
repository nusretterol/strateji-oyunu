-- =====================================================================
-- Savaş: silahlar, hasar, eğitim savaşı, saldırı ve devrim
--
-- Hasar (10 enerji başına):
--   dmg_base × (1 + Güç × dmg_strength) × (1 + seviye × dmg_level) + silahın hasarı
--   Silah kullanılırsa her 10 enerjide 1 adet harcanır.
-- Savaş türleri:
--   training   : hep açık; vuranlar XP ve biraz altın kazanır, il değişmez
--   attack     : devlet yöneticisi komşu ili hedef alır; süre sonunda saldıran
--                toplam hasarı fazlaysa il saldıran devlete geçer
--   revolution : bir ilde bulunan oyuncu başlatır; devrimciler kazanırsa il
--                yeni bir devlet olur, başlatan oyuncu yöneticisi olur
-- Her iki tarafa da herkes vurabilir. Savaşlar süresi dolunca kendiliğinden sonuçlanır.
-- Not: Savaş ilanı Faz 2'de meclis oylamasına bağlanacak; şimdilik devlet yöneticisinde.
-- =====================================================================

-- Silahlar depoda ve pazarda kaynak gibi durur.
alter table public.resources drop constraint if exists resources_key_check;
alter table public.market_offers drop constraint if exists market_offers_item_check;
alter table public.market_offers add constraint market_offers_item_fk foreign key (item) references public.resources (key);
create index if not exists market_offers_item_fk_idx on public.market_offers (item);
alter table public.ledger drop constraint if exists ledger_currency_check;
alter table public.ledger add constraint ledger_currency_check
  check (currency in ('money', 'gold', 'oil', 'ore', 'uranium', 'diamonds', 'tanks', 'aircraft', 'missiles'));

create table public.weapons (
  key text primary key references public.resources (key),
  damage integer not null check (damage > 0), -- 10 enerjilik vuruşa eklenen hasar
  cost_oil numeric not null default 0,
  cost_ore numeric not null default 0,
  cost_uranium numeric not null default 0,
  cost_money bigint not null default 0,
  sort smallint not null default 0
);
alter table public.weapons enable row level security;
create policy weapons_read on public.weapons for select to authenticated using (true);
revoke insert, update, delete on public.weapons from anon, authenticated;
revoke all on public.weapons from anon;

alter table public.states
  add column leader_id uuid references public.players (id) on delete set null,
  add column color text not null default '#4DB8FF';
create unique index states_leader_idx on public.states (leader_id);

create table public.wars (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('training', 'attack', 'revolution')),
  region_id bigint references public.regions (id), -- hedef il (eğitimde boş)
  attacker_state_id bigint references public.states (id), -- devrimde boş
  defender_state_id bigint references public.states (id),
  started_by uuid references public.players (id) on delete set null,
  started_at timestamptz not null default now(),
  ends_at timestamptz, -- eğitimde boş
  attacker_damage bigint not null default 0,
  defender_damage bigint not null default 0,
  winner text check (winner in ('attacker', 'defender')),
  finished_at timestamptz
);
create index wars_active_idx on public.wars (finished_at, ends_at);
create index wars_region_idx on public.wars (region_id);
create index wars_attacker_idx on public.wars (attacker_state_id);
create index wars_defender_idx on public.wars (defender_state_id);
create index wars_started_by_idx on public.wars (started_by);
-- Bir ilde aynı anda tek savaş
create unique index wars_one_active_per_region on public.wars (region_id) where finished_at is null and region_id is not null;

create table public.war_damage (
  war_id bigint not null references public.wars (id) on delete cascade,
  player_id uuid not null references public.players (id) on delete cascade,
  side text not null check (side in ('attacker', 'defender')),
  damage bigint not null default 0,
  primary key (war_id, player_id, side)
);
create index war_damage_player_idx on public.war_damage (player_id);
create index war_damage_top_idx on public.war_damage (war_id, side, damage desc);

alter table public.wars enable row level security;
alter table public.war_damage enable row level security;
create policy wars_read on public.wars for select to authenticated using (true);
create policy war_damage_read on public.war_damage for select to authenticated using (true);
revoke insert, update, delete on public.wars, public.war_damage from anon, authenticated;
revoke all on public.wars, public.war_damage from anon;

-- ---------------------------------------------------------------------
-- Yardımcılar
-- ---------------------------------------------------------------------
create or replace function private.damage_per_10(p public.players, p_weapon text)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select private.cfg('dmg_base')
       * (1 + p.strength * private.cfg('dmg_strength'))
       * (1 + p.level * private.cfg('dmg_level'))
       + coalesce((select damage from public.weapons where key = p_weapon), 0);
$$;

-- Süresi dolan savaşları sonuçlandırır ve ili kazanana verir.
create or replace function private.resolve_wars()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  w public.wars;
  v_count integer := 0;
  v_state bigint;
  v_name text;
  v_n integer;
begin
  for w in
    select * from public.wars
    where finished_at is null and ends_at is not null and ends_at <= now()
    order by id
    for update skip locked
  loop
    v_count := v_count + 1;
    if w.attacker_damage > w.defender_damage then
      update public.wars set winner = 'attacker', finished_at = now() where id = w.id;
      if w.kind = 'attack' then
        update public.regions set state_id = w.attacker_state_id where id = w.region_id;
      elsif w.kind = 'revolution' then
        -- Yeni devlet: ilin adıyla; başlatan oyuncu yönetici (başka devleti yönetmiyorsa)
        select name || ' Cumhuriyeti' into v_name from public.regions where id = w.region_id;
        v_n := 1;
        while exists (select 1 from public.states where name = v_name) loop
          v_n := v_n + 1;
          v_name := v_name || ' ' || v_n;
        end loop;
        insert into public.states (name, gov_form, capital_region_id, leader_id, color)
          values (v_name, 'presidential', w.region_id,
                  case when exists (select 1 from public.states where leader_id = w.started_by) then null else w.started_by end,
                  (array['#FF8FD0', '#A98BFF', '#FFC83D', '#2EE6A6', '#FF5A6E', '#E0915A', '#7C8BA8'])[1 + w.id % 7])
          returning id into v_state;
        update public.regions set state_id = v_state where id = w.region_id;
      end if;
      -- Başkent el değiştirdiyse eski devlet kalan bir ilini başkent yapar
      update public.states s
        set capital_region_id = (select r.id from public.regions r where r.state_id = s.id order by r.dev_score desc, r.id limit 1)
        where s.id = w.defender_state_id and s.capital_region_id = w.region_id;
    else
      update public.wars set winner = 'defender', finished_at = now() where id = w.id;
    end if;
  end loop;
  return v_count;
end;
$$;

revoke all on function private.damage_per_10(public.players, text), private.resolve_wars() from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- Oyun fonksiyonları
-- ---------------------------------------------------------------------

-- Depodaki kaynaklardan silah üretir.
create or replace function public.craft_weapon(p_weapon text, p_qty integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  wp public.weapons;
  v_ref jsonb;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into wp from public.weapons where key = p_weapon;
  if not found then
    raise exception 'geçersiz silah' using errcode = 'P0001';
  end if;
  if p_qty is null or p_qty < 1 or p_qty > 100000 then
    raise exception 'miktar geçersiz' using errcode = 'P0001';
  end if;
  perform 1 from public.players where id = v_uid for update;
  v_ref := jsonb_build_object('weapon', p_weapon, 'qty', p_qty);
  if wp.cost_oil > 0 then perform private.change_item(v_uid, 'oil', -wp.cost_oil * p_qty, 'craft', v_ref); end if;
  if wp.cost_ore > 0 then perform private.change_item(v_uid, 'ore', -wp.cost_ore * p_qty, 'craft', v_ref); end if;
  if wp.cost_uranium > 0 then perform private.change_item(v_uid, 'uranium', -wp.cost_uranium * p_qty, 'craft', v_ref); end if;
  if wp.cost_money > 0 then perform private.change_item(v_uid, 'money', -wp.cost_money * p_qty, 'craft', v_ref); end if;
  perform private.change_item(v_uid, p_weapon, p_qty, 'craft', v_ref);
  return v_ref;
end;
$$;

-- Devlet yöneticisi komşu ile savaş açar. Bedel devlet bütçesinden altın.
create or replace function public.declare_war(p_region bigint)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_state bigint;
  g public.regions;
  v_cost numeric := private.cfg('war_declare_gold');
  v_id bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.resolve_wars();
  select id into v_state from public.states where leader_id = v_uid for update;
  if v_state is null then
    raise exception 'savaşı yalnız devlet yöneticisi ilan eder' using errcode = 'P0001';
  end if;
  select * into g from public.regions where id = p_region;
  if not found then
    raise exception 'bölge bulunamadı';
  end if;
  if g.state_id = v_state then
    raise exception 'bu il zaten senin devletinin' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.region_neighbors k
                 join public.regions n on n.id = case when k.a = g.id then k.b else k.a end
                 where (k.a = g.id or k.b = g.id) and n.state_id = v_state) then
    raise exception 'yalnız komşu ile savaşılır' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.wars where region_id = g.id and finished_at is null) then
    raise exception 'bu ilde zaten savaş var' using errcode = 'P0001';
  end if;
  update public.state_budget set amount = amount - v_cost
    where state_id = v_state and item = 'gold' and amount >= v_cost;
  if not found then
    raise exception 'devlet bütçesinde yeterli altın yok (% altın gerekli)', v_cost using errcode = 'P0001';
  end if;
  insert into public.wars (kind, region_id, attacker_state_id, defender_state_id, started_by, ends_at)
    values ('attack', g.id, v_state, g.state_id, v_uid, now() + make_interval(secs => private.cfg('war_duration_sec')))
    returning id into v_id;
  return v_id;
end;
$$;

-- Bulunduğun ilde devrim başlatır. Bedel oyuncunun altını.
create or replace function public.start_revolution()
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  g public.regions;
  v_id bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.resolve_wars();
  perform private.assert_not_traveling(v_uid);
  select * into p from public.players where id = v_uid for update;
  select * into g from public.regions where id = p.region_id;
  if g.state_id is null then
    raise exception 'bu il zaten bağımsız' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.states where leader_id = v_uid) then
    raise exception 'devlet yöneticisi devrim başlatamaz' using errcode = 'P0001';
  end if;
  if (select count(*) from public.regions where state_id = g.state_id) < 2 then
    raise exception 'tek illi devlette devrim olmaz' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.wars where region_id = g.id and finished_at is null) then
    raise exception 'bu ilde zaten savaş var' using errcode = 'P0001';
  end if;
  perform private.change_balance(v_uid, 'gold', -private.cfg('revolution_gold'), 'revolution', jsonb_build_object('region', g.id));
  insert into public.wars (kind, region_id, attacker_state_id, defender_state_id, started_by, ends_at)
    values ('revolution', g.id, null, g.state_id, v_uid, now() + make_interval(secs => private.cfg('war_duration_sec')))
    returning id into v_id;
  return v_id;
end;
$$;

-- Savaşta vurur. p_side: 'attacker' | 'defender'. p_weapon: boş ya da silah anahtarı.
create or replace function public.hit_war(p_war bigint, p_side text, p_energy integer, p_weapon text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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
  if not found or w.finished_at is not null then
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

  return jsonb_build_object('damage', v_damage, 'xp', v_xp, 'gold', v_gold, 'side', v_side);
end;
$$;

-- Savaş ekranının verisi: açık savaşlar, son bitenler, silah tarifleri ve depodaki silahlar.
create or replace function public.wars_overview()
returns jsonb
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
  perform private.resolve_wars();
  select * into p from public.players where id = v_uid;
  return jsonb_build_object(
    'my_state', (select jsonb_build_object('id', s.id, 'name', s.name) from public.states s where s.leader_id = v_uid),
    'damage_per_10', round(private.damage_per_10(p, null)),
    'weapons', coalesce((
      select jsonb_agg(jsonb_build_object('key', wp.key, 'name', r.name, 'damage', wp.damage,
        'cost_oil', wp.cost_oil, 'cost_ore', wp.cost_ore, 'cost_uranium', wp.cost_uranium, 'cost_money', wp.cost_money,
        'have', coalesce((select amount from public.player_resources pr where pr.player_id = v_uid and pr.resource = wp.key), 0))
        order by wp.sort)
      from public.weapons wp join public.resources r on r.key = wp.key), '[]'::jsonb),
    'active', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', w.id, 'kind', w.kind, 'region', g.name, 'region_id', g.id,
        'attacker', case when w.kind = 'revolution' then 'Devrimciler' else sa.name end,
        'defender', sd.name, 'ends_at', w.ends_at,
        'attacker_damage', w.attacker_damage, 'defender_damage', w.defender_damage,
        'my_attacker', coalesce((select damage from public.war_damage d where d.war_id = w.id and d.player_id = v_uid and d.side = 'attacker'), 0),
        'my_defender', coalesce((select damage from public.war_damage d where d.war_id = w.id and d.player_id = v_uid and d.side = 'defender'), 0))
        order by w.kind = 'training', w.ends_at)
      from public.wars w
      left join public.regions g on g.id = w.region_id
      left join public.states sa on sa.id = w.attacker_state_id
      left join public.states sd on sd.id = w.defender_state_id
      where w.finished_at is null), '[]'::jsonb),
    'recent', coalesce((
      select jsonb_agg(x order by (x->>'finished_at') desc)
      from (
        select jsonb_build_object(
          'id', w.id, 'kind', w.kind, 'region', g.name,
          'attacker', case when w.kind = 'revolution' then 'Devrimciler' else sa.name end,
          'defender', sd.name, 'winner', w.winner, 'finished_at', w.finished_at,
          'attacker_damage', w.attacker_damage, 'defender_damage', w.defender_damage) as x
        from public.wars w
        left join public.regions g on g.id = w.region_id
        left join public.states sa on sa.id = w.attacker_state_id
        left join public.states sd on sd.id = w.defender_state_id
        where w.finished_at is not null
        order by w.finished_at desc
        limit 5) t), '[]'::jsonb)
  );
end;
$$;

-- Bir savaşta en çok hasar verenler.
create or replace function public.war_top(p_war bigint)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'attacker', coalesce((select jsonb_agg(jsonb_build_object('nickname', pl.nickname, 'damage', d.damage) order by d.damage desc)
      from (select * from public.war_damage where war_id = p_war and side = 'attacker' order by damage desc limit 10) d
      join public.players pl on pl.id = d.player_id), '[]'::jsonb),
    'defender', coalesce((select jsonb_agg(jsonb_build_object('nickname', pl.nickname, 'damage', d.damage) order by d.damage desc)
      from (select * from public.war_damage where war_id = p_war and side = 'defender' order by damage desc limit 10) d
      join public.players pl on pl.id = d.player_id), '[]'::jsonb));
$$;

create or replace function public.place_offer(p_side text, p_item text, p_amount numeric, p_price numeric)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_amount numeric := round(p_amount, 2);
  v_price numeric := round(p_price, 2);
  v_escrow bigint := 0;
  v_id bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform 1 from public.players where id = v_uid for update;
  if not found then
    raise exception 'oyuncu bulunamadı';
  end if;
  if p_side not in ('sell', 'buy') or not exists (select 1 from public.resources where key = p_item) then
    raise exception 'geçersiz teklif' using errcode = 'P0001';
  end if;
  if v_amount is null or v_amount < 0.01 or v_amount > 1e12 then
    raise exception 'miktar geçersiz' using errcode = 'P0001';
  end if;
  if v_price is null or v_price < 0.01 or v_price > private.cfg('market_max_price') then
    raise exception 'fiyat geçersiz' using errcode = 'P0001';
  end if;
  if (select count(*) from public.market_offers where player_id = v_uid) >= private.cfg('market_max_offers') then
    raise exception 'açık teklif sınırına ulaştın' using errcode = 'P0001';
  end if;

  if p_side = 'sell' then
    perform private.change_item(v_uid, p_item, -v_amount, 'market_escrow', jsonb_build_object('side', 'sell', 'price', v_price));
  else
    v_escrow := ceil(v_amount * v_price);
    perform private.change_item(v_uid, 'money', -v_escrow, 'market_escrow', jsonb_build_object('side', 'buy', 'item', p_item, 'price', v_price));
  end if;

  insert into public.market_offers (player_id, side, item, amount, price, escrow_money)
    values (v_uid, p_side, p_item, v_amount, v_price, v_escrow)
    returning id into v_id;
  return v_id;
end;
$$;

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
  v_my_state bigint;
  v_war bigint;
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
  perform private.resolve_wars();
  select id into v_my_state from public.states where leader_id = v_uid;
  select id into v_war from public.wars where region_id = g.id and finished_at is null limit 1;
  return jsonb_build_object(
    'state_id', g.state_id,
    'dev_score', g.dev_score,
    'war_id', v_war,
    -- Saldırı: yönettiğin devletin komşusu olan, başka devletin ili
    'can_attack', v_my_state is not null and v_war is null and g.state_id is distinct from v_my_state
                  and exists (select 1 from public.region_neighbors k
                              join public.regions n on n.id = case when k.a = g.id then k.b else k.a end
                              where (k.a = g.id or k.b = g.id) and n.state_id = v_my_state),
    -- Devrim: bulunduğun il, birden çok ili olan bir devlete bağlı
    'can_revolt', v_war is null and p.region_id = g.id and g.state_id is not null and v_my_state is null
                  and (select count(*) from public.regions where state_id = g.state_id) > 1,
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

revoke all on function public.craft_weapon(text, integer), public.declare_war(bigint), public.start_revolution(),
  public.hit_war(bigint, text, integer, text), public.wars_overview(), public.war_top(bigint) from public, anon;
grant execute on function public.craft_weapon(text, integer), public.declare_war(bigint), public.start_revolution(),
  public.hit_war(bigint, text, integer, text), public.wars_overview(), public.war_top(bigint) to authenticated;

-- Veriler: silahlar, ayarlar, eğitim savaşı
insert into public.resources (key, name, unit_value, sort) values
  ('tanks', 'Tank', 11000, 11), ('aircraft', 'Uçak', 31000, 12), ('missiles', 'Füze', 42000, 13)
on conflict (key) do update set name = excluded.name, unit_value = excluded.unit_value, sort = excluded.sort;

insert into public.weapons (key, damage, cost_oil, cost_ore, cost_uranium, cost_money, sort) values
  ('tanks', 300, 20, 30, 0, 2000, 1),
  ('aircraft', 900, 80, 60, 0, 6000, 2),
  ('missiles', 1500, 50, 0, 10, 20000, 3)
on conflict (key) do update set damage = excluded.damage, cost_oil = excluded.cost_oil, cost_ore = excluded.cost_ore,
  cost_uranium = excluded.cost_uranium, cost_money = excluded.cost_money, sort = excluded.sort;

insert into public.game_config (key, value, note) values
  ('dmg_base', 100, '10 enerjilik vuruşun taban hasarı'),
  ('dmg_strength', 0.02, 'güç puanı başına hasar artışı'),
  ('dmg_level', 0.01, 'seviye başına hasar artışı'),
  ('war_xp_per_10', 20, 'savaşta 10 enerji başına XP'),
  ('training_gold_per_10', 0.05, 'eğitim savaşında 10 enerji başına altın'),
  ('war_duration_sec', 21600, 'saldırı ve devrim süresi (6 saat)'),
  ('war_declare_gold', 20, 'savaş ilanı bedeli (devlet bütçesinden altın)'),
  ('revolution_gold', 50, 'devrim başlatma bedeli (oyuncunun altını)')
on conflict (key) do update set value = excluded.value, note = excluded.note;

insert into public.wars (kind) select 'training'
where not exists (select 1 from public.wars where kind = 'training' and finished_at is null);
