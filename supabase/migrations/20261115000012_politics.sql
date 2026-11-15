-- =====================================================================
-- Siyaset: ikamet, partiler, seçimler, meclis ve kanunlar
--   Vatandaşlık: oyuncu ikamet ettiği ilin (home_region) devletinin vatandaşıdır.
--   Partiler tek devlette faaliyet gösterir; üyeler o devletin vatandaşıdır.
--   Meclis seçimi: vatandaşlar partilere oy verir; parliament_seats sandalye en büyük
--     artık yöntemiyle dağıtılır; sandalyeler partide önce başkana, sonra en eski üyelere.
--   Başkanlık seçimi: vatandaşlar aday olur ve oy verir; kazanan devlet başkanıdır (leader_id).
--   Seçimler kendiliğinden açılır: önceki aynı tür seçim bittikten *_cycle_sec sonra,
--     election_vote_sec boyunca oy toplanır.
--   Kanun: milletvekili ya da başkan önerir; oy hakkı milletvekilleri ve başkanın.
--     law_vote_sec sonunda evet > hayır ise kabul; oy hakkı olanların yarısından fazlası
--     evet derse hemen kabul, yarısı ya da fazlası hayır derse hemen ret.
--   Kanun türleri: war (savaş ilanı), tax (çalışma vergisi), build (il endeksi +1),
--     develop (il kaynak endeksi +1), transfer (bütçeden oyuncuya aktarım).
-- =====================================================================

alter table public.players add column residence_changed_at timestamptz;
alter table public.states add column work_tax_pct smallint not null default 10 check (work_tax_pct between 0 and 50);
alter table public.resources add column reserve_base numeric not null default 0;
update public.resources set reserve_base = case key when 'gold' then 400 when 'oil' then 25000 when 'ore' then 30000
  when 'uranium' then 4000 when 'diamonds' then 800 else 0 end;

-- Savaş artık kanunla ilan edilir
create or replace function public.declare_war(p_region bigint)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
begin
  raise exception 'savaş meclis kanunuyla ilan edilir' using errcode = 'P0001';
end;
$$;

create table public.parties (
  id bigint generated always as identity primary key,
  name text not null check (char_length(name) between 3 and 30),
  name_lower text generated always as (lower(name)) stored unique,
  state_id bigint not null references public.states (id) on delete cascade,
  leader_id uuid references public.players (id) on delete set null,
  color text not null default '#FFC83D',
  description text check (char_length(description) <= 140),
  created_at timestamptz not null default now()
);
create index parties_state_idx on public.parties (state_id);
create index parties_leader_idx on public.parties (leader_id);

create table public.party_members (
  player_id uuid primary key references public.players (id) on delete cascade,
  party_id bigint not null references public.parties (id) on delete cascade,
  joined_at timestamptz not null default now()
);
create index party_members_party_idx on public.party_members (party_id, joined_at);

create table public.elections (
  id bigint generated always as identity primary key,
  state_id bigint not null references public.states (id) on delete cascade,
  kind text not null check (kind in ('parliament', 'president')),
  started_at timestamptz not null default now(),
  ends_at timestamptz not null,
  finished_at timestamptz,
  result jsonb
);
create index elections_state_idx on public.elections (state_id, kind, finished_at);
create unique index elections_one_open on public.elections (state_id, kind) where finished_at is null;

create table public.election_candidates (
  election_id bigint not null references public.elections (id) on delete cascade,
  player_id uuid not null references public.players (id) on delete cascade,
  registered_at timestamptz not null default now(),
  primary key (election_id, player_id)
);
create index election_candidates_player_idx on public.election_candidates (player_id);

create table public.election_votes (
  election_id bigint not null references public.elections (id) on delete cascade,
  voter_id uuid not null references public.players (id) on delete cascade,
  party_id bigint references public.parties (id) on delete set null,
  candidate_id uuid references public.players (id) on delete set null,
  voted_at timestamptz not null default now(),
  primary key (election_id, voter_id)
);
create index election_votes_voter_idx on public.election_votes (voter_id);
create index election_votes_party_idx on public.election_votes (party_id);
create index election_votes_candidate_idx on public.election_votes (candidate_id);

create table public.parliament_seats (
  state_id bigint not null references public.states (id) on delete cascade,
  player_id uuid not null references public.players (id) on delete cascade,
  party_id bigint references public.parties (id) on delete set null,
  primary key (state_id, player_id)
);
create unique index parliament_seats_player_idx on public.parliament_seats (player_id);
create index parliament_seats_party_idx on public.parliament_seats (party_id);

create table public.laws (
  id bigint generated always as identity primary key,
  state_id bigint not null references public.states (id) on delete cascade,
  kind text not null check (kind in ('war', 'tax', 'build', 'develop', 'transfer')),
  params jsonb not null default '{}'::jsonb,
  title text not null,
  proposed_by uuid references public.players (id) on delete set null,
  created_at timestamptz not null default now(),
  ends_at timestamptz not null,
  yes integer not null default 0,
  no integer not null default 0,
  status text not null default 'voting' check (status in ('voting', 'passed', 'rejected', 'failed')),
  note text,
  finished_at timestamptz
);
create index laws_state_idx on public.laws (state_id, status, created_at desc);
create index laws_proposer_idx on public.laws (proposed_by);

create table public.law_votes (
  law_id bigint not null references public.laws (id) on delete cascade,
  voter_id uuid not null references public.players (id) on delete cascade,
  yes boolean not null,
  primary key (law_id, voter_id)
);
create index law_votes_voter_idx on public.law_votes (voter_id);

alter table public.parties enable row level security;
alter table public.party_members enable row level security;
alter table public.elections enable row level security;
alter table public.election_candidates enable row level security;
alter table public.election_votes enable row level security;
alter table public.parliament_seats enable row level security;
alter table public.laws enable row level security;
alter table public.law_votes enable row level security;
create policy parties_read on public.parties for select to authenticated using (true);
create policy party_members_read on public.party_members for select to authenticated using (true);
create policy elections_read on public.elections for select to authenticated using (true);
create policy election_candidates_read on public.election_candidates for select to authenticated using (true);
-- Oy gizli: oyuncu yalnız kendi oyunu görür
create policy election_votes_read_own on public.election_votes for select to authenticated using ((select auth.uid()) = voter_id);
create policy parliament_seats_read on public.parliament_seats for select to authenticated using (true);
create policy laws_read on public.laws for select to authenticated using (true);
create policy law_votes_read on public.law_votes for select to authenticated using (true);
revoke insert, update, delete on public.parties, public.party_members, public.elections, public.election_candidates,
  public.election_votes, public.parliament_seats, public.laws, public.law_votes from anon, authenticated;
revoke all on public.parties, public.party_members, public.elections, public.election_candidates,
  public.election_votes, public.parliament_seats, public.laws, public.law_votes from anon;

-- ---------------------------------------------------------------------
-- Yardımcılar
-- ---------------------------------------------------------------------
create or replace function private.citizen_state(p_player uuid)
returns bigint
language sql
stable
security definer
set search_path = ''
as $$
  select g.state_id from public.players p join public.regions g on g.id = p.home_region_id where p.id = p_player;
$$;

-- Oyuncu başka devlete geçtiyse eski devletteki partisini ve sandalyesini bırakır.
create or replace function private.clean_citizenship(p_player uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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
end;
$$;

-- Başkan ayrılırsa en eski üye başkan olur; kimse kalmazsa parti kapanır.
create or replace function private.party_after_leave(p_party bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from public.party_members where party_id = p_party) then
    delete from public.parties where id = p_party;
  elsif not exists (select 1 from public.parties pa join public.party_members m on m.player_id = pa.leader_id
                    where pa.id = p_party and m.party_id = p_party) then
    update public.parties set leader_id = (select player_id from public.party_members where party_id = p_party
                                           order by joined_at limit 1)
      where id = p_party;
  end if;
end;
$$;

-- Bir devletin seçimlerini sonuçlandırır ve zamanı gelenleri açar.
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
        delete from _alloc;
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

  -- Zamanı gelen yeni seçimleri aç
  foreach v_kind in array array['parliament', 'president'] loop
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

-- Kabul edilen kanunu uygular. Hata olursa kanun 'failed' olur, sebebi not düşülür.
create or replace function private.apply_law(p_law bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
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
      update public.state_budget set amount = amount - v_cost_gold
        where state_id = l.state_id and item = 'gold' and amount >= v_cost_gold;
      if not found then raise exception 'bütçede yeterli altın yok (% gerekli)', v_cost_gold; end if;
      update public.state_budget set amount = amount - v_cost_ore
        where state_id = l.state_id and item = 'ore' and amount >= v_cost_ore;
      if not found then raise exception 'bütçede yeterli cevher yok (% gerekli)', v_cost_ore; end if;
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
      update public.state_budget set amount = amount - v_cost_gold
        where state_id = l.state_id and item = 'gold' and amount >= v_cost_gold;
      if not found then raise exception 'bütçede yeterli altın yok (% gerekli)', v_cost_gold; end if;
      update public.region_resources rr set idx = v_level,
        reserve_max = v_level * (select reserve_base from public.resources where key = v_res)
        where rr.region_id = g.id and rr.resource = v_res;
      -- Kaynak yeni bulunduysa devlet fabrikası açılır
      insert into public.factories (owner_id, region_id, resource, name, level, wage_pct)
        select null, g.id, v_res, g.name || ' ' || r.name || ' Tesisi', 1, private.cfg('state_factory_wage_pct')::smallint
        from public.resources r where r.key = v_res
          and not exists (select 1 from public.factories f where f.region_id = g.id and f.resource = v_res and f.owner_id is null);

    elsif l.kind = 'transfer' then
      v_target := (l.params->>'player_id')::uuid;
      v_amount := (l.params->>'amount')::numeric;
      v_item := l.params->>'item';
      update public.state_budget set amount = amount - v_amount
        where state_id = l.state_id and item = v_item and amount >= v_amount;
      if not found then raise exception 'bütçede yeterli % yok', v_item; end if;
      perform private.change_item(v_target, v_item, v_amount, 'state_transfer', jsonb_build_object('law', l.id));
    end if;
    update public.laws set status = 'passed', finished_at = now() where id = l.id;
  exception when others then
    update public.laws set status = 'failed', finished_at = now(), note = sqlerrm where id = l.id;
  end;
end;
$$;

-- Oy sayısına bakar: süre dolduysa ya da çoğunluk kesinleştiyse kanunu bitirir.
create or replace function private.settle_law(p_law bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  l public.laws;
  v_voters integer;
begin
  select * into l from public.laws where id = p_law;
  if l.status <> 'voting' then
    return;
  end if;
  v_voters := (select count(*) from public.parliament_seats where state_id = l.state_id)
            + case when exists (select 1 from public.states s where s.id = l.state_id and s.leader_id is not null
                                and not exists (select 1 from public.parliament_seats ps where ps.player_id = s.leader_id))
                   then 1 else 0 end;
  if l.yes * 2 > v_voters or (l.ends_at <= now() and l.yes > l.no) then
    perform private.apply_law(l.id);
  elsif (v_voters > 0 and l.no * 2 >= v_voters) or l.ends_at <= now() then
    update public.laws set status = 'rejected', finished_at = now() where id = l.id;
  end if;
end;
$$;

create or replace function private.run_laws(p_state bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id bigint;
begin
  for v_id in select id from public.laws where state_id = p_state and status = 'voting' and ends_at <= now() loop
    perform private.settle_law(v_id);
  end loop;
end;
$$;

-- Oyuncunun kanun önerme ve oylama hakkı: o devletin milletvekili ya da başkanı.
create or replace function private.can_legislate(p_player uuid, p_state bigint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (select 1 from public.parliament_seats where player_id = p_player and state_id = p_state)
      or exists (select 1 from public.states where id = p_state and leader_id = p_player);
$$;

revoke all on function private.citizen_state(uuid), private.clean_citizenship(uuid), private.party_after_leave(bigint),
  private.run_elections(bigint), private.apply_law(bigint), private.settle_law(bigint), private.run_laws(bigint),
  private.can_legislate(uuid, bigint) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- Oyun fonksiyonları
-- ---------------------------------------------------------------------

-- Bulunduğun ile ikamet eder (vatandaşlık o ilin devletine geçer).
create or replace function public.change_residence()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  v_new_state bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.assert_not_traveling(v_uid);
  select * into p from public.players where id = v_uid for update;
  if p.home_region_id = p.region_id then
    raise exception 'zaten burada ikamet ediyorsun' using errcode = 'P0001';
  end if;
  if p.residence_changed_at is not null
     and p.residence_changed_at + make_interval(secs => private.cfg('residence_cooldown_sec')) > now() then
    raise exception 'ikamet en erken % değişebilir',
      to_char((p.residence_changed_at + make_interval(secs => private.cfg('residence_cooldown_sec'))) at time zone 'Europe/Istanbul', 'DD.MM HH24:MI')
      using errcode = 'P0001';
  end if;
  select state_id into v_new_state from public.regions where id = p.region_id;
  update public.players set home_region_id = region_id, residence_changed_at = now() where id = v_uid;
  -- Başka devlete geçen başkan görevini bırakır
  update public.states set leader_id = null where leader_id = v_uid and id is distinct from v_new_state;
  perform private.clean_citizenship(v_uid);
end;
$$;

create or replace function public.create_party(p_name text, p_color text default null, p_description text default null)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_state bigint;
  v_name text := trim(p_name);
  v_id bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform 1 from public.players where id = v_uid for update;
  perform private.clean_citizenship(v_uid);
  v_state := private.citizen_state(v_uid);
  if v_state is null then
    raise exception 'devletsiz ilde parti kurulamaz' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.party_members where player_id = v_uid) then
    raise exception 'önce partinden ayrıl' using errcode = 'P0001';
  end if;
  if char_length(v_name) not between 3 and 30 then
    raise exception 'parti adı 3-30 karakter olmalı' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.parties where name_lower = lower(v_name)) then
    raise exception 'bu ad alınmış' using errcode = 'P0001';
  end if;
  perform private.change_balance(v_uid, 'gold', -private.cfg('party_create_gold'), 'party_create', jsonb_build_object('name', v_name));
  insert into public.parties (name, state_id, leader_id, color, description)
    values (v_name, v_state, v_uid,
            case when p_color ~ '^#[0-9A-Fa-f]{6}$' then p_color else '#FFC83D' end,
            nullif(trim(coalesce(p_description, '')), ''))
    returning id into v_id;
  insert into public.party_members (player_id, party_id) values (v_uid, v_id);
  return v_id;
end;
$$;

create or replace function public.join_party(p_party bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.clean_citizenship(v_uid);
  if exists (select 1 from public.party_members where player_id = v_uid) then
    raise exception 'önce partinden ayrıl' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.parties where id = p_party and state_id = private.citizen_state(v_uid)) then
    raise exception 'yalnız vatandaşı olduğun devletin partisine katılabilirsin' using errcode = 'P0001';
  end if;
  insert into public.party_members (player_id, party_id) values (v_uid, p_party);
end;
$$;

create or replace function public.leave_party()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_party bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  delete from public.party_members where player_id = v_uid returning party_id into v_party;
  if v_party is null then
    raise exception 'bir partide değilsin' using errcode = 'P0001';
  end if;
  -- Partiden ayrılan milletvekili sandalyesini kaybeder
  delete from public.parliament_seats where player_id = v_uid;
  perform private.party_after_leave(v_party);
end;
$$;

create or replace function public.register_candidate(p_election bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  e public.elections;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into e from public.elections where id = p_election;
  if not found or e.finished_at is not null or e.ends_at <= now() or e.kind <> 'president' then
    raise exception 'bu seçime aday olunamaz' using errcode = 'P0001';
  end if;
  if private.citizen_state(v_uid) is distinct from e.state_id then
    raise exception 'yalnız vatandaşlar aday olabilir' using errcode = 'P0001';
  end if;
  insert into public.election_candidates (election_id, player_id) values (e.id, v_uid)
    on conflict do nothing;
end;
$$;

-- Oy verir: meclis seçiminde parti, başkanlıkta aday. Oy değiştirilemez.
create or replace function public.vote_election(p_election bigint, p_party bigint default null, p_candidate uuid default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  e public.elections;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into e from public.elections where id = p_election;
  if not found or e.finished_at is not null or e.ends_at <= now() then
    raise exception 'seçim bitti' using errcode = 'P0001';
  end if;
  if private.citizen_state(v_uid) is distinct from e.state_id then
    raise exception 'yalnız vatandaşlar oy verebilir' using errcode = 'P0001';
  end if;
  if e.kind = 'parliament' then
    if not exists (select 1 from public.parties where id = p_party and state_id = e.state_id) then
      raise exception 'parti seç' using errcode = 'P0001';
    end if;
  elsif not exists (select 1 from public.election_candidates where election_id = e.id and player_id = p_candidate) then
    raise exception 'aday seç' using errcode = 'P0001';
  end if;
  insert into public.election_votes (election_id, voter_id, party_id, candidate_id)
    values (e.id, v_uid, case when e.kind = 'parliament' then p_party end, case when e.kind = 'president' then p_candidate end);
exception when unique_violation then
  raise exception 'bu seçimde oyunu kullandın' using errcode = 'P0001';
end;
$$;

-- Kanun önerir. p_params türüne göre: war {region_id}, tax {pct}, build {region_id, index},
-- develop {region_id, resource}, transfer {nickname, item, amount}.
create or replace function public.propose_law(p_kind text, p_params jsonb)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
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
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.clean_citizenship(v_uid);
  v_state := private.citizen_state(v_uid);
  if v_state is null or not private.can_legislate(v_uid, v_state) then
    raise exception 'kanunu milletvekilleri ve başkan önerir' using errcode = 'P0001';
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
  elsif p_kind = 'transfer' then
    select id into v_target from public.players where nickname_lower = lower(trim(v_params->>'nickname'));
    v_amount := round((v_params->>'amount')::numeric, 2);
    if v_target is null then
      raise exception 'oyuncu bulunamadı' using errcode = 'P0001';
    end if;
    if v_amount is null or v_amount <= 0 then
      raise exception 'miktar geçersiz' using errcode = 'P0001';
    end if;
    if not exists (select 1 from public.resources where key = v_params->>'item') and v_params->>'item' is distinct from 'money' then
      raise exception 'aktarılacak şeyi seç' using errcode = 'P0001';
    end if;
    v_params := jsonb_build_object('player_id', v_target, 'item', v_params->>'item', 'amount', v_amount);
    v_title := (select nickname from public.players where id = v_target) || ' oyuncusuna ' || v_amount || ' '
               || coalesce((select name from public.resources where key = v_params->>'item'), 'para') || ' aktarımı';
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
$$;

create or replace function public.vote_law(p_law bigint, p_yes boolean)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  l public.laws;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into l from public.laws where id = p_law for update;
  if not found or l.status <> 'voting' or l.ends_at <= now() then
    raise exception 'oylama bitti' using errcode = 'P0001';
  end if;
  perform private.clean_citizenship(v_uid);
  if not private.can_legislate(v_uid, l.state_id) then
    raise exception 'oy hakkı milletvekilleri ve başkanın' using errcode = 'P0001';
  end if;
  begin
    insert into public.law_votes (law_id, voter_id, yes) values (l.id, v_uid, p_yes);
  exception when unique_violation then
    raise exception 'bu kanuna oy verdin' using errcode = 'P0001';
  end;
  update public.laws set yes = yes + case when p_yes then 1 else 0 end, no = no + case when p_yes then 0 else 1 end
    where id = l.id;
  perform private.settle_law(l.id);
  return (select status from public.laws where id = l.id);
end;
$$;

-- Siyaset ekranının tüm verisi.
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
      'budget', coalesce((select jsonb_object_agg(item, amount) from public.state_budget where state_id = s.id), '{}'::jsonb)) end,
    'can_legislate', v_state is not null and private.can_legislate(v_uid, v_state),
    'seats_total', private.cfg('parliament_seats'),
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

create or replace function public.work(p_energy integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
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
  v_ref := jsonb_build_object('factory', f.id, 'resource', f.resource, 'units', round(v_units, 2));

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
$$;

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
        'region', g.name, 'workers', (select count(*) from public.players w where w.factory_id = f.id)) order by f.id)
      from public.factories f join public.regions g on g.id = f.region_id
      where f.owner_id = v_uid), '[]'::jsonb)
  );
end;
$$;

revoke all on function public.change_residence(), public.create_party(text, text, text), public.join_party(bigint),
  public.leave_party(), public.register_candidate(bigint), public.vote_election(bigint, bigint, uuid),
  public.propose_law(text, jsonb), public.vote_law(bigint, boolean), public.politics_overview() from public, anon;
grant execute on function public.change_residence(), public.create_party(text, text, text), public.join_party(bigint),
  public.leave_party(), public.register_candidate(bigint), public.vote_election(bigint, bigint, uuid),
  public.propose_law(text, jsonb), public.vote_law(bigint, boolean), public.politics_overview() to authenticated;
grant select (home_region_id) on public.players to authenticated;

insert into public.game_config (key, value, note) values
  ('party_create_gold', 20, 'parti kurma bedeli (altın)'),
  ('parliament_seats', 15, 'meclis sandalye sayısı'),
  ('election_vote_sec', 3600, 'seçimde oy verme süresi — TEST: 1 saat'),
  ('parliament_cycle_sec', 86400, 'meclis seçimleri arası — TEST: 1 gün, yayında 7 gün'),
  ('president_cycle_sec', 172800, 'başkanlık seçimleri arası — TEST: 2 gün, yayında 14 gün'),
  ('law_vote_sec', 43200, 'kanun oylama süresi (12 saat)'),
  ('law_max_open', 10, 'devlet başına aynı anda oylanan kanun'),
  ('residence_cooldown_sec', 86400, 'ikamet değiştirme bekleme süresi'),
  ('build_gold_per_level', 5, 'bina: yeni seviye × bu kadar altın (devlet bütçesi)'),
  ('build_ore_per_level', 500, 'bina: yeni seviye × bu kadar cevher (devlet bütçesi)'),
  ('develop_gold_per_level', 10, 'kaynak araştırması: yeni endeks × bu kadar altın')
on conflict (key) do update set value = excluded.value, note = excluded.note;
