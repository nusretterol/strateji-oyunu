-- Fethedilen ilin sakinleri eski devletteki görevlerini kaybeder.

CREATE OR REPLACE FUNCTION private.clean_citizenship(p_player uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_state bigint := private.citizen_state(p_player);
  v_party bigint;
begin
  delete from public.party_members m using public.parties pa
    where m.player_id = p_player and pa.id = m.party_id and pa.state_id is distinct from v_state
    returning m.party_id into v_party;
  if v_party is not null then
    perform private.party_after_leave(v_party);
  end if;
  delete from public.parliament_seats where player_id = p_player and state_id is distinct from v_state;
  -- İli fethedilen ya da taşınan başkan, artık vatandaşı olmadığı devleti yönetemez
  update public.states set leader_id = null where leader_id = p_player and id is distinct from v_state;
end;
$function$;

CREATE OR REPLACE FUNCTION private.resolve_wars()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  w public.wars;
  v_count integer := 0;
  v_state bigint;
  v_name text;
  v_n integer;
  v_base text;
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
        select name || ' Cumhuriyeti' into v_base from public.regions where id = w.region_id;
        v_name := v_base;
        v_n := 1;
        while exists (select 1 from public.states where name = v_name) loop
          v_n := v_n + 1;
          v_name := v_base || ' ' || v_n;
        end loop;
        insert into public.states (name, gov_form, capital_region_id, leader_id, color)
          values (v_name, 'presidential', w.region_id,
                  case when exists (select 1 from public.states where leader_id = w.started_by) then null else w.started_by end,
                  (array['#FF8FD0', '#A98BFF', '#FFC83D', '#2EE6A6', '#FF5A6E', '#E0915A', '#7C8BA8'])[1 + w.id % 7])
          returning id into v_state;
        update public.regions set state_id = v_state where id = w.region_id;
      end if;
      -- Başkent el değiştirdiyse eski devlet kalan bir ilini başkent yapar
      -- O ilde ikamet edenler yeni devletin vatandaşı oldu: eski parti, sandalye ve başkanlık düşer
      perform private.clean_citizenship(pl.id) from public.players pl where pl.home_region_id = w.region_id;
      update public.states s
        set capital_region_id = (select r.id from public.regions r where r.state_id = s.id order by r.dev_score desc, r.id limit 1)
        where s.id = w.defender_state_id and s.capital_region_id = w.region_id;
    else
      update public.wars set winner = 'defender', finished_at = now() where id = w.id;
    end if;
  end loop;
  return v_count;
end;
$function$;

CREATE OR REPLACE FUNCTION public.start_revolution()
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
  if p.home_region_id is distinct from p.region_id then
    raise exception 'devrimi yalnız o ilde ikamet edenler başlatabilir' using errcode = 'P0001';
  end if;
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
$function$;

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
    'travel', jsonb_build_object('km', q.km, 'seconds', q.seconds, 'money', q.money)
  );
end;
$function$;
