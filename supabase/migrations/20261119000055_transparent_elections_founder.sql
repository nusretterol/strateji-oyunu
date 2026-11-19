-- 1) Türkiye'de seçimler şeffaf: açık seçimde her parti ve adayın aldığı oy canlı görünür, seçmen sayısı ve katılım
--    gösterilir. Kimin kime oy verdiği gizli kalır (election_votes yalnız kendi oyunu okur).
-- 2) Kurucu: "nusret" Yeni Yol Partisi'nin genel başkanı ve Türkiye'nin lideri (beta düzeni).

create or replace function public.politics_overview()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  v_state bigint;
  s public.states;
  v_party bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.resolve_wars();
  perform private.clean_citizenship(v_uid);
  select * into p from public.players where id = v_uid;
  v_state := private.citizen_state(v_uid);
  perform private.run_elections(v_state);
  perform private.run_laws(v_state);
  select * into s from public.states where id = v_state;
  select party_id into v_party from public.party_members where player_id = v_uid;

  return jsonb_build_object(
    'residence', (select jsonb_build_object('id', g.id, 'name', g.name) from public.regions g where g.id = p.home_region_id),
    'location', (select jsonb_build_object('id', g.id, 'name', g.name, 'state', st.name)
                 from public.regions g left join public.states st on st.id = g.state_id where g.id = p.region_id),
    'residence_next', case when p.residence_changed_at is null then null
                           else p.residence_changed_at + make_interval(secs => private.cfg('residence_cooldown_sec')) end,
    'state', case when s.id is null then null else jsonb_build_object(
      'id', s.id, 'name', s.name, 'color', s.color, 'tax_pct', s.work_tax_pct,
      'president', (select nickname from public.players where id = s.leader_id),
      'is_president', s.leader_id = v_uid,
      'capital', (select name from public.regions where id = s.capital_region_id),
      'regions', (select count(*) from public.regions where state_id = s.id),
      'citizens', (select count(*) from public.players pl join public.regions g on g.id = pl.home_region_id where g.state_id = s.id),
      'budget', coalesce((select jsonb_object_agg(item, amount) from public.state_budget where state_id = s.id), '{}'::jsonb),
      'market_tax_pct', s.market_tax_pct, 'borders_open', s.borders_open, 'travel_fee', s.travel_fee,
      'parliament_seats', private.state_seats(s.id), 'capital_id', s.capital_region_id,
      'capital_move_at', case when s.capital_moved_at is null then null else s.capital_moved_at + interval '5 days' end) end,
    'can_legislate', v_state is not null and private.can_legislate(v_uid, v_state),
    'seats_total', private.state_seats(s.id),
    'parliament', coalesce((
      select jsonb_agg(jsonb_build_object('party', coalesce(pa.name, 'Bağımsız'), 'color', coalesce(pa.color, '#ABA6D6'),
                                          'deputies', x.deputies, 'seats', x.seats) order by x.seats desc)
      from (select ps.party_id, count(*) as seats, jsonb_agg(pl.nickname order by pl.nickname) as deputies
            from public.parliament_seats ps join public.players pl on pl.id = ps.player_id
            where ps.state_id = v_state group by ps.party_id) x
      left join public.parties pa on pa.id = x.party_id), '[]'::jsonb),
    'parties', coalesce((
      select jsonb_agg(jsonb_build_object('id', pa.id, 'name', pa.name, 'color', pa.color, 'description', pa.description,
        'leader', (select nickname from public.players where id = pa.leader_id),
        'members', (select count(*) from public.party_members m where m.party_id = pa.id),
        'seats', (select count(*) from public.parliament_seats ps where ps.party_id = pa.id)) order by pa.created_at)
      from public.parties pa where pa.state_id = v_state), '[]'::jsonb),
    'my_party', case when v_party is null then null else (
      select jsonb_build_object('id', pa.id, 'name', pa.name, 'is_leader', pa.leader_id = v_uid,
        'members', coalesce((select jsonb_agg(jsonb_build_object('nickname', pl.nickname, 'level', pl.level,
                                 'leader', pl.id = pa.leader_id,
                                 'deputy', exists (select 1 from public.parliament_seats ps where ps.player_id = pl.id))
                               order by m.joined_at)
                             from public.party_members m join public.players pl on pl.id = m.player_id
                             where m.party_id = pa.id), '[]'::jsonb))
      from public.parties pa where pa.id = v_party) end,
    'party_create_gold', private.cfg('party_create_gold'),
    'elections', coalesce((
      select jsonb_agg(jsonb_build_object('id', e.id, 'kind', e.kind, 'ends_at', e.ends_at,
        'my_vote', (select coalesce(v.party_id::text, v.candidate_id::text) from public.election_votes v
                    where v.election_id = e.id and v.voter_id = v_uid),
        'i_am_candidate', exists (select 1 from public.election_candidates c where c.election_id = e.id and c.player_id = v_uid),
        'turnout', (select count(*) from public.election_votes v where v.election_id = e.id),
        -- Şeffaf seçim: oylar canlı sayılır (parti/aday başına toplam); kimin kime oy verdiği gösterilmez
        'eligible', (select count(*) from public.players pl join public.regions g on g.id = pl.home_region_id where g.state_id = e.state_id),
        'tally', (select coalesce(jsonb_object_agg(t.k, t.n), '{}'::jsonb) from (
                    select coalesce(v.party_id::text, v.candidate_id::text) as k, count(*) as n
                    from public.election_votes v where v.election_id = e.id group by 1) t),
        'candidates', coalesce((select jsonb_agg(jsonb_build_object('id', c.player_id, 'nickname', pl.nickname, 'level', pl.level,
                                   'party', (select pa.name from public.party_members m join public.parties pa on pa.id = m.party_id
                                             where m.player_id = c.player_id)) order by c.registered_at)
                                from public.election_candidates c join public.players pl on pl.id = c.player_id
                                where c.election_id = e.id), '[]'::jsonb)) order by e.kind)
      from public.elections e where e.state_id = v_state and e.finished_at is null), '[]'::jsonb),
    'last_results', coalesce((
      select jsonb_agg(jsonb_build_object('kind', e.kind, 'finished_at', e.finished_at, 'result', e.result) order by e.finished_at desc)
      from (select * from public.elections where state_id = v_state and finished_at is not null order by finished_at desc limit 2) e), '[]'::jsonb),
    'laws', coalesce((
      select jsonb_agg(jsonb_build_object('id', l.id, 'kind', l.kind, 'title', l.title, 'status', l.status, 'note', l.note,
        'yes', l.yes, 'no', l.no, 'ends_at', l.ends_at, 'created_at', l.created_at,
        'proposer', (select nickname from public.players where id = l.proposed_by),
        'my_vote', (select yes from public.law_votes lv where lv.law_id = l.id and lv.voter_id = v_uid))
        order by l.status <> 'voting', l.created_at desc)
      from (select * from public.laws where state_id = v_state order by status <> 'voting', created_at desc limit 15) l), '[]'::jsonb),
    'my_regions', coalesce((
      select jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'dev_score', g.dev_score,
        'health', g.health_index, 'education', g.education_index, 'military', g.military_index, 'development', g.development_index,
        'resources', (select jsonb_object_agg(rr.resource, rr.idx) from public.region_resources rr where rr.region_id = g.id))
        order by g.name)
      from public.regions g where g.state_id = v_state), '[]'::jsonb),
    'war_targets', coalesce((
      select jsonb_agg(distinct jsonb_build_object('id', t.id, 'name', t.name, 'state', ts.name))
      from public.region_neighbors k
      join public.regions a on a.id in (k.a, k.b) and a.state_id = v_state
      join public.regions t on t.id = case when k.a = a.id then k.b else k.a end
      left join public.states ts on ts.id = t.state_id
      where t.state_id is distinct from v_state
        and not exists (select 1 from public.wars w where w.region_id = t.id and w.finished_at is null)), '[]'::jsonb),
    'costs', jsonb_build_object('war_gold', private.cfg('war_declare_gold'),
                                'build_gold', private.cfg('build_gold_per_level'), 'build_ore', private.cfg('build_ore_per_level'),
                                'develop_gold', private.cfg('develop_gold_per_level'))
  );
end;
$$;

do $$
declare
  v_me uuid := (select id from public.players where nickname_lower = 'nusret');
  v_party bigint := (select id from public.parties where name_lower = lower('Yeni Yol Partisi'));
begin
  if v_me is null or v_party is null then
    return;
  end if;
  if not exists (select 1 from public.party_members where player_id = v_me) then
    insert into public.party_members (player_id, party_id) values (v_me, v_party);
  end if;
  if exists (select 1 from public.party_members where player_id = v_me and party_id = v_party) then
    update public.parties set leader_id = v_me where id = v_party;
  end if;
  update public.states set leader_id = v_me where id = private.citizen_state(v_me);
end;
$$;
