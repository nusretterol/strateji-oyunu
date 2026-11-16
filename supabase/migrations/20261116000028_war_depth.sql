-- Savaş derinliği: savunmaya askeri seviye bonusu, savaş sonunda kazanan tarafın en çok vuranlarına altın,
-- savaş geçmişi listesi.

insert into public.game_config (key, value, note) values
  ('defense_bonus_per_military', 0.03, 'Savunan tarafa ilin askeri endeksi başına hasar bonusu'),
  ('war_top_gold_1', 30, 'Savaşı kazanan tarafta en çok vurana altın'),
  ('war_top_gold_2', 20, 'Savaşı kazanan tarafta ikinci en çok vurana altın'),
  ('war_top_gold_3', 10, 'Savaşı kazanan tarafta üçüncü en çok vurana altın')
on conflict (key) do nothing;

CREATE OR REPLACE FUNCTION public.hit_war(p_war bigint, p_side text, p_energy integer, p_weapon text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  v_army bigint;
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
  if not found or w.finished_at is not null or (w.ends_at is not null and w.ends_at <= now()) then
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
  -- Savunan taraf ilin askeri seviyesi kadar bonus alır (kale avantajı)
  if v_side = 'defender' and w.kind <> 'training' then
    v_damage := round(v_damage * (1 + coalesce((select military_index from public.regions where id = w.region_id), 0)
                                      * coalesce(private.cfg('defense_bonus_per_military'), 0.03)));
  end if;
  -- Ordu emrine uyan askere hasar bonusu
  select a.id into v_army
    from public.army_members m join public.armies a on a.id = m.army_id
    where m.player_id = v_uid;
  if v_army is not null and exists (select 1 from public.armies a
                                    where a.id = v_army and a.target_war_id = w.id and a.target_side = v_side) then
    v_damage := round(v_damage * (1 + private.cfg('army_order_bonus')));
  end if;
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

  if v_army is not null then
    update public.armies set total_damage = total_damage + v_damage where id = v_army;
    update public.army_members set damage = damage + v_damage where player_id = v_uid;
  end if;

  return jsonb_build_object('damage', v_damage, 'xp', v_xp, 'gold', v_gold, 'side', v_side);
end;
$function$;

create or replace function private.trg_war_rewards()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  v_gold numeric;
  v_region text;
begin
  if old.finished_at is null and new.finished_at is not null and new.kind <> 'training' and new.winner is not null then
    select name into v_region from public.regions where id = new.region_id;
    for r in
      select d.player_id, d.damage, row_number() over (order by d.damage desc, d.player_id) as rn
      from public.war_damage d where d.war_id = new.id and d.side = new.winner and d.damage > 0
      order by d.damage desc limit 3
    loop
      v_gold := coalesce(private.cfg('war_top_gold_' || r.rn), 0);
      if v_gold > 0 then
        perform private.change_balance(r.player_id, 'gold', v_gold, 'war_reward', jsonb_build_object('war', new.id, 'rank', r.rn));
        perform private.notify(r.player_id, 'war_reward',
          jsonb_build_object('war', new.id, 'region', v_region, 'rank', r.rn, 'gold', v_gold), '/savas');
      end if;
    end loop;
  end if;
  return new;
end;
$$;
create trigger wars_rewards after update of finished_at on public.wars
  for each row execute function private.trg_war_rewards();

create or replace function public.war_history(p_offset integer default 0)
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
  return coalesce((
    select jsonb_agg(x.j order by x.finished_at desc)
    from (
      select w.finished_at, jsonb_build_object(
        'id', w.id, 'kind', w.kind, 'winner', w.winner, 'finished_at', w.finished_at,
        'region', g.name,
        'attacker', case when w.kind = 'revolution' then 'Devrimciler' else sa.name end,
        'defender', sd.name,
        'attacker_damage', w.attacker_damage, 'defender_damage', w.defender_damage,
        'top', (select jsonb_build_object('nickname', p.nickname, 'damage', d.damage, 'side', d.side)
                from public.war_damage d join public.players p on p.id = d.player_id
                where d.war_id = w.id order by d.damage desc limit 1),
        'my_damage', coalesce((select sum(d.damage) from public.war_damage d where d.war_id = w.id and d.player_id = v_uid), 0)
      ) as j
      from public.wars w
      join public.regions g on g.id = w.region_id
      left join public.states sa on sa.id = w.attacker_state_id
      left join public.states sd on sd.id = w.defender_state_id
      where w.finished_at is not null and w.kind <> 'training'
      order by w.finished_at desc
      offset greatest(0, coalesce(p_offset, 0)) limit 30
    ) x), '[]'::jsonb);
end;
$$;

revoke all on function public.war_history(integer) from public, anon;
grant execute on function public.war_history(integer) to authenticated;
