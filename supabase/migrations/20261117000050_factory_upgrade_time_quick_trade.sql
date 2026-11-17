-- 1) Fabrika yükseltmesi süre alır: bedel hemen ödenir, yeni seviye süre dolunca gelir (fabrika bu arada eski
--    seviyesiyle çalışmaya devam eder). Süre: mevcut seviye × 10 dakika, en fazla 24 saat.
-- 2) Hızlı al / hızlı sat: depodan tek dokunuşla pazardaki en iyi tekliflerden alım ya da satım.

alter table public.factories add column if not exists upgrade_until timestamptz;
create index if not exists factories_upgrade_until_idx on public.factories (upgrade_until) where upgrade_until is not null;

insert into public.game_config (key, value, note) values
  ('factory_upgrade_sec_per_level', 600, 'fabrika yükseltme süresi: mevcut seviye başına saniye'),
  ('factory_upgrade_sec_max', 86400, 'fabrika yükseltme süresi üst sınırı (saniye)')
on conflict (key) do nothing;

-- Süresi dolan yükseltmeleri bitirir (dakikada bir; ekranlar da açılışta çağırır)
create or replace function private.finish_factory_upgrades(p_owner uuid default null)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  f record;
  v_n integer := 0;
begin
  for f in
    update public.factories set level = level + 1, upgrade_until = null
    where upgrade_until is not null and upgrade_until <= now() and (p_owner is null or owner_id = p_owner)
    returning id, name, level, owner_id
  loop
    v_n := v_n + 1;
    if f.owner_id is not null then
      perform private.notify(f.owner_id, 'factory_upgraded', jsonb_build_object('factory', f.name, 'level', f.level), '/pazar');
    end if;
  end loop;
  return v_n;
end;
$$;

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
  v_sec numeric;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.finish_factory_upgrades(v_uid);
  select * into f from public.factories where id = p_factory and owner_id = v_uid for update;
  if not found then
    raise exception 'bu fabrika senin değil' using errcode = 'P0001';
  end if;
  if f.upgrade_until is not null then
    raise exception 'fabrika zaten yükseltiliyor' using errcode = 'P0001';
  end if;
  if f.level >= private.cfg('factory_max_level') then
    raise exception 'fabrika maksimum seviyede' using errcode = 'P0001';
  end if;
  v_ref := jsonb_build_object('factory', f.id, 'level', f.level + 1);
  perform private.change_balance(v_uid, 'money', -(private.cfg('factory_upgrade_money') * f.level::numeric ^ 2), 'factory_upgrade', v_ref);
  perform private.change_balance(v_uid, 'gold', -(private.cfg('factory_upgrade_gold') * f.level), 'factory_upgrade', v_ref);
  v_sec := least(private.cfg('factory_upgrade_sec_max'), private.cfg('factory_upgrade_sec_per_level') * f.level);
  update public.factories set upgrade_until = now() + make_interval(secs => v_sec) where id = f.id;
  return f.level + 1;
end;
$$;

-- economy_overview: kendi fabrikalarına yükseltme bitiş zamanı eklendi
create or replace function public.economy_overview()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  v_tax numeric;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into p from public.players where id = v_uid;
  if not found then
    raise exception 'oyuncu bulunamadı';
  end if;
  perform private.refill_reserves(p.region_id);
  perform private.finish_factory_upgrades(v_uid);
  v_tax := coalesce((select s.work_tax_pct from public.states s join public.regions g on g.state_id = s.id where g.id = p.region_id),
                    private.cfg('work_tax_pct'));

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
        'region', g.name, 'workers', (select count(*) from public.players w where w.factory_id = f.id),
        'upgrade_until', f.upgrade_until) order by f.id)
      from public.factories f join public.regions g on g.id = f.region_id
      where f.owner_id = v_uid), '[]'::jsonb)
  );
end;
$$;

-- Hızlı al / sat: pazardaki en iyi tekliflerden (kendi tekliflerin hariç) sırayla alır ya da satar.
-- p_limit: alımda ödenecek en yüksek, satışta kabul edilecek en düşük birim fiyat (ekranda görülen fiyattan
-- kayma olmasın). Para ya da mal yetmezse yetebildiği kadar işlem yapar.
create or replace function public.quick_trade(p_item text, p_side text, p_amount numeric, p_limit numeric)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_whole boolean;
  v_left numeric;
  v_take numeric;
  v_have numeric;
  v_done numeric := 0;
  v_total numeric := 0;
  r jsonb;
  o record;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if p_side not in ('buy', 'sell') or not exists (select 1 from public.resources where key = p_item) then
    raise exception 'geçersiz işlem' using errcode = 'P0001';
  end if;
  v_whole := p_item = 'gold' or exists (select 1 from public.weapons where key = p_item);
  v_left := case when v_whole then floor(p_amount) else round(p_amount, 2) end;
  if v_left is null or v_left <= 0 or v_left > 1e12 then
    raise exception 'miktar geçersiz' using errcode = 'P0001';
  end if;
  if p_limit is null or p_limit <= 0 then
    raise exception 'fiyat geçersiz' using errcode = 'P0001';
  end if;

  for o in
    select id, amount, price from public.market_offers
    where item = p_item and player_id <> v_uid
      and side = case when p_side = 'buy' then 'sell' else 'buy' end
      and case when p_side = 'buy' then price <= p_limit else price >= p_limit end
    order by case when p_side = 'buy' then price else -price end, id
    limit 50
  loop
    exit when v_left <= 0;
    v_take := least(v_left, o.amount);
    if p_side = 'buy' then
      -- Paranın yettiği kadar
      v_have := (select money from public.players where id = v_uid);
      v_take := least(v_take, floor(v_have / o.price * 100) / 100);
    else
      v_have := case when p_item = 'gold' then (select gold from public.players where id = v_uid)
                     else coalesce((select amount from public.player_resources where player_id = v_uid and resource = p_item), 0) end;
      v_take := least(v_take, v_have);
    end if;
    if v_whole then
      v_take := floor(v_take);
    end if;
    exit when v_take < 0.01;
    -- Kısmi alışta küçük parça kuruşa yuvarlanamazsa bu teklif atlanır
    begin
      r := public.take_offer(o.id, v_take);
    exception when others then
      if sqlerrm = 'miktar çok küçük' then
        continue;
      end if;
      raise;
    end;
    v_done := v_done + (r ->> 'amount')::numeric;
    v_total := v_total + (r ->> 'total')::numeric;
    v_left := v_left - (r ->> 'amount')::numeric;
  end loop;

  if v_done = 0 then
    if p_side = 'buy' then
      raise exception 'bu fiyattan satış teklifi yok ya da paran yetmiyor' using errcode = 'P0001';
    end if;
    raise exception 'bu fiyattan alış teklifi yok ya da elinde yok' using errcode = 'P0001';
  end if;
  return jsonb_build_object('side', p_side, 'item', p_item, 'amount', v_done, 'total', v_total);
end;
$$;

revoke all on function public.quick_trade(text, text, numeric, numeric) from public, anon;
grant execute on function public.quick_trade(text, text, numeric, numeric) to authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('factory-upgrades', '* * * * *', 'select private.finish_factory_upgrades()');
  end if;
end;
$$;
