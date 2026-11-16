-- Ana sayfa özeti: senin cephen, bölgen, pazar fiyatları, son dünya mesajı, sıran ve çevrimiçi sayısı.
create or replace function public.home_overview()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  g public.regions;
  v_state bigint;
  w public.wars;
  v_side text;
  v_reason text;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.resolve_wars();
  select * into p from public.players where id = v_uid;
  if not found then
    return null;
  end if;
  select * into g from public.regions where id = p.region_id;
  v_state := private.citizen_state(v_uid);

  -- Öne çıkan cephe: önce ordu emri, sonra devletinin savaşı (bitişi en yakın), yoksa eğitim savaşı
  select wr.* into w from public.army_members m join public.armies a on a.id = m.army_id
    join public.wars wr on wr.id = a.target_war_id
    where m.player_id = v_uid and wr.finished_at is null;
  if found then
    select a.target_side into v_side from public.army_members m join public.armies a on a.id = m.army_id where m.player_id = v_uid;
    v_reason := 'army';
  else
    select * into w from public.wars
      where finished_at is null and kind <> 'training' and v_state is not null
        and (attacker_state_id = v_state or defender_state_id = v_state)
      order by ends_at nulls last limit 1;
    if found then
      v_side := case when w.attacker_state_id = v_state then 'attacker' else 'defender' end;
      v_reason := 'state';
    else
      select * into w from public.wars where finished_at is null and kind = 'training' limit 1;
      v_side := 'attacker';
      v_reason := 'training';
    end if;
  end if;

  return jsonb_build_object(
    'region', jsonb_build_object(
      'id', g.id, 'name', g.name, 'dev_score', g.dev_score,
      'state', (select s.name from public.states s where s.id = g.state_id),
      'state_color', (select s.color from public.states s where s.id = g.state_id),
      'president', (select pl.nickname from public.states s join public.players pl on pl.id = s.leader_id where s.id = g.state_id),
      'tax_pct', (select s.work_tax_pct from public.states s where s.id = g.state_id),
      'present', (select count(*) from public.players where region_id = g.id),
      'war_here', exists (select 1 from public.wars where region_id = g.id and finished_at is null)),
    'front', case when w.id is null then null else jsonb_build_object(
      'id', w.id, 'kind', w.kind, 'reason', v_reason, 'side', v_side,
      'region', (select name from public.regions where id = w.region_id),
      'attacker', case when w.kind = 'revolution' then 'Devrimciler' else (select name from public.states where id = w.attacker_state_id) end,
      'defender', (select name from public.states where id = w.defender_state_id),
      'attacker_damage', w.attacker_damage, 'defender_damage', w.defender_damage,
      'ends_at', w.ends_at,
      'my_damage', coalesce((select sum(damage) from public.war_damage d where d.war_id = w.id and d.player_id = v_uid), 0)) end,
    'per_10', round(private.damage_per_10(p, null)),
    'market', coalesce((
      select jsonb_agg(jsonb_build_object('item', x.item, 'price', x.price) order by x.sort)
      from (
        select r.key as item, r.sort, (select min(o.price) from public.market_offers o where o.item = r.key and o.side = 'sell') as price
        from public.resources r where r.key in ('gold', 'oil', 'ore', 'uranium', 'tanks')
      ) x), '[]'::jsonb),
    'chat', (select jsonb_build_object('nickname', c.nickname, 'body', c.body, 'at', c.created_at)
             from public.chat_messages c where c.channel = 'world' order by c.id desc limit 1),
    'online', (select count(*) from public.players where seen_at > now() - interval '15 minutes'),
    'ranks', jsonb_build_object(
      'level', (select count(*) + 1 from public.players o where o.level * 1e9 + o.xp > p.level * 1e9 + p.xp),
      'damage', (select count(*) + 1 from (select 1 from public.war_damage d group by d.player_id
                  having sum(d.damage) > private.rank_value(p, 'damage')) t))
  );
end;
$$;

revoke all on function public.home_overview() from public, anon;
grant execute on function public.home_overview() to authenticated;
