-- Kalan Rival Regions sistemleri: depo sınırı, enerji içeceği, devlet pazarı ve yaptırımlar, açık artırmalar, özerklik.

insert into public.game_config (key, value, note) values
  ('storage_base_bulk', 2000, 'depo tabanı: petrol, cevher (× seviye × (1 + dayanıklılık/100), premium ×2)'),
  ('storage_base_rare', 200, 'depo tabanı: uranyum, elmas'),
  ('storage_base_weapon', 100, 'depo tabanı: silahlar'),
  ('energy_drink_gold', 0.05, 'bir enerji içeceğinin altın bedeli'),
  ('energy_drink_cooldown_sec', 600, 'enerji içeceği kullanma aralığı'),
  ('state_market_days', 7, 'devlet pazarında teklif süresi (gün)'),
  ('auction_min_level', 10, 'açık artırmaya katılmak için seviye'),
  ('auction_gold_lot', 10, 'altın ihalesinde satılan altın'),
  ('auction_gold_min_bid', 50000, 'altın ihalesi en düşük teklif (para)'),
  ('auction_gold_every_hours', 2, 'altın ihalesi kaç saatte bir açılır'),
  ('auction_premium_days', 7, 'premium ihalesinde verilen gün'),
  ('auction_premium_min_bid', 200000, 'premium ihalesi en düşük teklif (para)'),
  ('auction_factory_min_level', 5, 'ihaleye konabilecek en düşük fabrika seviyesi'),
  ('auction_factory_per_day', 5, 'günde en fazla fabrika ihalesi'),
  ('auction_hours', 24, 'ihale süresi (saat)'),
  ('autonomy_max_regions', 5, 'bir özerklikte en fazla il')
on conflict (key) do nothing;

alter table public.regions add column if not exists autonomy_id bigint references public.regions (id) on delete set null;
create index if not exists regions_autonomy_idx on public.regions (autonomy_id) where autonomy_id is not null;

-- ── Depo sınırı
create or replace function private.storage_limit(p_player uuid, p_item text)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select floor(
    private.cfg(case when p_item in ('oil', 'ore') then 'storage_base_bulk'
                     when p_item in ('uranium', 'diamonds') then 'storage_base_rare'
                     else 'storage_base_weapon' end)
    * greatest(p.level, 1) * (1 + p.endurance / 100.0)
    * case when private.is_premium(p) then 2 else 1 end)
  from public.players p where p.id = p_player;
$$;

-- Kaynak/silah değişimi: pazardan alım ve üretim depo sınırını aşamaz; fabrika çıktısı sınırda kesilir
create or replace function private.change_item(p_player uuid, p_item text, p_amount numeric, p_reason text, p_ref jsonb default null)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_after numeric;
  v_now numeric;
  v_limit numeric;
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
  if p_amount > 0 and p_reason in ('market_buy', 'craft', 'factory_output') then
    select amount into v_now from public.player_resources where player_id = p_player and resource = p_item for update;
    v_limit := private.storage_limit(p_player, p_item);
    if v_now + p_amount > v_limit then
      if p_reason = 'factory_output' then
        p_amount := greatest(0, v_limit - v_now);
        if p_amount <= 0 then
          return v_now;
        end if;
      else
        raise exception 'depo dolu: bu malzemeden en fazla % taşıyabilirsin', v_limit using errcode = 'P0001';
      end if;
    end if;
  end if;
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

create or replace function public.storage_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  return jsonb_build_object(
    'items', (select jsonb_agg(jsonb_build_object('item', r.key, 'name', r.name,
                'amount', coalesce((select amount from public.player_resources where player_id = v_uid and resource = r.key), 0),
                'limit', private.storage_limit(v_uid, r.key)) order by r.sort)
              from public.resources r where r.key <> 'gold'),
    'energy_drinks', (select energy_drinks from public.players where id = v_uid),
    'drink_ready_at', (select drink_used_at + make_interval(secs => private.cfg('energy_drink_cooldown_sec')) from public.players where id = v_uid),
    'drink_gold', private.cfg('energy_drink_gold')
  );
end;
$$;

-- ── Enerji içeceği: altınla üretilir, 10 dakikada bir kullanılır; her içecek 1 enerji. Pazarda satılmaz.
alter table public.players
  add column if not exists energy_drinks integer not null default 0 check (energy_drinks >= 0),
  add column if not exists drink_used_at timestamptz;

create or replace function public.craft_energy_drinks(p_qty integer)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_cost numeric;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if p_qty is null or p_qty < 1 or p_qty > 10000 then
    raise exception 'adet 1-10000 arası olmalı' using errcode = 'P0001';
  end if;
  v_cost := round(p_qty * private.cfg('energy_drink_gold'), 2);
  perform 1 from public.players where id = v_uid for update;
  perform private.change_balance(v_uid, 'gold', -v_cost, 'energy_drink', jsonb_build_object('qty', p_qty));
  update public.players set energy_drinks = energy_drinks + p_qty where id = v_uid;
  return p_qty;
end;
$$;

create or replace function public.use_energy_drinks()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  v_max integer;
  v_use integer;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  p := private.refresh_energy(v_uid);
  if p.drink_used_at is not null and p.drink_used_at > now() - make_interval(secs => private.cfg('energy_drink_cooldown_sec')) then
    raise exception 'enerji içeceği 10 dakikada bir kullanılır' using errcode = 'P0001';
  end if;
  if p.energy_drinks <= 0 then
    raise exception 'enerji içeceğin yok' using errcode = 'P0001';
  end if;
  v_max := case when private.is_premium(p) then private.cfg('energy_max_premium') else private.cfg('energy_max') end;
  v_use := least(p.energy_drinks, v_max - p.energy);
  if v_use <= 0 then
    raise exception 'enerji zaten dolu' using errcode = 'P0001';
  end if;
  update public.players
    set energy = energy + v_use, energy_updated_at = now(), energy_drinks = energy_drinks - v_use, drink_used_at = now()
    where id = v_uid;
  return jsonb_build_object('energy', v_use, 'left', p.energy_drinks - v_use);
end;
$$;

-- ── Devlet pazarı: lider ya da ekonomi bakanı bütçedeki kaynağı satışa koyar.
-- Diğer devletlerin liderleri ve ekonomi bakanları devlet bütçesiyle, valiler il bütçesiyle alır. 7 günde satılmayan geri döner.
create table if not exists public.state_market_offers (
  id bigint generated always as identity primary key,
  state_id bigint not null references public.states (id) on delete cascade,
  item text not null check (item in ('oil', 'ore', 'uranium', 'diamonds')),
  amount numeric(20, 2) not null check (amount > 0),
  price numeric(14, 2) not null check (price > 0),
  created_by uuid references public.players (id) on delete set null,
  created_at timestamptz not null default now(),
  expires_at timestamptz not null
);
create index if not exists state_market_offers_item_idx on public.state_market_offers (item, price);
alter table public.state_market_offers enable row level security;
revoke all on public.state_market_offers from anon, authenticated;

-- Yaptırım: devlet, hedef devletin vatandaşlarına ve yöneticilerine satışı yasaklar
create table if not exists public.state_sanctions (
  state_id bigint not null references public.states (id) on delete cascade,
  target_state_id bigint not null references public.states (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (state_id, target_state_id),
  check (state_id <> target_state_id)
);
alter table public.state_sanctions enable row level security;
revoke all on public.state_sanctions from anon, authenticated;

-- Oyuncunun devlet ekonomisindeki yetkisi: 'state' (lider/ekonomi bakanı, devlet bütçesi) ya da 'region' (vali, il bütçesi)
create or replace function private.economy_actor(p_player uuid, out kind text, out state_id bigint, out region_id bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_state bigint := private.citizen_state(p_player);
begin
  if v_state is null then
    return;
  end if;
  if exists (select 1 from public.states st where st.id = v_state and st.leader_id = p_player)
     or exists (select 1 from public.state_offices so where so.state_id = v_state and so.player_id = p_player and so.office = 'economy') then
    kind := 'state';
    state_id := v_state;
    return;
  end if;
  select 'region', g.state_id, coalesce(g.autonomy_id, g.id) into kind, state_id, region_id
    from public.regions g where g.governor_id = p_player and g.state_id = v_state;
end;
$$;

create or replace function public.state_market_sell(p_item text, p_amount numeric, p_price numeric)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  a record;
  v_amount numeric := round(p_amount, 2);
  v_id bigint;
begin
  select * into a from private.economy_actor(v_uid);
  if a.kind is distinct from 'state' then
    raise exception 'devlet pazarında yalnız lider ve ekonomi bakanı satış yapar' using errcode = 'P0001';
  end if;
  if p_item not in ('oil', 'ore', 'uranium', 'diamonds') then
    raise exception 'kaynak seç' using errcode = 'P0001';
  end if;
  if v_amount is null or v_amount <= 0 or p_price is null or p_price <= 0 then
    raise exception 'miktar ve fiyat yaz' using errcode = 'P0001';
  end if;
  update public.state_budget set amount = amount - v_amount
    where state_id = a.state_id and item = p_item and amount >= v_amount;
  if not found then
    raise exception 'bütçede yeterli kaynak yok' using errcode = 'P0001';
  end if;
  insert into public.state_market_offers (state_id, item, amount, price, created_by, expires_at)
    values (a.state_id, p_item, v_amount, round(p_price, 2), v_uid, now() + make_interval(days => private.cfg('state_market_days')::integer))
    returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.state_market_cancel(p_offer bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  a record;
  o public.state_market_offers;
begin
  select * into a from private.economy_actor(v_uid);
  select * into o from public.state_market_offers where id = p_offer for update;
  if not found or a.kind is distinct from 'state' or o.state_id <> a.state_id then
    raise exception 'teklif bulunamadı' using errcode = 'P0001';
  end if;
  perform private.state_add(o.state_id, o.item, o.amount);
  delete from public.state_market_offers where id = o.id;
end;
$$;

create or replace function public.state_market_buy(p_offer bigint, p_amount numeric)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  a record;
  o public.state_market_offers;
  v_amount numeric;
  v_total bigint;
begin
  select * into a from private.economy_actor(v_uid);
  if a.kind is null then
    raise exception 'devlet pazarından lider, ekonomi bakanı ve valiler alır' using errcode = 'P0001';
  end if;
  select * into o from public.state_market_offers where id = p_offer for update;
  if not found or o.expires_at <= now() then
    raise exception 'teklif artık yok' using errcode = 'P0001';
  end if;
  if o.state_id = a.state_id then
    raise exception 'kendi devletinin teklifini alamazsın' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.state_sanctions where state_id = o.state_id and target_state_id = a.state_id) then
    raise exception 'bu devlet bize yaptırım uyguluyor' using errcode = 'P0001';
  end if;
  v_amount := least(round(p_amount, 2), o.amount);
  if v_amount is null or v_amount <= 0 then
    raise exception 'miktar geçersiz' using errcode = 'P0001';
  end if;
  v_total := ceil(v_amount * o.price);
  if a.kind = 'state' then
    update public.state_budget set amount = amount - v_total where state_id = a.state_id and item = 'money' and amount >= v_total;
    if not found then
      raise exception 'devlet bütçesinde yeterli para yok' using errcode = 'P0001';
    end if;
    perform private.state_add(a.state_id, o.item, v_amount);
  else
    update public.region_budget set amount = amount - v_total where region_id = a.region_id and item = 'money' and amount >= v_total;
    if not found then
      raise exception 'il bütçesinde yeterli para yok' using errcode = 'P0001';
    end if;
    insert into public.region_budget (region_id, item, amount) values (a.region_id, o.item, v_amount)
      on conflict (region_id, item) do update set amount = public.region_budget.amount + excluded.amount;
  end if;
  perform private.state_add(o.state_id, 'money', v_total);
  if v_amount = o.amount then
    delete from public.state_market_offers where id = o.id;
  else
    update public.state_market_offers set amount = amount - v_amount where id = o.id;
  end if;
  return jsonb_build_object('item', o.item, 'amount', v_amount, 'total', v_total);
end;
$$;

create or replace function public.set_sanction(p_state bigint, p_on boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  a record;
begin
  select * into a from private.economy_actor(v_uid);
  if a.kind is distinct from 'state' then
    raise exception 'yaptırımı lider ve ekonomi bakanı uygular' using errcode = 'P0001';
  end if;
  if p_state = a.state_id or not exists (select 1 from public.states where id = p_state) then
    raise exception 'devlet seç' using errcode = 'P0001';
  end if;
  if p_on then
    insert into public.state_sanctions (state_id, target_state_id) values (a.state_id, p_state) on conflict do nothing;
  else
    delete from public.state_sanctions where state_id = a.state_id and target_state_id = p_state;
  end if;
end;
$$;

-- Süresi dolan devlet pazarı teklifleri bütçeye döner
create or replace function private.expire_state_market()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  o record;
  n integer := 0;
begin
  for o in delete from public.state_market_offers where expires_at <= now() returning * loop
    perform private.state_add(o.state_id, o.item, o.amount);
    n := n + 1;
  end loop;
  return n;
end;
$$;

-- Yaptırım oyuncu pazarında da geçerli: yaptırım uygulayan devletin vatandaşı, hedef devletin vatandaşına satamaz
create or replace function private.trg_market_sanction()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from public.state_sanctions
             where state_id = private.citizen_state(new.seller_id) and target_state_id = private.citizen_state(new.buyer_id)) then
    raise exception 'yaptırım: satıcının devleti alıcının devletine satışı yasakladı' using errcode = 'P0001';
  end if;
  return new;
end;
$$;
drop trigger if exists trg_market_sanction on public.market_trades;
create trigger trg_market_sanction before insert on public.market_trades
  for each row execute function private.trg_market_sanction();

create or replace function public.state_market_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  a record;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into a from private.economy_actor(v_uid);
  return jsonb_build_object(
    'role', a.kind,
    'state_id', a.state_id,
    'offers', coalesce((select jsonb_agg(jsonb_build_object(
                'id', o.id, 'state', s.name, 'state_id', s.id, 'color', s.color, 'item', o.item, 'amount', o.amount,
                'price', o.price, 'expires_at', o.expires_at, 'mine', o.state_id = a.state_id,
                'sanctioned', exists (select 1 from public.state_sanctions x where x.state_id = o.state_id and x.target_state_id = a.state_id))
                order by o.item, o.price)
              from public.state_market_offers o join public.states s on s.id = o.state_id where o.expires_at > now()), '[]'::jsonb),
    'budget', case when a.kind = 'state' then (select jsonb_object_agg(item, amount) from public.state_budget where state_id = a.state_id)
                   when a.kind = 'region' then (select jsonb_object_agg(item, amount) from public.region_budget where region_id = a.region_id) end,
    'region', (select name from public.regions where id = a.region_id),
    'sanctions', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) order by s.name)
                 from public.state_sanctions x join public.states s on s.id = x.target_state_id where x.state_id = a.state_id), '[]'::jsonb),
    'sanctioned_by', coalesce((select jsonb_agg(s.name order by s.name)
                     from public.state_sanctions x join public.states s on s.id = x.state_id
                     where x.target_state_id = private.citizen_state(v_uid)), '[]'::jsonb),
    'states', (select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) order by s.name)
               from public.states s where s.id is distinct from a.state_id)
  );
end;
$$;


-- ── Açık artırmalar
-- Altın ihalesi (2 saatte bir) ve premium ihalesi (günde iki kez) sistem tarafından açılır; fabrika ihalesini sahibi açar.
-- Teklifler parayla verilir ve emanette tutulur; geçilen teklif sahibine iade edilir. Son 5 dakikada gelen teklif süreyi 5 dakika uzatır.
-- Bir oyuncu aynı anda yalnız bir ihalede önde olabilir.
create table if not exists public.auctions (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('gold', 'premium', 'factory')),
  lot numeric not null default 0,
  factory_id bigint references public.factories (id) on delete set null,
  seller_id uuid references public.players (id) on delete set null,
  min_bid bigint not null check (min_bid > 0),
  top_bid bigint,
  top_bidder uuid references public.players (id) on delete set null,
  bids integer not null default 0,
  starts_at timestamptz not null default now(),
  ends_at timestamptz not null,
  settled_at timestamptz
);
create index if not exists auctions_open_idx on public.auctions (ends_at) where settled_at is null;
create index if not exists auctions_bidder_idx on public.auctions (top_bidder) where settled_at is null;
create unique index if not exists auctions_factory_open_uidx on public.auctions (factory_id) where settled_at is null and factory_id is not null;
alter table public.auctions enable row level security;
revoke all on public.auctions from anon, authenticated;

create or replace function public.place_bid(p_auction bigint, p_amount bigint)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  a public.auctions;
  v_min bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if (select level from public.players where id = v_uid) < private.cfg('auction_min_level') then
    raise exception 'açık artırmalara % . seviyeden sonra katılabilirsin', private.cfg('auction_min_level')::integer using errcode = 'P0001';
  end if;
  select * into a from public.auctions where id = p_auction for update;
  if not found or a.settled_at is not null or a.ends_at <= now() then
    raise exception 'ihale bitti' using errcode = 'P0001';
  end if;
  if a.seller_id = v_uid then
    raise exception 'kendi ihalene teklif veremezsin' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.auctions where top_bidder = v_uid and settled_at is null and id <> a.id) then
    raise exception 'aynı anda yalnız bir ihalede önde olabilirsin' using errcode = 'P0001';
  end if;
  v_min := case when a.top_bid is null then a.min_bid else greatest(a.top_bid + 1, ceil(a.top_bid * 1.05)::bigint) end;
  if p_amount is null or p_amount < v_min then
    raise exception 'en az % para teklif etmelisin', v_min using errcode = 'P0001';
  end if;
  -- Önceki önde olanın parası iade edilir (kendisi ise önce iade, sonra yeni teklif)
  if a.top_bidder is not null then
    perform 1 from public.players where id in (v_uid, a.top_bidder) order by id for update;
    perform private.change_balance(a.top_bidder, 'money', a.top_bid, 'auction_refund', jsonb_build_object('auction', a.id));
    if a.top_bidder <> v_uid then
      perform private.notify(a.top_bidder, 'auction_outbid', jsonb_build_object('auction', a.id, 'kind', a.kind, 'bid', p_amount), '/pazar?tab=ihale');
    end if;
  end if;
  perform private.change_balance(v_uid, 'money', -p_amount, 'auction_bid', jsonb_build_object('auction', a.id));
  update public.auctions
    set top_bid = p_amount, top_bidder = v_uid, bids = bids + 1,
        ends_at = greatest(ends_at, now() + interval '5 minutes')
    where id = a.id;
  return jsonb_build_object('auction', a.id, 'bid', p_amount);
end;
$$;

create or replace function public.create_factory_auction(p_factory bigint, p_min_bid bigint)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  f public.factories;
  v_id bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into f from public.factories where id = p_factory for update;
  if not found or f.owner_id is distinct from v_uid then
    raise exception 'yalnız kendi fabrikanı ihaleye koyabilirsin' using errcode = 'P0001';
  end if;
  if f.level < private.cfg('auction_factory_min_level') then
    raise exception 'ihaleye en az % . seviye fabrika konabilir', private.cfg('auction_factory_min_level')::integer using errcode = 'P0001';
  end if;
  if p_min_bid is null or p_min_bid < 1000 then
    raise exception 'en düşük teklif en az 1.000 para olmalı' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.auctions where factory_id = f.id and settled_at is null) then
    raise exception 'bu fabrika zaten ihalede' using errcode = 'P0001';
  end if;
  if (select count(*) from public.auctions where kind = 'factory' and starts_at > now() - interval '1 day') >= private.cfg('auction_factory_per_day') then
    raise exception 'bugünkü fabrika ihalesi kontenjanı doldu' using errcode = 'P0001';
  end if;
  insert into public.auctions (kind, factory_id, seller_id, min_bid, ends_at)
    values ('factory', f.id, v_uid, p_min_bid, now() + make_interval(hours => private.cfg('auction_hours')::integer))
    returning id into v_id;
  return v_id;
end;
$$;

-- Süresi dolan ihaleleri sonuçlandırır, gerekirse yenilerini açar (dakikada bir)
create or replace function private.run_auctions()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.auctions;
  f public.factories;
  n integer := 0;
  v_hour integer := extract(hour from now() at time zone 'UTC')::integer;
begin
  for a in select * from public.auctions where settled_at is null and ends_at <= now() order by id for update skip locked loop
    if a.top_bidder is not null then
      if a.kind = 'gold' then
        perform private.change_balance(a.top_bidder, 'gold', a.lot, 'auction_win', jsonb_build_object('auction', a.id));
      elsif a.kind = 'premium' then
        update public.players set premium_until = greatest(coalesce(premium_until, now()), now()) + make_interval(days => a.lot::integer)
          where id = a.top_bidder;
      else
        select * into f from public.factories where id = a.factory_id for update;
        if not found or f.owner_id is distinct from a.seller_id then
          -- Fabrika artık satıcının değil: teklif iade edilir
          perform private.change_balance(a.top_bidder, 'money', a.top_bid, 'auction_refund', jsonb_build_object('auction', a.id));
          update public.auctions set settled_at = now(), top_bidder = null where id = a.id;
          continue;
        end if;
        update public.factories set owner_id = a.top_bidder where id = f.id;
        perform private.change_balance(a.seller_id, 'money', a.top_bid, 'auction_sale', jsonb_build_object('auction', a.id, 'factory', f.id));
        perform private.notify(a.seller_id, 'auction_sold', jsonb_build_object('auction', a.id, 'factory', f.name, 'bid', a.top_bid), '/pazar');
      end if;
      perform private.notify(a.top_bidder, 'auction_won',
        jsonb_build_object('auction', a.id, 'kind', a.kind, 'lot', a.lot, 'bid', a.top_bid,
                           'factory', (select name from public.factories where id = a.factory_id)), '/pazar?tab=ihale');
    end if;
    update public.auctions set settled_at = now() where id = a.id;
    n := n + 1;
  end loop;

  -- Altın ihalesi: açık yoksa ve son açılandan bu yana süre dolduysa
  if not exists (select 1 from public.auctions where kind = 'gold' and settled_at is null)
     and not exists (select 1 from public.auctions where kind = 'gold'
                     and starts_at > now() - make_interval(hours => private.cfg('auction_gold_every_hours')::integer) + interval '1 minute') then
    insert into public.auctions (kind, lot, min_bid, ends_at)
      values ('gold', private.cfg('auction_gold_lot'), private.cfg('auction_gold_min_bid')::bigint,
              now() + make_interval(hours => private.cfg('auction_gold_every_hours')::integer));
  end if;
  -- Premium ihalesi: 05:00 ve 17:00 (UTC) civarında, 30 dakikalık
  if v_hour in (5, 17)
     and not exists (select 1 from public.auctions where kind = 'premium' and starts_at > now() - interval '2 hours') then
    insert into public.auctions (kind, lot, min_bid, ends_at)
      values ('premium', private.cfg('auction_premium_days'), private.cfg('auction_premium_min_bid')::bigint, now() + interval '30 minutes');
  end if;
  return n;
end;
$$;

create or replace function public.auctions_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  return jsonb_build_object(
    'min_level', private.cfg('auction_min_level'),
    'factory_min_level', private.cfg('auction_factory_min_level'),
    'open', coalesce((select jsonb_agg(jsonb_build_object(
               'id', a.id, 'kind', a.kind, 'lot', a.lot, 'min_bid', a.min_bid, 'top_bid', a.top_bid,
               'top_bidder', (select nickname from public.players where id = a.top_bidder),
               'mine_top', a.top_bidder = v_uid, 'mine_seller', a.seller_id = v_uid, 'bids', a.bids, 'ends_at', a.ends_at,
               'next_min', case when a.top_bid is null then a.min_bid else greatest(a.top_bid + 1, ceil(a.top_bid * 1.05)::bigint) end,
               'factory', case when a.factory_id is null then null else (
                 select jsonb_build_object('name', f.name, 'level', f.level, 'resource', f.resource, 'region', g.name)
                 from public.factories f join public.regions g on g.id = f.region_id where f.id = a.factory_id) end)
               order by a.ends_at)
             from public.auctions a where a.settled_at is null and a.ends_at > now()), '[]'::jsonb),
    'recent', coalesce((select jsonb_agg(y.j order by y.settled_at desc) from (
               select jsonb_build_object('kind', a.kind, 'lot', a.lot, 'bid', a.top_bid,
                        'winner', (select nickname from public.players where id = a.top_bidder),
                        'factory', (select name from public.factories where id = a.factory_id), 'at', a.settled_at) as j, a.settled_at
               from public.auctions a where a.settled_at is not null order by a.settled_at desc limit 10) y), '[]'::jsonb),
    'my_factories', coalesce((select jsonb_agg(jsonb_build_object('id', f.id, 'name', f.name, 'level', f.level) order by f.level desc)
                    from public.factories f where f.owner_id = v_uid), '[]'::jsonb)
  );
end;
$$;

-- ── Özerklik: kanunla bir ile (başkent dışında) özerklik verilir; özerklik 5 ile kadar büyütülebilir.
-- Özerkliğin merkezi ilin bütçesi özerklik bütçesidir; valisi tüm özerklik illerinde bina ve araştırma kanunlarını
-- oylamasız geçirir, maaşını özerkliğin her ili için alır ve devlet pazarından il bütçesiyle alım yapar.
create or replace function private.autonomy_regions(p_center bigint)
returns bigint[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(array_agg(id order by id), array[p_center]) from public.regions where autonomy_id = p_center;
$$;

-- ── Güncellenen fonksiyonlar (özerklik)
alter table public.laws drop constraint if exists laws_kind_check;
alter table public.laws add constraint laws_kind_check check (kind in (
  'war', 'tax', 'build', 'develop', 'transfer', 'treaty', 'treaty_accept', 'treaty_end', 'impeach', 'gov_form',
  'rename', 'capital', 'early_election', 'parliament_size', 'market_tax', 'borders', 'travel_fee', 'independence',
  'autonomy', 'autonomy_add'));
create or replace function private.check_state_law(p_state bigint, p_kind text, p_params jsonb, out params jsonb, out title text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.states;
  g public.regions;
  v_name text;
  v_n integer;
begin
  select * into s from public.states where id = p_state;
  if p_kind = 'rename' then
    v_name := regexp_replace(trim(coalesce(p_params ->> 'name', '')), '\s+', ' ', 'g');
    if char_length(v_name) not between 3 and 22 then
      raise exception 'devlet adı 3-22 karakter olmalı' using errcode = 'P0001';
    end if;
    if private.has_banned(v_name) then
      raise exception 'bu ad uygun değil' using errcode = 'P0001';
    end if;
    if exists (select 1 from public.states where lower(name) = lower(v_name) and id <> p_state) then
      raise exception 'bu adda bir devlet var' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('name', v_name);
    title := 'Devletin yeni adı: ' || v_name;
  elsif p_kind in ('capital', 'independence') then
    select * into g from public.regions where id = (p_params ->> 'region_id')::bigint;
    if not found or g.state_id is distinct from p_state then
      raise exception 'yalnız kendi illerimizden seçilir' using errcode = 'P0001';
    end if;
    if g.id = s.capital_region_id then
      if p_kind = 'capital' then
        raise exception 'bu il zaten başkent' using errcode = 'P0001';
      end if;
      raise exception 'başkente bağımsızlık verilemez' using errcode = 'P0001';
    end if;
    if p_kind = 'capital' and s.capital_moved_at > now() - interval '5 days' then
      raise exception 'başkent 5 günde bir taşınabilir' using errcode = 'P0001';
    end if;
    if p_kind = 'independence' and exists (select 1 from public.wars where region_id = g.id and finished_at is null) then
      raise exception 'bu ilde savaş sürüyor' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('region_id', g.id);
    title := case when p_kind = 'capital' then 'Başkent ' || g.name || ' iline taşınsın' else g.name || ' iline bağımsızlık' end;
  elsif p_kind = 'autonomy' then
    select * into g from public.regions where id = (p_params ->> 'region_id')::bigint;
    if not found or g.state_id is distinct from p_state then
      raise exception 'yalnız kendi illerimizden seçilir' using errcode = 'P0001';
    end if;
    if (p_params ->> 'on')::boolean is not false then
      if g.id = s.capital_region_id then
        raise exception 'başkente özerklik verilemez' using errcode = 'P0001';
      end if;
      if g.autonomy_id is not null then
        raise exception 'bu il zaten bir özerkliğin parçası' using errcode = 'P0001';
      end if;
      params := jsonb_build_object('region_id', g.id, 'on', true);
      title := g.name || ' iline özerklik';
    else
      if g.autonomy_id is null then
        raise exception 'bu il özerk değil' using errcode = 'P0001';
      end if;
      params := jsonb_build_object('region_id', g.id, 'on', false);
      title := case when g.autonomy_id = g.id then g.name || ' özerkliği kaldırılsın' else g.name || ' özerklikten çıkarılsın' end;
    end if;
  elsif p_kind = 'autonomy_add' then
    select * into g from public.regions where id = (p_params ->> 'region_id')::bigint;
    if not found or g.state_id is distinct from p_state then
      raise exception 'yalnız kendi illerimizden seçilir' using errcode = 'P0001';
    end if;
    if g.id = s.capital_region_id then
      raise exception 'başkent özerkliğe katılamaz' using errcode = 'P0001';
    end if;
    if g.autonomy_id is not null then
      raise exception 'bu il zaten bir özerkliğin parçası' using errcode = 'P0001';
    end if;
    v_n := (p_params ->> 'center_id')::bigint;
    if not exists (select 1 from public.regions where id = v_n and autonomy_id = v_n and state_id = p_state) then
      raise exception 'özerklik seç' using errcode = 'P0001';
    end if;
    if cardinality(private.autonomy_regions(v_n)) >= private.cfg('autonomy_max_regions') then
      raise exception 'bir özerklik en fazla % ilden oluşur', private.cfg('autonomy_max_regions')::integer using errcode = 'P0001';
    end if;
    if not exists (select 1 from public.region_neighbors k join public.regions n on n.id = case when k.a = g.id then k.b else k.a end
                   where (k.a = g.id or k.b = g.id) and n.autonomy_id = v_n)
       and coalesce(private.distance_km(g.id, v_n), 9999) > 500 then
      raise exception 'il özerkliğe komşu ya da merkezine 500 km''den yakın olmalı' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('region_id', g.id, 'center_id', v_n);
    title := g.name || ' ' || (select name from public.regions where id = v_n) || ' özerkliğine katılsın';
  elsif p_kind = 'early_election' then
    if s.gov_form = 'dictatorship' then
      raise exception 'diktatörlükte seçim yapılmaz' using errcode = 'P0001';
    end if;
    if exists (select 1 from public.elections where state_id = p_state and kind = 'parliament' and finished_at is null) then
      raise exception 'meclis seçimi zaten sürüyor' using errcode = 'P0001';
    end if;
    params := '{}'::jsonb;
    title := 'Erken meclis seçimi';
  elsif p_kind = 'parliament_size' then
    v_n := (p_params ->> 'seats')::integer;
    if v_n is null or v_n not in (15, 30, 60, 80, 100, 150) then
      raise exception 'sandalye sayısı 15, 30, 60, 80, 100 ya da 150 olmalı' using errcode = 'P0001';
    end if;
    if v_n = private.state_seats(p_state) then
      raise exception 'meclis zaten bu büyüklükte' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('seats', v_n);
    title := 'Meclis büyüklüğü ' || v_n || ' sandalye';
  elsif p_kind = 'market_tax' then
    v_n := (p_params ->> 'pct')::integer;
    if v_n is null or v_n not between 0 and 50 then
      raise exception 'pazar vergisi 0-50 arası olmalı' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('pct', v_n);
    title := 'Pazar satış vergisi %' || v_n;
  elsif p_kind = 'borders' then
    if p_params ->> 'open' not in ('true', 'false') then
      raise exception 'sınırlar açık mı kapalı mı seç' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('open', (p_params ->> 'open')::boolean);
    title := case when (p_params ->> 'open')::boolean then 'Sınırlar açılsın' else 'Sınırlar kapatılsın' end;
  elsif p_kind = 'travel_fee' then
    v_n := (p_params ->> 'fee')::integer;
    if v_n is null or v_n not between 0 and 1000000 then
      raise exception 'seyahat ücreti 0 ile 1.000.000 arası olmalı' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('fee', v_n);
    title := 'Seyahat ücreti ' || v_n || ' para';
  end if;
end;
$$;

create or replace function private.apply_state_law(l public.laws)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  g public.regions;
  v_n integer;
begin
  if l.kind = 'rename' then
    if exists (select 1 from public.states where lower(name) = lower(l.params ->> 'name') and id <> l.state_id) then
      raise exception 'bu adda bir devlet var';
    end if;
    update public.states set name = l.params ->> 'name' where id = l.state_id;
  elsif l.kind = 'capital' then
    select * into g from public.regions where id = (l.params ->> 'region_id')::bigint;
    if g.state_id is distinct from l.state_id then
      raise exception 'il artık bizim değil';
    end if;
    update public.states set capital_region_id = g.id, capital_moved_at = now() where id = l.state_id;
  elsif l.kind = 'early_election' then
    if exists (select 1 from public.elections where state_id = l.state_id and kind = 'parliament' and finished_at is null) then
      raise exception 'meclis seçimi zaten sürüyor';
    end if;
    insert into public.elections (state_id, kind, ends_at)
      values (l.state_id, 'parliament', now() + make_interval(secs => private.cfg('election_vote_sec')));
  elsif l.kind = 'parliament_size' then
    v_n := (l.params ->> 'seats')::integer;
    update public.states set parliament_seats = v_n where id = l.state_id;
  elsif l.kind = 'market_tax' then
    update public.states set market_tax_pct = (l.params ->> 'pct')::smallint where id = l.state_id;
  elsif l.kind = 'borders' then
    update public.states set borders_open = (l.params ->> 'open')::boolean where id = l.state_id;
  elsif l.kind = 'travel_fee' then
    update public.states set travel_fee = (l.params ->> 'fee')::bigint where id = l.state_id;
  elsif l.kind = 'autonomy' then
    select * into g from public.regions where id = (l.params ->> 'region_id')::bigint for update;
    if g.state_id is distinct from l.state_id then
      raise exception 'il artık bizim değil';
    end if;
    if (l.params ->> 'on')::boolean then
      if g.autonomy_id is not null then
        raise exception 'bu il zaten bir özerkliğin parçası';
      end if;
      update public.regions set autonomy_id = g.id where id = g.id;
    elsif g.autonomy_id = g.id then
      -- Merkez kaldırılırsa özerklik dağılır; valinin yetkisi yalnız kendi iline iner
      update public.regions set autonomy_id = null where autonomy_id = g.id;
    else
      update public.regions set autonomy_id = null where id = g.id;
    end if;
  elsif l.kind = 'autonomy_add' then
    select * into g from public.regions where id = (l.params ->> 'region_id')::bigint for update;
    if g.state_id is distinct from l.state_id or g.autonomy_id is not null then
      raise exception 'il artık uygun değil';
    end if;
    if not exists (select 1 from public.regions where id = (l.params ->> 'center_id')::bigint and autonomy_id = id and state_id = l.state_id) then
      raise exception 'özerklik artık yok';
    end if;
    if cardinality(private.autonomy_regions((l.params ->> 'center_id')::bigint)) >= private.cfg('autonomy_max_regions') then
      raise exception 'özerklik dolu';
    end if;
    -- Katılan ilin ayrı valisi varsa görevi biter (özerkliği merkezin valisi yönetir)
    if g.governor_id is not null then
      perform private.notify(g.governor_id, 'office_removed', jsonb_build_object('office', 'governor', 'region', g.name, 'reason', 'dismissed'), '/siyaset');
    end if;
    update public.regions set autonomy_id = (l.params ->> 'center_id')::bigint, governor_id = null where id = g.id;
  elsif l.kind = 'independence' then
    select * into g from public.regions where id = (l.params ->> 'region_id')::bigint for update;
    if g.state_id is distinct from l.state_id then
      raise exception 'il artık bizim değil';
    end if;
    if exists (select 1 from public.states where id = l.state_id and capital_region_id = g.id) then
      raise exception 'başkente bağımsızlık verilemez';
    end if;
    if exists (select 1 from public.wars where region_id = g.id and finished_at is null) then
      raise exception 'bu ilde savaş sürüyor';
    end if;
    update public.regions set state_id = null where id = g.id;
    -- O ilde ikamet edenler artık bu devletin vatandaşı değil: parti, sandalye, görev düşer
    perform private.clean_citizenship(pl.id) from public.players pl where pl.home_region_id = g.id;
  end if;
end;
$$;

create or replace function private.spend_for_region(p_state bigint, p_region bigint, p_item text, p_amount numeric, p_label text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_local numeric;
  v_take numeric;
begin
  -- Özerklikte bütçe, özerklik merkezinin bütçesidir
  select coalesce(autonomy_id, id) into p_region from public.regions where id = p_region;
  select amount into v_local from public.region_budget where region_id = p_region and item = p_item for update;
  v_take := least(coalesce(v_local, 0), p_amount);
  if p_amount - v_take > 0 then
    update public.state_budget set amount = amount - (p_amount - v_take)
      where state_id = p_state and item = p_item and amount >= p_amount - v_take;
    if not found then
      raise exception 'bütçede yeterli % yok (% gerekli)', p_label, p_amount;
    end if;
  end if;
  if v_take > 0 then
    update public.region_budget set amount = amount - v_take where region_id = p_region and item = p_item;
  end if;
end;
$$;

create or replace function private.office_instant(p_player uuid, p_state bigint, p_kind text, p_params jsonb)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_player is not null and coalesce((
    select p_kind = any (private.office_kinds(p_player, p_state))
       and (x.office <> 'governor' or (p_params ->> 'region_id')::bigint = x.region_id
            or exists (select 1 from public.regions r where r.id = (p_params ->> 'region_id')::bigint and r.autonomy_id = x.region_id))
    from private.player_office(p_player) x), false);
$$;

create or replace function private.office_salary_preview(p_state bigint, p_role text, p_region bigint default null)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select round(case
    when p_role = 'governor' then
      (select coalesce(sum(private.salary_rate('governor', s.gov_form, g.development_index)), 0)
       from public.regions g where g.id = p_region or g.autonomy_id = p_region)
      * private.cfg('salary_scale_governor')
    else
      (select coalesce(sum(private.salary_rate(p_role, s.gov_form, g.development_index)), 0) from public.regions g where g.state_id = p_state)
      * private.cfg(case when p_role = 'leader' then 'salary_scale_leader' else 'salary_scale_minister' end)
  end, 2)
  from public.states s where s.id = p_state;
$$;

create or replace function private.pay_office_salaries()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_day date := (now() at time zone 'Europe/Istanbul')::date;
  s record;
  r record;
  v_gold numeric;
  v_paid integer := 0;
begin
  for s in select st.id, st.name, st.gov_form, st.leader_id from public.states st loop
    -- Lider ve bakanlar: devletin tüm illeri için
    for r in
      select x.player_id, x.role from (
        select s.leader_id as player_id, 'leader' as role where s.leader_id is not null
        union all
        select o.player_id, o.office from public.state_offices o where o.state_id = s.id
      ) x
      where private.citizen_state(x.player_id) = s.id
    loop
      v_gold := round((select coalesce(sum(private.salary_rate(r.role, s.gov_form, g.development_index)), 0)
                       from public.regions g where g.state_id = s.id)
                      * private.cfg(case when r.role = 'leader' then 'salary_scale_leader' else 'salary_scale_minister' end), 2);
      if v_gold > 0 then
        insert into private.office_payouts (day, player_id, role, gold) values (v_day, r.player_id, r.role, v_gold)
          on conflict do nothing;
        if found then
          perform private.change_balance(r.player_id, 'gold', v_gold, 'office_salary', jsonb_build_object('role', r.role, 'state', s.id));
          v_paid := v_paid + 1;
        end if;
      end if;
    end loop;
    -- Valiler: kendi ili için
    for r in select g.governor_id as player_id, g.id as region_id from public.regions g
             where g.state_id = s.id and g.governor_id is not null and private.citizen_state(g.governor_id) = s.id loop
      v_gold := coalesce(private.office_salary_preview(s.id, 'governor', r.region_id), 0);
      if v_gold > 0 then
        insert into private.office_payouts (day, player_id, role, gold) values (v_day, r.player_id, 'governor', v_gold)
          on conflict do nothing;
        if found then
          perform private.change_balance(r.player_id, 'gold', v_gold, 'office_salary', jsonb_build_object('role', 'governor', 'state', s.id));
          v_paid := v_paid + 1;
        end if;
      end if;
    end loop;
  end loop;
  delete from private.office_payouts where day < v_day - 30;
  return v_paid;
end;
$$;

create or replace function public.appoint_governor(p_region bigint, p_nickname text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  s public.states := private.leader_state((select auth.uid()));
  g public.regions;
  v_new uuid;
begin
  select * into g from public.regions where id = p_region for update;
  if not found or g.state_id is distinct from s.id then
    raise exception 'yalnız kendi illerine vali atanır' using errcode = 'P0001';
  end if;
  if g.autonomy_id is not null and g.autonomy_id <> g.id then
    raise exception 'bu il bir özerkliğin parçası; vali özerkliğin merkezine atanır' using errcode = 'P0001';
  end if;
  if nullif(trim(coalesce(p_nickname, '')), '') is not null then
    v_new := private.check_appointee(p_nickname, s.id, v_uid);
  end if;
  update public.regions set governor_id = v_new where id = g.id;
  if g.governor_id is not null then
    perform private.notify(g.governor_id, 'office_removed', jsonb_build_object('office', 'governor', 'region', g.name, 'state', s.name, 'reason', 'dismissed'), '/siyaset');
  end if;
  if v_new is not null then
    perform private.notify(v_new, 'office_appointed', jsonb_build_object('office', 'governor', 'region', g.name, 'state', s.name), '/siyaset');
  end if;
end;
$$;

create or replace function private.trg_region_state_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- İl el değiştirince özerklikten çıkar; merkez ise özerklik dağılır
  if new.state_id is distinct from old.state_id and old.autonomy_id is not null then
    new.autonomy_id := null;
    if old.autonomy_id = old.id then
      update public.regions set autonomy_id = null where autonomy_id = old.id and id <> old.id;
    end if;
  end if;
  if new.state_id is distinct from old.state_id and old.governor_id is not null then
    new.governor_id := null;
    perform private.notify(old.governor_id, 'office_removed',
      jsonb_build_object('office', 'governor', 'region', new.name, 'reason', 'region_lost'), '/siyaset');
  end if;
  return new;
end;
$$;

CREATE OR REPLACE FUNCTION public.region_info(p_region bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  g public.regions;
  q record;
  v_my_state bigint;
  v_war bigint;
  b record;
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
  select * into b from private.border_check(v_uid, g.id);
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
    'can_revolt', v_war is null and p.region_id = g.id and p.home_region_id = g.id and g.state_id is not null and v_my_state is null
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
    'travel', jsonb_build_object('km', q.km, 'seconds', q.seconds, 'money', q.money + b.fee, 'fee', b.fee, 'blocked', b.blocked),
    'governor', (select nickname from public.players where id = coalesce((select governor_id from public.regions where id = g.autonomy_id), g.governor_id)),
    'autonomy', (select name from public.regions where id = g.autonomy_id),
    'budget', coalesce((select jsonb_object_agg(item, amount) from public.region_budget where region_id = g.id and amount > 0), '{}'::jsonb)
  );
end;
$function$;

create or replace function public.government_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  s public.states;
  v_office text;
  v_office_state bigint;
  v_region bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into s from public.states where id = private.citizen_state(v_uid);
  if not found then
    return jsonb_build_object('state', null);
  end if;
  select x.office, x.state_id, x.region_id into v_office, v_office_state, v_region from private.player_office(v_uid) x;
  if v_office_state is distinct from s.id then
    v_office := null;
    v_region := null;
  end if;
  return jsonb_build_object(
    'state', jsonb_build_object('id', s.id, 'name', s.name, 'gov_form', s.gov_form),
    'is_leader', s.leader_id = v_uid,
    'leader', (select jsonb_build_object('nickname', p.nickname, 'salary', private.office_salary_preview(s.id, 'leader'))
               from public.players p where p.id = s.leader_id),
    'offices_all', (select jsonb_agg(jsonb_build_object(
                     'office', o0.office,
                     'nickname', (select p.nickname from public.state_offices x join public.players p on p.id = x.player_id
                                  where x.state_id = s.id and x.office = o0.office),
                     'salary', private.office_salary_preview(s.id, o0.office)) order by o0.office)
                   from (select unnest(case when s.gov_form = 'dictatorship' then array['economy'] else array['economy', 'foreign'] end) as office) o0),
    'regions', (select jsonb_agg(jsonb_build_object(
                  'id', g.id, 'name', g.name, 'development', g.development_index,
                  'autonomy', (select name from public.regions where id = g.autonomy_id), 'is_center', g.autonomy_id = g.id,
                  'governor', (select nickname from public.players where id = g.governor_id),
                  'salary', private.office_salary_preview(s.id, 'governor', g.id)) order by g.name)
                from public.regions g where g.state_id = s.id),
    'my_office', case when v_office is null then null else jsonb_build_object(
                   'office', v_office,
                   'region', (select name from public.regions where id = v_region),
                   'salary', private.office_salary_preview(s.id, v_office, v_region)) end,
    'my_powers', to_jsonb(private.office_kinds(v_uid, s.id)),
    'my_region_id', v_region,
    'budget', (select jsonb_object_agg(b.item, b.amount) from public.state_budget b where b.state_id = s.id),
    'top_donors', (select coalesce(jsonb_agg(x order by x.total desc), '[]'::jsonb) from (
                     select p.nickname, d.item, sum(d.amount) as total
                     from public.state_donations d join public.players p on p.id = d.player_id
                     where d.state_id = s.id and d.created_at > now() - interval '30 days'
                     group by p.nickname, d.item order by sum(d.amount) desc limit 8) x),
    'my_storage', (select coalesce(jsonb_object_agg(pr.resource, pr.amount), '{}'::jsonb)
                   from public.player_resources pr where pr.player_id = v_uid and pr.resource in ('oil', 'ore', 'uranium', 'diamonds'))
  );
end;
$$;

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
  v_full boolean;
  v_kinds text[];
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.clean_citizenship(v_uid);
  v_state := private.citizen_state(v_uid);
  v_full := v_state is not null and private.can_legislate(v_uid, v_state);
  v_kinds := case when v_state is null then '{}'::text[] else private.office_kinds(v_uid, v_state) end;
  if not v_full and cardinality(v_kinds) = 0 then
    raise exception 'kanunu milletvekilleri, başkan ve bakanlar önerir' using errcode = 'P0001';
  end if;
  -- Milletvekili/lider olmayan bakan ve vali yalnız kendi alanındaki kanunları önerebilir
  if not v_full then
    if not (p_kind = any (v_kinds)) then
      raise exception 'bu kanunu önermeye yetkin yok' using errcode = 'P0001';
    end if;
    if not private.office_instant(v_uid, v_state, p_kind, coalesce(p_params, '{}'::jsonb)) then
      raise exception 'vali yalnız kendi ilinde yetkilidir' using errcode = 'P0001';
    end if;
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

  elsif p_kind in ('impeach', 'gov_form') then
    select x.params, x.title into v_params, v_title from private.check_gov_law(v_state, p_kind, v_params, v_uid) x;

  elsif p_kind in ('rename', 'capital', 'early_election', 'parliament_size', 'market_tax', 'borders', 'travel_fee', 'independence', 'autonomy', 'autonomy_add') then
    select x.params, x.title into v_params, v_title from private.check_state_law(v_state, p_kind, v_params) x;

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
      perform private.spend_for_region(l.state_id, g.id, 'gold', v_cost_gold, 'altın');
      perform private.spend_for_region(l.state_id, g.id, 'ore', v_cost_ore, 'cevher');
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
      perform private.spend_for_region(l.state_id, g.id, 'gold', v_cost_gold, 'altın');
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

    elsif l.kind in ('impeach', 'gov_form') then
      perform private.apply_gov_law(l);

    elsif l.kind in ('rename', 'capital', 'early_election', 'parliament_size', 'market_tax', 'borders', 'travel_fee', 'independence', 'autonomy', 'autonomy_add') then
      perform private.apply_state_law(l);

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

revoke all on function private.storage_limit(uuid, text), private.economy_actor(uuid), private.expire_state_market(),
  private.trg_market_sanction(), private.run_auctions(), private.autonomy_regions(bigint) from public, anon, authenticated;
revoke all on function public.storage_overview(), public.craft_energy_drinks(integer), public.use_energy_drinks(),
  public.state_market_sell(text, numeric, numeric), public.state_market_cancel(bigint), public.state_market_buy(bigint, numeric),
  public.set_sanction(bigint, boolean), public.state_market_overview(), public.place_bid(bigint, bigint),
  public.create_factory_auction(bigint, bigint), public.auctions_overview() from public, anon;
grant execute on function public.storage_overview(), public.craft_energy_drinks(integer), public.use_energy_drinks(),
  public.state_market_sell(text, numeric, numeric), public.state_market_cancel(bigint), public.state_market_buy(bigint, numeric),
  public.set_sanction(bigint, boolean), public.state_market_overview(), public.place_bid(bigint, bigint),
  public.create_factory_auction(bigint, bigint), public.auctions_overview() to authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('auctions', '* * * * *', 'select private.run_auctions()');
    perform cron.schedule('state-market-expire', '17 * * * *', 'select private.expire_state_market()');
  end if;
end;
$$;
