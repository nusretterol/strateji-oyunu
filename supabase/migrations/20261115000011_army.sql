-- =====================================================================
-- Ordu: oyuncuların kurduğu birlikler
--   Bir oyuncu tek orduda olur. Kurmak army_create_gold altın.
--   Komutan bir savaşı ve tarafı hedef gösterir; emre uyup o tarafa vuran
--   askerin hasarı army_order_bonus kadar artar.
--   Ordunun toplam hasarı ve askerlerin katkısı tutulur (sıralama için).
-- =====================================================================

create table public.armies (
  id bigint generated always as identity primary key,
  name text not null check (char_length(name) between 3 and 24),
  name_lower text generated always as (lower(name)) stored unique,
  commander_id uuid references public.players (id) on delete set null,
  description text check (char_length(description) <= 140),
  target_war_id bigint references public.wars (id) on delete set null,
  target_side text check (target_side in ('attacker', 'defender')),
  total_damage bigint not null default 0,
  created_at timestamptz not null default now()
);
create index armies_commander_idx on public.armies (commander_id);
create index armies_target_war_idx on public.armies (target_war_id);
create index armies_damage_idx on public.armies (total_damage desc);

create table public.army_members (
  player_id uuid primary key references public.players (id) on delete cascade,
  army_id bigint not null references public.armies (id) on delete cascade,
  damage bigint not null default 0,
  joined_at timestamptz not null default now()
);
create index army_members_army_idx on public.army_members (army_id);

alter table public.armies enable row level security;
alter table public.army_members enable row level security;
create policy armies_read on public.armies for select to authenticated using (true);
create policy army_members_read on public.army_members for select to authenticated using (true);
revoke insert, update, delete on public.armies, public.army_members from anon, authenticated;
revoke all on public.armies, public.army_members from anon;

-- Komutan ayrılırsa en çok hasar vermiş asker komutan olur; kimse kalmazsa ordu dağılır.
create or replace function private.army_after_leave(p_army bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not exists (select 1 from public.army_members where army_id = p_army) then
    delete from public.armies where id = p_army;
  elsif not exists (select 1 from public.armies a join public.army_members m on m.player_id = a.commander_id
                    where a.id = p_army and m.army_id = p_army) then
    update public.armies set commander_id = (select player_id from public.army_members where army_id = p_army
                                             order by damage desc, joined_at limit 1)
      where id = p_army;
  end if;
end;
$$;
revoke all on function private.army_after_leave(bigint) from public, anon, authenticated;

create or replace function public.create_army(p_name text, p_description text default null)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_name text := trim(p_name);
  v_id bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform 1 from public.players where id = v_uid for update;
  if exists (select 1 from public.army_members where player_id = v_uid) then
    raise exception 'önce ordundan ayrıl' using errcode = 'P0001';
  end if;
  if char_length(v_name) not between 3 and 24 then
    raise exception 'ordu adı 3-24 karakter olmalı' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.armies where name_lower = lower(v_name)) then
    raise exception 'bu ad alınmış' using errcode = 'P0001';
  end if;
  perform private.change_balance(v_uid, 'gold', -private.cfg('army_create_gold'), 'army_create', jsonb_build_object('name', v_name));
  insert into public.armies (name, commander_id, description)
    values (v_name, v_uid, nullif(trim(coalesce(p_description, '')), ''))
    returning id into v_id;
  insert into public.army_members (player_id, army_id) values (v_uid, v_id);
  return v_id;
end;
$$;

create or replace function public.join_army(p_army bigint)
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
  if exists (select 1 from public.army_members where player_id = v_uid) then
    raise exception 'önce ordundan ayrıl' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.armies where id = p_army) then
    raise exception 'ordu bulunamadı' using errcode = 'P0001';
  end if;
  if (select count(*) from public.army_members where army_id = p_army) >= private.cfg('army_max_members') then
    raise exception 'ordu dolu' using errcode = 'P0001';
  end if;
  insert into public.army_members (player_id, army_id) values (v_uid, p_army);
end;
$$;

create or replace function public.leave_army()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_army bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  delete from public.army_members where player_id = v_uid returning army_id into v_army;
  if v_army is null then
    raise exception 'bir orduda değilsin' using errcode = 'P0001';
  end if;
  perform private.army_after_leave(v_army);
end;
$$;

-- Komutan askeri ordudan çıkarır.
create or replace function public.kick_from_army(p_player uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_army bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select id into v_army from public.armies where commander_id = v_uid;
  if v_army is null then
    raise exception 'yalnız komutan çıkarabilir' using errcode = 'P0001';
  end if;
  if p_player = v_uid then
    raise exception 'kendini çıkaramazsın, ordudan ayrıl' using errcode = 'P0001';
  end if;
  delete from public.army_members where player_id = p_player and army_id = v_army;
  if not found then
    raise exception 'bu oyuncu ordunda değil' using errcode = 'P0001';
  end if;
end;
$$;

-- Komutan hedef gösterir. p_war boşsa emir kaldırılır.
create or replace function public.set_army_order(p_war bigint, p_side text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_army bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select id into v_army from public.armies where commander_id = v_uid for update;
  if v_army is null then
    raise exception 'yalnız komutan emir verir' using errcode = 'P0001';
  end if;
  if p_war is null then
    update public.armies set target_war_id = null, target_side = null where id = v_army;
    return;
  end if;
  if not exists (select 1 from public.wars where id = p_war and finished_at is null) then
    raise exception 'savaş bitti' using errcode = 'P0001';
  end if;
  if p_side not in ('attacker', 'defender') then
    raise exception 'taraf seç' using errcode = 'P0001';
  end if;
  update public.armies set target_war_id = p_war, target_side = p_side where id = v_army;
end;
$$;

-- Ordu ekranının verisi: ordum (askerler, emir), ordular sıralaması.
create or replace function public.army_overview()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_army bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select army_id into v_army from public.army_members where player_id = v_uid;
  return jsonb_build_object(
    'bonus', private.cfg('army_order_bonus'),
    'create_gold', private.cfg('army_create_gold'),
    'mine', (
      select jsonb_build_object(
        'id', a.id, 'name', a.name, 'description', a.description, 'total_damage', a.total_damage,
        'is_commander', a.commander_id = v_uid,
        'commander', (select nickname from public.players where id = a.commander_id),
        'order', case when a.target_war_id is null then null else (
          select jsonb_build_object('war_id', w.id, 'side', a.target_side, 'kind', w.kind,
                                    'region', g.name, 'ends_at', w.ends_at,
                                    'attacker', case when w.kind = 'revolution' then 'Devrimciler' else sa.name end,
                                    'defender', sd.name, 'finished', w.finished_at is not null)
          from public.wars w
          left join public.regions g on g.id = w.region_id
          left join public.states sa on sa.id = w.attacker_state_id
          left join public.states sd on sd.id = w.defender_state_id
          where w.id = a.target_war_id) end,
        'members', coalesce((
          select jsonb_agg(jsonb_build_object('id', m.player_id, 'nickname', pl.nickname, 'level', pl.level,
                                              'damage', m.damage, 'is_commander', m.player_id = a.commander_id)
                           order by m.damage desc, m.joined_at)
          from public.army_members m join public.players pl on pl.id = m.player_id
          where m.army_id = a.id), '[]'::jsonb))
      from public.armies a where a.id = v_army),
    'armies', coalesce((
      select jsonb_agg(x order by (x->>'total_damage')::bigint desc)
      from (
        select jsonb_build_object('id', a.id, 'name', a.name, 'description', a.description,
          'total_damage', a.total_damage,
          'commander', (select nickname from public.players where id = a.commander_id),
          'members', (select count(*) from public.army_members m where m.army_id = a.id)) as x
        from public.armies a
        order by a.total_damage desc
        limit 30) t), '[]'::jsonb)
  );
end;
$$;

create or replace function public.hit_war(p_war bigint, p_side text, p_energy integer, p_weapon text default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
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
  if not found or w.finished_at is not null then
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
$$;

revoke all on function public.create_army(text, text), public.join_army(bigint), public.leave_army(),
  public.kick_from_army(uuid), public.set_army_order(bigint, text), public.army_overview() from public, anon;
grant execute on function public.create_army(text, text), public.join_army(bigint), public.leave_army(),
  public.kick_from_army(uuid), public.set_army_order(bigint, text), public.army_overview() to authenticated;

insert into public.game_config (key, value, note) values
  ('army_create_gold', 20, 'ordu kurma bedeli (altın)'),
  ('army_max_members', 100, 'ordu başına en çok asker'),
  ('army_order_bonus', 0.1, 'komutanın gösterdiği hedefe vurana hasar bonusu (%10)')
on conflict (key) do update set value = excluded.value, note = excluded.note;
