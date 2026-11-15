-- =====================================================================
-- Pazar ve döviz ofisi: tek teklif defteri
--   sell: satıcı malı emanete bırakır, alıcı parayla alır
--   buy : alıcı parayı emanete bırakır, satıcı malı verip parayı alır
-- Altın da bu defterde para karşılığı alınıp satılır (döviz ofisi).
-- Eşleştirme otomatik değil: oyuncu listedeki bir teklifi seçip kabul eder.
-- Her hareket deftere (ledger) yazılır, her işlem market_trades'e düşer.
-- =====================================================================

create table public.market_offers (
  id bigint generated always as identity primary key,
  player_id uuid not null references public.players (id) on delete cascade,
  side text not null check (side in ('sell', 'buy')),
  item text not null check (item in ('gold', 'oil', 'ore', 'uranium', 'diamonds')),
  amount numeric(18, 2) not null check (amount > 0),
  price numeric(14, 2) not null check (price > 0), -- birim başına para
  escrow_money bigint not null default 0 check (escrow_money >= 0), -- yalnız alış teklifinde
  created_at timestamptz not null default now()
);
create index market_offers_book_idx on public.market_offers (item, side, price);
create index market_offers_player_idx on public.market_offers (player_id);

create table public.market_trades (
  id bigint generated always as identity primary key,
  item text not null,
  amount numeric(18, 2) not null,
  price numeric(14, 2) not null,
  total bigint not null,
  seller_id uuid references public.players (id) on delete set null,
  buyer_id uuid references public.players (id) on delete set null,
  created_at timestamptz not null default now()
);
create index market_trades_item_idx on public.market_trades (item, created_at desc);
create index market_trades_seller_idx on public.market_trades (seller_id);
create index market_trades_buyer_idx on public.market_trades (buyer_id);

alter table public.market_offers enable row level security;
alter table public.market_trades enable row level security;
-- Teklif defteri herkese açık; kimin teklifi olduğu market_book() ile takma adla gösterilir.
create policy market_offers_read on public.market_offers for select to authenticated using (true);
create policy market_trades_read on public.market_trades for select to authenticated using (true);
revoke insert, update, delete on public.market_offers, public.market_trades from anon, authenticated;
revoke all on public.market_offers, public.market_trades from anon;

-- Pazar ekranının verisi: seçilen malın satış ve alış teklifleri, son işlemler, oyuncunun teklifleri.
create or replace function public.market_book(p_item text)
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
    'item', p_item,
    'unit_value', (select unit_value from public.resources where key = p_item),
    'have', case when p_item = 'gold' then (select gold from public.players where id = v_uid)
                 else coalesce((select amount from public.player_resources where player_id = v_uid and resource = p_item), 0) end,
    'last_price', (select price from public.market_trades where item = p_item order by id desc limit 1),
    'sells', coalesce((
      select jsonb_agg(jsonb_build_object('id', o.id, 'amount', o.amount, 'price', o.price,
                                          'seller', pl.nickname, 'mine', o.player_id = v_uid) order by o.price, o.id)
      from (select * from public.market_offers where item = p_item and side = 'sell' order by price, id limit 30) o
      join public.players pl on pl.id = o.player_id), '[]'::jsonb),
    'buys', coalesce((
      select jsonb_agg(jsonb_build_object('id', o.id, 'amount', o.amount, 'price', o.price,
                                          'buyer', pl.nickname, 'mine', o.player_id = v_uid) order by o.price desc, o.id)
      from (select * from public.market_offers where item = p_item and side = 'buy' order by price desc, id limit 30) o
      join public.players pl on pl.id = o.player_id), '[]'::jsonb),
    'mine', coalesce((
      select jsonb_agg(jsonb_build_object('id', o.id, 'side', o.side, 'item', o.item, 'amount', o.amount, 'price', o.price) order by o.id desc)
      from public.market_offers o where o.player_id = v_uid), '[]'::jsonb)
  );
end;
$$;

-- Teklif verir; mal ya da para emanete alınır.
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
  if p_side not in ('sell', 'buy') or p_item not in ('gold', 'oil', 'ore', 'uranium', 'diamonds') then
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

-- Bir teklifi (kısmen ya da tamamen) kabul eder.
create or replace function public.take_offer(p_offer bigint, p_amount numeric)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  o public.market_offers;
  v_amount numeric := round(p_amount, 2);
  v_total bigint;
  v_ref jsonb;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform 1 from public.players where id = v_uid for update;
  select * into o from public.market_offers where id = p_offer for update;
  if not found then
    raise exception 'teklif artık yok' using errcode = 'P0001';
  end if;
  if o.player_id = v_uid then
    raise exception 'kendi teklifini kabul edemezsin' using errcode = 'P0001';
  end if;
  if v_amount is null or v_amount < 0.01 then
    raise exception 'miktar geçersiz' using errcode = 'P0001';
  end if;
  v_amount := least(v_amount, o.amount);
  v_ref := jsonb_build_object('offer', o.id, 'item', o.item, 'amount', v_amount, 'price', o.price);

  if o.side = 'sell' then
    -- Alıcı: ben. Parayı öderim, malı alırım. Satıcı parayı alır (mal zaten emanette).
    v_total := ceil(v_amount * o.price);
    perform private.change_item(v_uid, 'money', -v_total, 'market_buy', v_ref);
    perform private.change_item(v_uid, o.item, v_amount, 'market_buy', v_ref);
    perform private.change_item(o.player_id, 'money', v_total, 'market_sell', v_ref);
    insert into public.market_trades (item, amount, price, total, seller_id, buyer_id)
      values (o.item, v_amount, o.price, v_total, o.player_id, v_uid);
  else
    -- Satıcı: ben. Malı veririm, emanetteki parayı alırım. Alıcı malı alır.
    v_total := least(o.escrow_money, ceil(v_amount * o.price));
    if v_amount = o.amount then
      v_total := o.escrow_money; -- son parçada emanetin tamamı (yuvarlama artığı kalmasın)
    end if;
    perform private.change_item(v_uid, o.item, -v_amount, 'market_sell', v_ref);
    perform private.change_item(v_uid, 'money', v_total, 'market_sell', v_ref);
    perform private.change_item(o.player_id, o.item, v_amount, 'market_buy', v_ref);
    update public.market_offers set escrow_money = escrow_money - v_total where id = o.id;
    insert into public.market_trades (item, amount, price, total, seller_id, buyer_id)
      values (o.item, v_amount, o.price, v_total, v_uid, o.player_id);
  end if;

  if v_amount = o.amount then
    delete from public.market_offers where id = o.id;
  else
    update public.market_offers set amount = amount - v_amount where id = o.id;
  end if;

  return jsonb_build_object('side', o.side, 'item', o.item, 'amount', v_amount, 'total', v_total);
end;
$$;

-- Kendi teklifini iptal eder; emanet geri döner.
create or replace function public.cancel_offer(p_offer bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  o public.market_offers;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  delete from public.market_offers where id = p_offer and player_id = v_uid returning * into o;
  if not found then
    raise exception 'teklif bulunamadı' using errcode = 'P0001';
  end if;
  if o.side = 'sell' then
    perform private.change_item(v_uid, o.item, o.amount, 'market_refund', jsonb_build_object('offer', o.id));
  elsif o.escrow_money > 0 then
    perform private.change_item(v_uid, 'money', o.escrow_money, 'market_refund', jsonb_build_object('offer', o.id));
  end if;
end;
$$;

revoke all on function public.market_book(text), public.place_offer(text, text, numeric, numeric),
  public.take_offer(bigint, numeric), public.cancel_offer(bigint) from public, anon;
grant execute on function public.market_book(text), public.place_offer(text, text, numeric, numeric),
  public.take_offer(bigint, numeric), public.cancel_offer(bigint) to authenticated;
