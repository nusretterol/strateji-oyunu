-- Fabrika ekonomisi: sahip kendi fabrikasında çalışınca sahip payının yarısı yanar, fabrika kurmak 500.000 para + 10 altın.

insert into public.game_config (key, value, note) values
  ('own_factory_owner_share', 0.5, 'Sahip kendi fabrikasında çalışınca sahip payının kalan oranı')
on conflict (key) do nothing;
update public.game_config set value = 500000 where key = 'factory_build_money';
update public.game_config set value = 10 where key = 'factory_build_gold';

CREATE OR REPLACE FUNCTION private.do_work(p_uid uuid, p_energy integer, p_auto boolean DEFAULT false)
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
  -- Sahip kendi fabrikasında çalışırsa sahip payının bir kısmı yanar: fabrikadan asıl kazanç işçi çalıştırmaktan gelir.
  if f.owner_id = v_uid then
    v_owner_units := floor(v_owner_units * coalesce(private.cfg('own_factory_owner_share'), 0.5) * 100) / 100;
  end if;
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
