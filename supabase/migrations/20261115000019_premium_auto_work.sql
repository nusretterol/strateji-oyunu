-- Premium (altınla) ve otomatik çalışma: premium oyuncu yokken de fabrikasında enerjisiyle çalışır.

alter table public.players add column auto_work boolean not null default false;

insert into public.game_config (key, value, note) values
  ('premium_gold_7d', 30, '7 günlük premium fiyatı (altın)'),
  ('premium_gold_30d', 100, '30 günlük premium fiyatı (altın)')
on conflict (key) do nothing;

CREATE OR REPLACE FUNCTION private.do_work(p_uid uuid, p_energy integer, p_auto boolean default false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := p_uid;
  p public.players;
  f public.factories;
  v_step integer := private.cfg('work_energy')::integer;
  v_tax_pct numeric;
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
  -- Vergi oranını devlet kanunla belirler
  v_tax_pct := coalesce((select work_tax_pct from public.states where id = v_state), private.cfg('work_tax_pct'));

  v_units := floor(private.work_units(p, f) * (p_energy / v_step) * 100) / 100;
  v_units := least(v_units, coalesce(v_reserve, 0));
  if v_units <= 0 then
    raise exception 'bölgede bu kaynak bugünlük tükendi' using errcode = 'P0001';
  end if;

  v_wage_units := floor(v_units * f.wage_pct) / 100.0;
  v_tax_units := case when v_state is null then 0 else least(floor(v_units * v_tax_pct) / 100.0, v_units - v_wage_units) end;
  v_owner_units := greatest(0, v_units - v_wage_units - v_tax_units);
  v_ref := jsonb_build_object('factory', f.id, 'resource', f.resource, 'units', round(v_units, 2), 'auto', p_auto, 'energy', p_energy);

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
$function$;

CREATE OR REPLACE FUNCTION public.work(p_energy integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if (select auth.uid()) is null then
    raise exception 'giriş gerekli';
  end if;
  return private.do_work((select auth.uid()), p_energy, false);
end;
$function$;

CREATE OR REPLACE FUNCTION public.away_report()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_since timestamptz;
  v_state bigint;
  v_role text;
  v_duties jsonb := '[]'::jsonb;
  v_n integer;
  v_army record;
  v_war record;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select seen_at, role into v_since, v_role from public.players where id = v_uid for update;
  if not found then
    return jsonb_build_object('show', false);
  end if;
  update public.players set seen_at = now() where id = v_uid;

  if now() - v_since < make_interval(secs => coalesce(private.cfg('away_report_min_sec'), 1200)::integer) then
    return jsonb_build_object('show', false);
  end if;

  -- Bekleyen işleri sonuçlandır ki rapor güncel olsun.
  v_state := private.citizen_state(v_uid);
  perform private.complete_perk(v_uid);
  perform private.resolve_wars();
  if v_state is not null then
    perform private.run_elections(v_state);
    perform private.run_laws(v_state);
  end if;

  -- Yetkiye göre bilmesi gerekenler
  if v_state is not null and private.can_legislate(v_uid, v_state) then
    select count(*) into v_n from public.laws l
      where l.state_id = v_state and l.status = 'voting'
        and not exists (select 1 from public.law_votes lv where lv.law_id = l.id and lv.voter_id = v_uid);
    if v_n > 0 then
      v_duties := v_duties || jsonb_build_object('kind', 'laws_to_vote', 'n', v_n, 'route', '/siyaset');
    end if;
    v_duties := v_duties || jsonb_build_object('kind', 'state_budget', 'route', '/siyaset',
      'gold', coalesce((select amount from public.state_budget where state_id = v_state and item = 'gold'), 0),
      'money', coalesce((select amount from public.state_budget where state_id = v_state and item = 'money'), 0));
  end if;

  if v_state is not null then
    select count(*) into v_n from public.elections e
      where e.state_id = v_state and e.finished_at is null and e.ends_at > now()
        and not exists (select 1 from public.election_votes ev where ev.election_id = e.id and ev.voter_id = v_uid);
    if v_n > 0 then
      v_duties := v_duties || jsonb_build_object('kind', 'elections_to_vote', 'n', v_n, 'route', '/siyaset');
    end if;
    select count(*) into v_n from public.wars w
      where w.finished_at is null and w.kind <> 'training'
        and (w.defender_state_id = v_state or w.attacker_state_id = v_state);
    if v_n > 0 then
      v_duties := v_duties || jsonb_build_object('kind', 'state_wars', 'n', v_n, 'route', '/savas');
    end if;
  end if;

  select ar.id, ar.name, ar.commander_id, ar.target_war_id, ar.target_side into v_army
    from public.army_members m join public.armies ar on ar.id = m.army_id where m.player_id = v_uid;
  if found then
    select w2.id, r.name as region, w2.kind into v_war
      from public.wars w2 left join public.regions r on r.id = w2.region_id
      where w2.id = v_army.target_war_id and w2.finished_at is null;
    if v_war.id is not null then
      v_duties := v_duties || jsonb_build_object('kind', 'army_order', 'army', v_army.name, 'region', v_war.region,
        'war', v_war.kind, 'side', v_army.target_side, 'route', '/savas');
    elsif v_army.commander_id = v_uid and exists (select 1 from public.wars where finished_at is null and kind <> 'training') then
      v_duties := v_duties || jsonb_build_object('kind', 'army_no_order', 'army', v_army.name, 'route', '/savas');
    end if;
  end if;

  if v_role in ('moderator', 'admin') then
    select count(*) into v_n from public.chat_reports where resolved_at is null;
    if v_n > 0 then
      v_duties := v_duties || jsonb_build_object('kind', 'reports', 'n', v_n, 'route', '/yonetim');
    end if;
  end if;

  return jsonb_build_object(
    'show', true,
    'since', v_since,
    'earnings', coalesce((
      select jsonb_agg(jsonb_build_object('reason', g.reason, 'item', g.currency, 'amount', g.total) order by g.reason, g.currency)
      from (
        select case when l.reason = 'work_wage' then 'auto_work' else l.reason end as reason, l.currency, sum(l.amount) as total
        from public.ledger l
        where l.player_id = v_uid and l.created_at > v_since
          and ((l.amount > 0 and l.reason in ('factory_output', 'market_sell', 'market_buy', 'market_refund', 'state_transfer'))
               or (l.reason = 'work_wage' and l.ref->>'auto' = 'true')
               or l.reason like 'admin:%')
        group by 1, l.currency
        having sum(l.amount) <> 0
      ) g), '[]'::jsonb),
    'events', coalesce((
      select jsonb_agg(jsonb_build_object('kind', e.kind, 'params', e.params, 'at', e.created_at) order by e.created_at desc)
      from public.player_events e where e.player_id = v_uid and e.created_at > v_since), '[]'::jsonb),
    'laws', coalesce((
      select jsonb_agg(jsonb_build_object('title', l.title, 'status', l.status) order by l.finished_at desc)
      from public.laws l where v_state is not null and l.state_id = v_state and l.finished_at > v_since), '[]'::jsonb),
    'duties', v_duties,
    'auto_energy', coalesce((select sum((l.ref->>'energy')::integer) from public.ledger l
      where l.player_id = v_uid and l.created_at > v_since and l.reason = 'work_wage' and l.ref->>'auto' = 'true'), 0),
    'headlines', private.headlines(greatest(v_since, now() - interval '3 days'), 15)
  );
end;
$function$;

-- Premium satın al: süre varsa üstüne eklenir.
create or replace function public.buy_premium(p_days integer)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_cost numeric;
  v_until timestamptz;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if p_days = 7 then
    v_cost := private.cfg('premium_gold_7d');
  elsif p_days = 30 then
    v_cost := private.cfg('premium_gold_30d');
  else
    raise exception 'geçersiz süre' using errcode = 'P0001';
  end if;
  perform 1 from public.players where id = v_uid for update;
  perform private.change_balance(v_uid, 'gold', -v_cost, 'premium', jsonb_build_object('days', p_days));
  update public.players
    set premium_until = greatest(coalesce(premium_until, now()), now()) + make_interval(days => p_days)
    where id = v_uid
    returning premium_until into v_until;
  return v_until;
end;
$$;

create or replace function public.set_auto_work(p_on boolean)
returns boolean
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
  if p_on then
    if not private.is_premium(p) then
      raise exception 'otomatik çalışma premium özelliğidir' using errcode = 'P0001';
    end if;
    if p.factory_id is null then
      raise exception 'bir fabrikada çalışmıyorsun' using errcode = 'P0001';
    end if;
  end if;
  update public.players set auto_work = coalesce(p_on, false) where id = v_uid;
  return coalesce(p_on, false);
end;
$$;

-- Zamanlayıcı her 30 dakikada bir çağırır: premium ve otomatik çalışması açık oyuncuların enerjisini harcar.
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
        v_done := v_done + 1;
      end if;
    exception when others then
      -- Fabrika başka ilde, kaynak tükendi vb.: bu tur atlanır
      null;
    end;
  end loop;
  return v_done;
end;
$$;

revoke all on function private.do_work(uuid, integer, boolean), private.run_auto_work() from public, anon, authenticated;
revoke all on function public.buy_premium(integer), public.set_auto_work(boolean) from public, anon;
grant execute on function public.buy_premium(integer), public.set_auto_work(boolean) to authenticated;
