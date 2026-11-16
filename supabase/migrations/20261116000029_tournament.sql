-- Haftalık turnuva: hafta pazartesi 00:00'da (Türkiye saati) başlar. Kategoriler: savaş hasarı, çalışma,
-- parti (üyelerin toplam hasarı) ve ordu (askerlerin toplam hasarı). Hafta bitince ödüller dağıtılır.

insert into public.game_config (key, value, note) values
  ('tour_gold_1', 100, 'Turnuva: oyuncu kategorisinde 1.ye altın'),
  ('tour_gold_2', 60, 'Turnuva: oyuncu kategorisinde 2.ye altın'),
  ('tour_gold_3', 30, 'Turnuva: oyuncu kategorisinde 3.ye altın'),
  ('tour_group_gold', 15, 'Turnuva: kazanan parti ve ordunun her üyesine altın')
on conflict (key) do nothing;

create or replace function private.week_tr()
returns date
language sql
stable
set search_path = ''
as $$
  select date_trunc('week', now() at time zone 'Europe/Istanbul')::date;
$$;

create table public.weekly_stats (
  week date not null,
  player_id uuid not null references public.players (id) on delete cascade,
  damage bigint not null default 0,
  work bigint not null default 0,
  primary key (week, player_id)
);
create index weekly_stats_damage_idx on public.weekly_stats (week, damage desc);
create index weekly_stats_work_idx on public.weekly_stats (week, work desc);
alter table public.weekly_stats enable row level security;

create table public.weekly_payouts (
  week date not null,
  category text not null,
  rank smallint not null,
  player_id uuid references public.players (id) on delete set null,
  name text not null,
  value bigint not null,
  gold numeric not null,
  primary key (week, category, rank, name)
);
alter table public.weekly_payouts enable row level security;

-- Savaş hasarı haftalık sayaca işlenir
create or replace function private.trg_weekly_damage()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_delta bigint := new.damage - case when tg_op = 'UPDATE' then old.damage else 0 end;
begin
  if v_delta > 0 then
    insert into public.weekly_stats (week, player_id, damage) values (private.week_tr(), new.player_id, v_delta)
    on conflict (week, player_id) do update set damage = public.weekly_stats.damage + excluded.damage;
  end if;
  return new;
end;
$$;
create trigger war_damage_weekly after insert or update of damage on public.war_damage
  for each row execute function private.trg_weekly_damage();

-- Çalışılan enerji (work_exp artışı) haftalık sayaca işlenir
create or replace function private.trg_weekly_work()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.work_exp > old.work_exp then
    insert into public.weekly_stats (week, player_id, work) values (private.week_tr(), new.id, new.work_exp - old.work_exp)
    on conflict (week, player_id) do update set work = public.weekly_stats.work + excluded.work;
  end if;
  return new;
end;
$$;
create trigger players_weekly_work after update of work_exp on public.players
  for each row execute function private.trg_weekly_work();

-- Haftanın sıralaması (oyuncu kategorileri)
create or replace function private.tour_players(p_week date, p_kind text, p_limit integer)
returns table (rank bigint, player_id uuid, name text, value bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select rank() over (order by case p_kind when 'damage' then w.damage else w.work end desc),
         w.player_id, p.nickname, case p_kind when 'damage' then w.damage else w.work end
  from public.weekly_stats w join public.players p on p.id = w.player_id
  where w.week = p_week and case p_kind when 'damage' then w.damage else w.work end > 0
  order by 1, p.nickname
  limit p_limit;
$$;

-- Haftanın sıralaması (parti ve ordu: üyelerin o haftaki toplam hasarı)
create or replace function private.tour_groups(p_week date, p_kind text, p_limit integer)
returns table (rank bigint, group_id bigint, name text, value bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select rank() over (order by t.total desc), t.id, t.name, t.total
  from (
    select pa.id, pa.name, sum(w.damage)::bigint as total
    from public.parties pa join public.party_members m on m.party_id = pa.id
    join public.weekly_stats w on w.player_id = m.player_id and w.week = p_week
    where p_kind = 'party'
    group by pa.id, pa.name
    union all
    select a.id, a.name, sum(w.damage)::bigint
    from public.armies a join public.army_members m on m.army_id = a.id
    join public.weekly_stats w on w.player_id = m.player_id and w.week = p_week
    where p_kind = 'army'
    group by a.id, a.name
  ) t
  where t.total > 0
  order by 1, t.name
  limit p_limit;
$$;

-- Biten haftanın ödüllerini bir kez dağıtır
create or replace function private.pay_tournament(p_week date)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  m record;
  v_gold numeric;
  v_n integer := 0;
  k text;
begin
  if p_week >= private.week_tr() then
    return 0;
  end if;
  perform pg_advisory_xact_lock(hashtext('tournament:' || p_week));
  if exists (select 1 from public.weekly_payouts where week = p_week) then
    return 0;
  end if;
  foreach k in array array['damage', 'work'] loop
    for r in select * from private.tour_players(p_week, k, 3) loop
      v_gold := coalesce(private.cfg('tour_gold_' || least(r.rank, 3)), 0);
      insert into public.weekly_payouts (week, category, rank, player_id, name, value, gold)
        values (p_week, k, r.rank, r.player_id, r.name, r.value, v_gold) on conflict do nothing;
      if v_gold > 0 then
        perform private.change_balance(r.player_id, 'gold', v_gold, 'tournament', jsonb_build_object('week', p_week, 'category', k, 'rank', r.rank));
        perform private.notify(r.player_id, 'tournament_reward', jsonb_build_object('category', k, 'rank', r.rank, 'gold', v_gold), '/turnuva');
      end if;
      v_n := v_n + 1;
    end loop;
  end loop;
  foreach k in array array['party', 'army'] loop
    for r in select * from private.tour_groups(p_week, k, 1) loop
      v_gold := coalesce(private.cfg('tour_group_gold'), 0);
      insert into public.weekly_payouts (week, category, rank, player_id, name, value, gold)
        values (p_week, k, 1, null, r.name, r.value, v_gold) on conflict do nothing;
      for m in
        select pm.player_id from public.party_members pm where k = 'party' and pm.party_id = r.group_id
        union
        select am.player_id from public.army_members am where k = 'army' and am.army_id = r.group_id
      loop
        if v_gold > 0 then
          perform private.change_balance(m.player_id, 'gold', v_gold, 'tournament', jsonb_build_object('week', p_week, 'category', k, 'rank', 1));
          perform private.notify(m.player_id, 'tournament_reward', jsonb_build_object('category', k, 'rank', 1, 'gold', v_gold, 'group', r.name), '/turnuva');
        end if;
      end loop;
      v_n := v_n + 1;
    end loop;
  end loop;
  -- Hiç kazanan yoksa da hafta kapandı diye işaretlenir
  insert into public.weekly_payouts (week, category, rank, player_id, name, value, gold)
    values (p_week, 'closed', 0, null, '-', 0, 0) on conflict do nothing;
  return v_n;
end;
$$;

create or replace function public.tournament_overview()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_week date := private.week_tr();
  v_army bigint;
  v_party bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.pay_tournament(v_week - 7);
  select army_id into v_army from public.army_members where player_id = v_uid;
  select party_id into v_party from public.party_members where player_id = v_uid;
  return jsonb_build_object(
    'week', v_week,
    'ends_at', ((v_week + 7)::timestamp at time zone 'Europe/Istanbul'),
    'rewards', jsonb_build_object('g1', private.cfg('tour_gold_1'), 'g2', private.cfg('tour_gold_2'),
                                  'g3', private.cfg('tour_gold_3'), 'group', private.cfg('tour_group_gold')),
    'damage', coalesce((select jsonb_agg(jsonb_build_object('rank', x.rank, 'name', x.name, 'value', x.value, 'me', x.player_id = v_uid))
                        from private.tour_players(v_week, 'damage', 10) x), '[]'::jsonb),
    'work', coalesce((select jsonb_agg(jsonb_build_object('rank', x.rank, 'name', x.name, 'value', x.value, 'me', x.player_id = v_uid))
                      from private.tour_players(v_week, 'work', 10) x), '[]'::jsonb),
    'party', coalesce((select jsonb_agg(jsonb_build_object('rank', x.rank, 'name', x.name, 'value', x.value, 'me', x.group_id = v_party))
                       from private.tour_groups(v_week, 'party', 10) x), '[]'::jsonb),
    'army', coalesce((select jsonb_agg(jsonb_build_object('rank', x.rank, 'name', x.name, 'value', x.value, 'me', x.group_id = v_army))
                      from private.tour_groups(v_week, 'army', 10) x), '[]'::jsonb),
    'me', (select jsonb_build_object(
             'damage', coalesce(w.damage, 0), 'work', coalesce(w.work, 0),
             'damage_rank', (select count(*) + 1 from public.weekly_stats o where o.week = v_week and o.damage > coalesce(w.damage, 0)),
             'work_rank', (select count(*) + 1 from public.weekly_stats o where o.week = v_week and o.work > coalesce(w.work, 0)))
           from (select 1) one left join public.weekly_stats w on w.week = v_week and w.player_id = v_uid),
    'last', coalesce((select jsonb_agg(jsonb_build_object('category', p.category, 'rank', p.rank, 'name', p.name, 'value', p.value, 'gold', p.gold)
                                       order by p.category, p.rank)
                      from public.weekly_payouts p where p.week = v_week - 7 and p.category <> 'closed'), '[]'::jsonb)
  );
end;
$$;

revoke all on function private.pay_tournament(date), private.tour_players(date, text, integer), private.tour_groups(date, text, integer) from public, anon, authenticated;
revoke all on function public.tournament_overview() from public, anon;
grant execute on function public.tournament_overview() to authenticated;

-- Pazartesi 00:05 (Türkiye) = pazar 21:05 UTC: biten haftanın ödülleri. pg_cron yoksa (yerel test) atlanır.
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('weekly-tournament', '5 21 * * 0', 'select private.pay_tournament(private.week_tr() - 7)');
  end if;
end $$;
