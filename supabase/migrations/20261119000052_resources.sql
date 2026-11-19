-- Kaynak eklemeleri:
-- 1) Yeni kaynaklar: Kömür ve Doğalgaz. İllerde üretilir, pazarda satılır, bağışlanır, bütçeye girer.
--    Hastane ve okul binası doğalgaz, askeri üs ve altyapı kömür ister.
-- 2) İllerin kaynak rezervleri %50 büyüdü ve hepsi dolduruldu.
-- 3) Başlangıç paketi: yeni oyunculara (ve bir kez mevcut oyunculara) kaynak ve altın.
-- 4) Devlet bütçelerine bir kerelik başlangıç fonu.

insert into public.resources (key, name, unit_value, reserve_base, sort) values
  ('coal', 'Kömür', 120, 35000, 6),
  ('gas', 'Doğalgaz', 250, 20000, 7)
on conflict (key) do nothing;

insert into public.game_config (key, value, note) values
  ('build_energy_per_level', 400, 'bina kanunu: seviye başına doğalgaz (hastane, okul) ya da kömür (askeri üs, altyapı)'),
  ('start_pack_oil', 300, 'başlangıç paketi: petrol'),
  ('start_pack_ore', 400, 'başlangıç paketi: cevher'),
  ('start_pack_coal', 300, 'başlangıç paketi: kömür'),
  ('start_pack_gas', 200, 'başlangıç paketi: doğalgaz'),
  ('start_pack_uranium', 20, 'başlangıç paketi: uranyum'),
  ('start_pack_diamonds', 5, 'başlangıç paketi: elmas'),
  ('start_pack_gold', 10, 'başlangıç paketi: altın')
on conflict (key) do nothing;

alter table public.ledger drop constraint if exists ledger_currency_check;
alter table public.ledger add constraint ledger_currency_check
  check (currency in ('money', 'gold', 'oil', 'ore', 'uranium', 'diamonds', 'coal', 'gas', 'tanks', 'aircraft', 'missiles'));
alter table public.state_budget drop constraint if exists state_budget_item_check;
alter table public.state_budget add constraint state_budget_item_check
  check (item in ('money', 'gold', 'oil', 'ore', 'uranium', 'diamonds', 'coal', 'gas'));
alter table public.region_budget drop constraint if exists region_budget_item_check;
alter table public.region_budget add constraint region_budget_item_check
  check (item in ('money', 'gold', 'oil', 'ore', 'uranium', 'diamonds', 'coal', 'gas'));
alter table public.state_market_offers drop constraint if exists state_market_offers_item_check;
alter table public.state_market_offers add constraint state_market_offers_item_check
  check (item in ('oil', 'ore', 'uranium', 'diamonds', 'coal', 'gas'));

-- İllere kömür ve doğalgaz: her ilin endeksi adından türetilir (sabit); doğalgaz petrol ülkelerinde zengin.
-- Kaynağı olan her ilde devlet tesisi açılır. Yeni eklenen illerde de çağrılabilir (tekrar çalışması zararsız).
create or replace function private.seed_new_resources()
returns void
language sql
security definer
set search_path = ''
as $$
insert into public.region_resources (region_id, resource, idx, reserve, reserve_max)
select g.id, x.key, x.idx, x.idx * r.reserve_base, x.idx * r.reserve_base
from public.regions g
cross join lateral (
  select 'coal' as key,
         case when abs(hashtext(g.name || ':coal')) % 10 < 3 then 0 else 1 + abs(hashtext(g.name || ':coal2')) % 5 end as idx
  union all
  select 'gas',
         least(7, case when abs(hashtext(g.name || ':gas')) % 10 < 4 then 0 else 1 + abs(hashtext(g.name || ':gas2')) % 4 end
                  + case when g.country in ('İran', 'Irak', 'Azerbaycan', 'Suriye') then 2 else 0 end)
) x
join public.resources r on r.key = x.key
on conflict do nothing;

insert into public.factories (owner_id, region_id, resource, name, level, wage_pct)
select null, g.id, rr.resource,
       case when char_length(g.name || ' ' || r.name || ' Tesisi') <= 30 then g.name || ' ' || r.name || ' Tesisi' else left(g.name || ' ' || r.name, 30) end, 1, private.cfg('state_factory_wage_pct')::smallint
from public.region_resources rr
join public.regions g on g.id = rr.region_id
join public.resources r on r.key = rr.resource
where rr.resource in ('coal', 'gas') and rr.idx > 0
  and not exists (select 1 from public.factories f where f.region_id = g.id and f.resource = rr.resource and f.owner_id is null);
$$;
revoke all on function private.seed_new_resources() from public, anon, authenticated;
select private.seed_new_resources();

-- Rezervler %50 büyür (bir kez) ve doldurulur
do $$
begin
  if not exists (select 1 from public.game_config where key = 'reserve_boost_done') then
    update public.resources set reserve_base = reserve_base * 1.5 where key in ('gold', 'oil', 'ore', 'uranium', 'diamonds');
    insert into public.game_config (key, value, note) values ('reserve_boost_done', 1, 'rezerv artışı uygulandı');
  end if;
end;
$$;
update public.region_resources rr set reserve_max = rr.idx * r.reserve_base, reserve = rr.idx * r.reserve_base
from public.resources r where r.key = rr.resource and r.reserve_base > 0;

create or replace function private.give_start_pack(p_player uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  k text;
  v numeric;
begin
  foreach k in array array['oil', 'ore', 'coal', 'gas', 'uranium', 'diamonds'] loop
    v := coalesce(private.cfg('start_pack_' || k), 0);
    if v > 0 then
      perform private.change_item(p_player, k, v, 'start_pack');
    end if;
  end loop;
  v := coalesce(private.cfg('start_pack_gold'), 0);
  if v > 0 then
    perform private.change_balance(p_player, 'gold', v, 'start_pack');
  end if;
end;
$$;
revoke all on function private.give_start_pack(uuid) from public, anon, authenticated;

-- Mevcut oyunculara bir kez başlangıç paketi
do $$
declare
  r record;
begin
  for r in select p.id from public.players p
           where not exists (select 1 from public.ledger l where l.player_id = p.id and l.reason = 'start_pack') loop
    perform private.give_start_pack(r.id);
  end loop;
end;
$$;

-- Devlet bütçelerine bir kerelik başlangıç fonu
do $$
declare
  s record;
begin
  if not exists (select 1 from public.game_config where key = 'state_seed_done') then
    for s in select id from public.states loop
      perform private.state_add(s.id, 'money', 5000000);
      perform private.state_add(s.id, 'gold', 200);
      perform private.state_add(s.id, 'oil', 20000);
      perform private.state_add(s.id, 'ore', 30000);
      perform private.state_add(s.id, 'coal', 20000);
      perform private.state_add(s.id, 'gas', 15000);
      perform private.state_add(s.id, 'uranium', 1000);
      perform private.state_add(s.id, 'diamonds', 100);
    end loop;
    insert into public.game_config (key, value, note) values ('state_seed_done', 1, 'devlet bütçesi başlangıç fonu verildi');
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
    if v_params->>'item' not in ('money', 'gold', 'oil', 'ore', 'uranium', 'diamonds', 'coal', 'gas') then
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
  if p_item not in ('money', 'gold', 'oil', 'ore', 'uranium', 'diamonds', 'coal', 'gas') then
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
                   from public.player_resources pr where pr.player_id = v_uid and pr.resource in ('oil', 'ore', 'uranium', 'diamonds', 'coal', 'gas'))
  );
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
  if p_item not in ('money', 'gold', 'oil', 'ore', 'uranium', 'diamonds', 'coal', 'gas') then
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
  if p_item not in ('oil', 'ore', 'uranium', 'diamonds', 'coal', 'gas') then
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

create or replace function private.storage_limit(p_player uuid, p_item text)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select floor(
    private.cfg(case when p_item in ('oil', 'ore', 'coal', 'gas') then 'storage_base_bulk'
                     when p_item in ('uranium', 'diamonds') then 'storage_base_rare'
                     else 'storage_base_weapon' end)
    * greatest(p.level, 1) * (1 + p.endurance / 100.0)
    * case when private.is_premium(p) then 2 else 1 end)
  from public.players p where p.id = p_player;
$$;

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
      -- Hastane ve okul doğalgaz, askeri üs ve altyapı kömür ister
      perform private.spend_for_region(l.state_id, g.id, case when v_col in ('health', 'education') then 'gas' else 'coal' end,
        private.cfg('build_energy_per_level') * v_level, case when v_col in ('health', 'education') then 'doğalgaz' else 'kömür' end);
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
  if not exists (select 1 from public.regions where id = p_home_region) then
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
  perform private.give_start_pack(v_uid);
  return p;
end;
$$;
