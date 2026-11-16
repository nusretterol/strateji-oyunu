-- Hata düzeltmesi: seçim sonucu meclis koltukları dağıtılırken geçici tablo koşulsuz siliniyordu.
-- Supabase uygulamadan gelen isteklerde WHERE'siz DELETE'i engellediği için ("DELETE requires a WHERE clause"),
-- seçimi biten devletin Siyaset sayfasını ilk açan oyuncu hata alıyordu.
create or replace function private.run_elections(p_state bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  e public.elections;
  v_seats integer := private.cfg('parliament_seats')::integer;
  v_total bigint;
  v_winner uuid;
  v_kind text;
  v_last timestamptz;
  r record;
  v_given integer;
  v_form text;
  v_leader uuid;
begin
  if p_state is null then
    return;
  end if;
  for e in select * from public.elections
           where state_id = p_state and finished_at is null and ends_at <= now()
           for update skip locked
  loop
    if e.kind = 'parliament' then
      select count(*) into v_total from public.election_votes v
        join public.parties pa on pa.id = v.party_id and pa.state_id = p_state
        where v.election_id = e.id;
      if v_total > 0 then
        -- En büyük artık: önce tam kısım, kalan sandalyeler artığı büyük olana
        create temp table if not exists _alloc (party_id bigint, votes bigint, seats integer, rem numeric) on commit drop;
        delete from _alloc where true; -- Supabase koşulsuz silmeyi engeller
        insert into _alloc
          select v.party_id, count(*), floor(count(*) * v_seats::numeric / v_total)::integer,
                 count(*) * v_seats::numeric / v_total - floor(count(*) * v_seats::numeric / v_total)
          from public.election_votes v join public.parties pa on pa.id = v.party_id and pa.state_id = p_state
          where v.election_id = e.id group by v.party_id;
        v_given := (select coalesce(sum(seats), 0) from _alloc);
        update _alloc a set seats = seats + 1
          where a.party_id in (select party_id from _alloc order by rem desc, votes desc, party_id limit greatest(0, v_seats - v_given));
        delete from public.parliament_seats where state_id = p_state;
        for r in select * from _alloc where seats > 0 loop
          insert into public.parliament_seats (state_id, player_id, party_id)
            select p_state, m.player_id, r.party_id
            from public.party_members m
            join public.parties pa on pa.id = m.party_id
            where m.party_id = r.party_id and private.citizen_state(m.player_id) = p_state
              and not exists (select 1 from public.parliament_seats s where s.player_id = m.player_id)
            order by (m.player_id = pa.leader_id) desc, m.joined_at
            limit r.seats;
        end loop;
        update public.elections set finished_at = now(), result = (
          select jsonb_agg(jsonb_build_object('party', pa.name, 'votes', a.votes, 'seats', a.seats) order by a.votes desc)
          from _alloc a join public.parties pa on pa.id = a.party_id) where id = e.id;
        -- Parlamenter sistemde en büyük partinin genel başkanı devletin başına geçer
        perform private.parliament_leader(p_state);
      else
        update public.elections set finished_at = now(), result = '[]'::jsonb where id = e.id;
      end if;
    else
      select c.player_id into v_winner
        from public.election_candidates c
        left join public.election_votes v on v.election_id = c.election_id and v.candidate_id = c.player_id
        where c.election_id = e.id and private.citizen_state(c.player_id) = p_state
        group by c.player_id, c.registered_at
        order by count(v.voter_id) desc, c.registered_at
        limit 1;
      if v_winner is not null then
        update public.states set leader_id = null where leader_id = v_winner and id <> p_state;
        update public.states set leader_id = v_winner where id = p_state;
      end if;
      update public.elections set finished_at = now(), result = (
        select jsonb_agg(jsonb_build_object('candidate', pl.nickname,
                 'votes', (select count(*) from public.election_votes v where v.election_id = e.id and v.candidate_id = c.player_id),
                 'winner', c.player_id = v_winner) order by c.registered_at)
        from public.election_candidates c join public.players pl on pl.id = c.player_id
        where c.election_id = e.id) where id = e.id;
    end if;
  end loop;

  -- Zamanı gelen yeni seçimleri aç (diktatörlükte seçim yok; parlamenter sistemde başkanlık seçimi yok)
  select gov_form, leader_id into v_form, v_leader from public.states where id = p_state;
  if v_form = 'dictatorship' and v_leader is not null then
    return;
  end if;
  foreach v_kind in array case when v_form = 'parliamentary' then array['parliament'] else array['parliament', 'president'] end loop
    if not exists (select 1 from public.elections where state_id = p_state and kind = v_kind and finished_at is null) then
      select max(ends_at) into v_last from public.elections where state_id = p_state and kind = v_kind;
      if v_last is null or v_last + make_interval(secs => private.cfg(v_kind || '_cycle_sec')) <= now() then
        insert into public.elections (state_id, kind, ends_at)
          values (p_state, v_kind, now() + make_interval(secs => private.cfg('election_vote_sec')))
          on conflict do nothing;
      end if;
    end if;
  end loop;
end;
$$;
