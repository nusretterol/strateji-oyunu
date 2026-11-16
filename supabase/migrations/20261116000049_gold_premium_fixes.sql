-- Düzeltmeler ve iyileştirmeler:
-- 1) Altın tam sayı: bakiyeler, bütçeler, maaşlar ve fiyatlar tam altındır. Kesirli kazanç (ör. 10,23 altın maaş)
--    oyuncunun küsurat hanesinde birikir ve 1'i geçtikçe bakiyeye eklenir; hiçbir şey kaybolmaz. Altın harcaması yukarı yuvarlanır.
-- 2) Premium: fabrikada %25 daha çok üretir/kazanır, savaşta %20 daha çok vurur. Otomatik çalışma 10 dakikada bir
--    çalışır ve son durumunu (çalıştı / neden çalışamadı) oyuncuya gösterir.
-- 3) Herhangi bir devlete bağış (devlet sayfasından); altın bağışı tam sayı.
-- 4) Kaynak yenileme kanunu: tükenen il kaynağını hemen doldurur (vali ve ekonomi bakanı oylamasız).
-- 5) Bütçe aktarımı artık oyunculara yapılamaz; yalnız başka devlete ya da kendi ilinin bütçesine.

alter table public.players add column if not exists gold_frac numeric(10, 4) not null default 0 check (gold_frac >= 0 and gold_frac < 1);
alter table public.players add column if not exists auto_work_at timestamptz;
alter table public.players add column if not exists auto_work_note text;

insert into public.game_config (key, value, note) values
  ('premium_work_bonus', 1.25, 'premium oyuncunun fabrika üretim/maaş çarpanı'),
  ('premium_damage_bonus', 1.2, 'premium oyuncunun savaş hasarı çarpanı'),
  ('explore_gold_per_idx', 20, 'kaynak yenileme kanunu: kaynak endeksi başına altın')
on conflict (key) do nothing;

alter table public.laws drop constraint if exists laws_kind_check;
alter table public.laws add constraint laws_kind_check check (kind in (
  'war', 'tax', 'build', 'develop', 'transfer', 'treaty', 'treaty_accept', 'treaty_end', 'impeach', 'gov_form',
  'rename', 'capital', 'early_election', 'parliament_size', 'market_tax', 'borders', 'travel_fee', 'independence',
  'autonomy', 'autonomy_add', 'explore'));

-- Mevcut kesirli altın bakiyeleri: tam kısım bakiyede kalır, küsurat birikim hanesine geçer (defterde kayıtlı)
with x as (
  select id, gold - floor(gold) as frac from public.players where gold <> floor(gold) for update
), u as (
  update public.players p set gold = floor(p.gold), gold_frac = least(0.9999, p.gold_frac + x.frac)
  from x where p.id = x.id returning p.id, p.gold, x.frac
)
insert into public.ledger (player_id, currency, amount, balance_after, reason, ref)
  select id, 'gold', -frac, gold, 'gold_rounding', jsonb_build_object('to_fraction', frac) from u;
update public.state_budget set amount = floor(amount) where item = 'gold' and amount <> floor(amount);
update public.region_budget set amount = floor(amount) where item = 'gold' and amount <> floor(amount);

drop function if exists public.donate_to_state(text, numeric);
create or replace function private.change_balance(p_player uuid, p_currency text, p_amount numeric, p_reason text, p_ref jsonb default null)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_after numeric;
  v_frac numeric;
  v_int numeric;
begin
  if p_amount = 0 then
    return null;
  end if;
  -- Altın her zaman tam sayıdır: kesirli kazanç küsurat hanesinde birikir, tamamlandıkça bakiyeye eklenir;
  -- altın harcaması yukarı yuvarlanır.
  if p_currency = 'gold' then
    if p_amount > 0 then
      select gold_frac into v_frac from public.players where id = p_player for update;
      v_int := floor(coalesce(v_frac, 0) + p_amount);
      update public.players set gold_frac = coalesce(v_frac, 0) + p_amount - v_int where id = p_player;
      p_amount := v_int;
      if p_amount = 0 then
        return (select gold from public.players where id = p_player);
      end if;
    else
      p_amount := -ceil(-p_amount);
    end if;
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

create or replace function private.state_add(p_state bigint, p_item text, p_amount numeric)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.state_budget (state_id, item, amount)
    values (p_state, p_item, case when p_item = 'gold' then round(p_amount) else p_amount end)
    on conflict (state_id, item) do update set amount = public.state_budget.amount + excluded.amount;
$$;

CREATE OR REPLACE FUNCTION public.place_offer(p_side text, p_item text, p_amount numeric, p_price numeric)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  if (p_item = 'gold' or exists (select 1 from public.weapons where key = p_item)) and v_amount <> floor(v_amount) then
    raise exception 'altın ve silahlar tam adet satılır' using errcode = 'P0001';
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
$function$;

CREATE OR REPLACE FUNCTION public.take_offer(p_offer bigint, p_amount numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  o public.market_offers;
  v_amount numeric := round(p_amount, 2);
  v_total bigint;
  v_ref jsonb;
  v_owner uuid;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  -- İki oyuncunun satırı her zaman aynı sırayla kilitlenir (karşılıklı alımda kilitlenme olmasın)
  select player_id into v_owner from public.market_offers where id = p_offer;
  if v_owner is null then
    raise exception 'teklif artık yok' using errcode = 'P0001';
  end if;
  perform 1 from public.players where id in (v_uid, v_owner) order by id for update;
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
  if (o.item = 'gold' or exists (select 1 from public.weapons where key = o.item)) and v_amount <> floor(v_amount) then
    raise exception 'altın ve silahlar tam adet satılır' using errcode = 'P0001';
  end if;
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
    -- Parça satışta aşağı yuvarlanır (emanet her zaman yeter), son parçada emanetin tamamı ödenir.
    if v_amount = o.amount then
      v_total := o.escrow_money;
    else
      v_total := least(o.escrow_money, floor(v_amount * o.price));
      if v_total < 1 then
        raise exception 'miktar çok küçük' using errcode = 'P0001';
      end if;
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
$function$;

create or replace function private.office_salary_preview(p_state bigint, p_role text, p_region bigint default null)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select floor(case
    when p_role = 'governor' then
      (select coalesce(sum(private.salary_rate('governor', s.gov_form, g.development_index)), 0)
       from public.regions g where g.id = p_region or g.autonomy_id = p_region)
      * private.cfg('salary_scale_governor')
    else
      (select coalesce(sum(private.salary_rate(p_role, s.gov_form, g.development_index)), 0) from public.regions g where g.state_id = p_state)
      * private.cfg(case when p_role = 'leader' then 'salary_scale_leader' else 'salary_scale_minister' end)
  end)
  from public.states s where s.id = p_state;
$$;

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
  v_cost := ceil(p_qty * private.cfg('energy_drink_gold'));
  perform 1 from public.players where id = v_uid for update;
  perform private.change_balance(v_uid, 'gold', -v_cost, 'energy_drink', jsonb_build_object('qty', p_qty));
  update public.players set energy_drinks = energy_drinks + p_qty where id = v_uid;
  return p_qty;
end;
$$;

create or replace function public.donate_to_region(p_region bigint, p_item text, p_amount numeric)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_amount numeric;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if not exists (select 1 from public.regions where id = p_region) then
    raise exception 'bölge bulunamadı';
  end if;
  if p_item not in ('money', 'gold', 'oil', 'ore', 'uranium', 'diamonds') then
    raise exception 'bağışlanacak şeyi seç' using errcode = 'P0001';
  end if;
  v_amount := round(p_amount, case when p_item in ('money', 'gold') then 0 else 2 end);
  if v_amount is null or v_amount < private.cfg('state_donation_min') then
    raise exception 'bağış miktarı yaz' using errcode = 'P0001';
  end if;
  perform 1 from public.players where id = v_uid for update;
  if p_item in ('money', 'gold') then
    perform private.change_balance(v_uid, p_item, -v_amount, 'region_donation', jsonb_build_object('region', p_region));
  else
    perform private.change_item(v_uid, p_item, -v_amount, 'region_donation', jsonb_build_object('region', p_region));
  end if;
  insert into public.region_budget (region_id, item, amount) values (p_region, p_item, v_amount)
    on conflict (region_id, item) do update set amount = public.region_budget.amount + excluded.amount;
  insert into public.state_donations (state_id, region_id, player_id, item, amount)
    values ((select state_id from public.regions where id = p_region), p_region, v_uid, p_item, v_amount);
  return v_amount;
end;
$$;

create or replace function public.donate_to_state(p_item text, p_amount numeric, p_state bigint default null)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_state bigint;
  v_amount numeric;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  v_state := coalesce(p_state, private.citizen_state(v_uid));
  if v_state is null or not exists (select 1 from public.states where id = v_state) then
    raise exception 'bir devletin vatandaşı değilsin' using errcode = 'P0001';
  end if;
  if p_item not in ('money', 'gold', 'oil', 'ore', 'uranium', 'diamonds') then
    raise exception 'bağışlanacak şeyi seç' using errcode = 'P0001';
  end if;
  v_amount := round(p_amount, case when p_item in ('money', 'gold') then 0 else 2 end);
  if v_amount is null or v_amount < private.cfg('state_donation_min') then
    raise exception 'bağış miktarı yaz' using errcode = 'P0001';
  end if;
  perform 1 from public.players where id = v_uid for update;
  if p_item in ('money', 'gold') then
    perform private.change_balance(v_uid, p_item, -v_amount, 'state_donation', jsonb_build_object('state', v_state));
  else
    perform private.change_item(v_uid, p_item, -v_amount, 'state_donation', jsonb_build_object('state', v_state));
  end if;
  perform private.state_add(v_state, p_item, v_amount);
  insert into public.state_donations (state_id, player_id, item, amount) values (v_state, v_uid, p_item, v_amount);
  return v_amount;
end;
$$;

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
       * case when private.is_premium(p) then private.cfg('premium_work_bonus') else 1 end
  from public.region_resources rr
  join public.resources r on r.key = rr.resource
  where rr.region_id = f.region_id and rr.resource = f.resource;
$$;

create or replace function private.damage_per_10(p public.players, p_weapon text)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select (private.cfg('dmg_base')
       * (1 + p.strength * private.cfg('dmg_strength'))
       * (1 + p.level * private.cfg('dmg_level'))
       + coalesce((select damage from public.weapons where key = p_weapon), 0))
       * case when private.is_premium(p) then private.cfg('premium_damage_bonus') else 1 end;
$$;

create or replace function private.run_auto_work()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  p public.players;
  v_step integer := private.cfg('work_energy')::integer;
  v_energy integer;
  v_done integer := 0;
begin
  -- Süresi biten premiumlarda otomatik çalışma kapanır
  update public.players set auto_work = false where auto_work and (premium_until is null or premium_until <= now());
  for r in select id from public.players where auto_work and factory_id is not null and travel_to is null loop
    begin
      p := private.refresh_energy(r.id);
      v_energy := (p.energy / v_step) * v_step;
      if v_energy >= v_step then
        perform private.do_work(r.id, v_energy, true);
        update public.players set auto_work_at = now(), auto_work_note = null where id = r.id;
        v_done := v_done + 1;
      end if;
    exception when others then
      -- Fabrika başka ilde, kaynak tükendi vb.: bu tur atlanır, sebebi oyuncuya gösterilir
      update public.players set auto_work_note = sqlerrm, auto_work_at = now() where id = r.id;
    end;
  end loop;
  return v_done;
end;
$$;

create or replace function private.office_kinds(p_player uuid, p_state bigint)
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select case x.office
      when 'economy' then array['tax', 'build', 'develop', 'transfer', 'market_tax', 'explore']
      when 'foreign' then array['treaty', 'treaty_accept', 'treaty_end', 'borders', 'travel_fee']
      when 'governor' then array['build', 'develop', 'explore']
    end
    from private.player_office(p_player) x
    where x.state_id = p_state and private.citizen_state(p_player) = p_state), '{}'::text[]);
$$;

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
  elsif p_kind = 'explore' then
    select * into g from public.regions where id = (p_params ->> 'region_id')::bigint;
    if not found or g.state_id is distinct from p_state then
      raise exception 'yalnız kendi illerimizden seçilir' using errcode = 'P0001';
    end if;
    if not exists (select 1 from public.region_resources where region_id = g.id and resource = p_params ->> 'resource' and idx > 0) then
      raise exception 'bu ilde bu kaynak yok' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('region_id', g.id, 'resource', p_params ->> 'resource');
    title := g.name || ' · ' || (select name from public.resources where key = p_params ->> 'resource') || ' kaynak yenileme';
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
  elsif l.kind = 'explore' then
    select * into g from public.regions where id = (l.params ->> 'region_id')::bigint;
    if g.state_id is distinct from l.state_id then
      raise exception 'il artık bizim değil';
    end if;
    perform private.spend_for_region(l.state_id, g.id, 'gold',
      private.cfg('explore_gold_per_idx') * (select idx from public.region_resources where region_id = g.id and resource = l.params ->> 'resource'), 'altın');
    update public.region_resources set reserve = reserve_max where region_id = g.id and resource = l.params ->> 'resource';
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

  elsif p_kind in ('rename', 'capital', 'early_election', 'parliament_size', 'market_tax', 'borders', 'travel_fee', 'independence', 'autonomy', 'autonomy_add', 'explore') then
    select x.params, x.title into v_params, v_title from private.check_state_law(v_state, p_kind, v_params) x;

  elsif p_kind = 'transfer' then
    v_amount := round((v_params->>'amount')::numeric, case when v_params->>'item' in ('money', 'gold') then 0 else 2 end);
    if v_amount is null or v_amount <= 0 then
      raise exception 'miktar geçersiz' using errcode = 'P0001';
    end if;
    if v_params->>'item' not in ('money', 'gold', 'oil', 'ore', 'uranium', 'diamonds') then
      raise exception 'aktarılacak şeyi seç' using errcode = 'P0001';
    end if;
    if v_params->>'target' = 'region' then
      select * into g from public.regions where id = (v_params->>'region_id')::bigint;
      if not found or g.state_id is distinct from v_state then
        raise exception 'yalnız kendi illerimize aktarılır' using errcode = 'P0001';
      end if;
      v_params := jsonb_build_object('target', 'region', 'region_id', g.id, 'item', v_params->>'item', 'amount', v_amount);
      v_title := g.name || ' il bütçesine ' || v_amount || ' ' || coalesce((select name from public.resources where key = v_params->>'item'), 'para') || ' aktarımı';
    elsif v_params->>'target' = 'state' then
      if (v_params->>'state_id')::bigint = v_state or not exists (select 1 from public.states where id = (v_params->>'state_id')::bigint) then
        raise exception 'devlet seç' using errcode = 'P0001';
      end if;
      v_params := jsonb_build_object('target', 'state', 'state_id', (v_params->>'state_id')::bigint, 'item', v_params->>'item', 'amount', v_amount);
      v_title := (select name from public.states where id = (v_params->>'state_id')::bigint) || ' devletine ' || v_amount || ' '
                 || coalesce((select name from public.resources where key = v_params->>'item'), 'para') || ' aktarımı';
    else
      raise exception 'bütçe yalnız başka bir devlete ya da kendi illerimize aktarılabilir' using errcode = 'P0001';
    end if;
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

    elsif l.kind in ('rename', 'capital', 'early_election', 'parliament_size', 'market_tax', 'borders', 'travel_fee', 'independence', 'autonomy', 'autonomy_add', 'explore') then
      perform private.apply_state_law(l);

    elsif l.kind = 'transfer' then
      v_amount := (l.params->>'amount')::numeric;
      v_item := l.params->>'item';
      if l.params ? 'player_id' then
        raise exception 'oyunculara bütçe aktarımı kaldırıldı';
      end if;
      update public.state_budget set amount = amount - v_amount
        where state_id = l.state_id and item = v_item and amount >= v_amount;
      if not found then raise exception 'bütçede yeterli % yok', v_item; end if;
      if l.params->>'target' = 'region' then
        insert into public.region_budget (region_id, item, amount) values ((l.params->>'region_id')::bigint, v_item, v_amount)
          on conflict (region_id, item) do update set amount = public.region_budget.amount + excluded.amount;
      else
        perform private.state_add((l.params->>'state_id')::bigint, v_item, v_amount);
      end if;
    end if;
    update public.laws set status = 'passed', finished_at = now() where id = l.id;
  exception when others then
    update public.laws set status = 'failed', finished_at = now(), note = sqlerrm where id = l.id;
  end;
end;
$function$;

revoke all on function public.donate_to_state(text, numeric, bigint) from public, anon;
grant execute on function public.donate_to_state(text, numeric, bigint) to authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('auto-work', '*/10 * * * *', 'select private.run_auto_work()');
  end if;
end;
$$;
