-- Performans: 20 bin oyuncuyla yapılan yük ölçümünde yavaş kalan sorgular düzeltildi.
-- 1) Sıralama sayfası her oyuncu için ayrı fonksiyon çağırıyordu (218 ms) → doğrudan sütunlar ve indeks.
-- 2) Toplam savaş hasarı her seferinde tüm savaş kayıtlarından toplanıyordu → oyuncuda tutulan toplam.
-- 3) Çevrimiçi sayısı için son görülme indeksi.

alter table public.players add column if not exists total_damage numeric not null default 0;
update public.players p set total_damage = coalesce((select sum(d.damage) from public.war_damage d where d.player_id = p.id), 0)
  where total_damage is distinct from coalesce((select sum(d.damage) from public.war_damage d where d.player_id = p.id), 0);

create or replace function private.trg_total_damage()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    update public.players set total_damage = total_damage + new.damage where id = new.player_id;
  elsif tg_op = 'UPDATE' then
    if new.player_id = old.player_id then
      if new.damage <> old.damage then
        update public.players set total_damage = total_damage + new.damage - old.damage where id = new.player_id;
      end if;
    else
      update public.players set total_damage = total_damage - old.damage where id = old.player_id;
      update public.players set total_damage = total_damage + new.damage where id = new.player_id;
    end if;
  else
    update public.players set total_damage = greatest(0, total_damage - old.damage) where id = old.player_id;
  end if;
  return null;
end;
$$;
revoke all on function private.trg_total_damage() from public, anon, authenticated;
drop trigger if exists trg_total_damage on public.war_damage;
create trigger trg_total_damage after insert or update of damage, player_id or delete on public.war_damage
  for each row execute function private.trg_total_damage();

create index if not exists players_level_rank_idx on public.players (level desc, xp desc, created_at);
create index if not exists players_strength_rank_idx on public.players (strength desc, created_at);
create index if not exists players_damage_rank_idx on public.players (total_damage desc, created_at);
create index if not exists players_seen_idx on public.players (seen_at);

create or replace function private.rank_value(p public.players, p_kind text)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select case p_kind
    when 'level' then p.level * 1e9 + p.xp
    when 'damage' then p.total_damage
    when 'strength' then p.strength
  end;
$$;

create or replace function public.rankings(p_kind text, p_offset integer default 0)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_offset integer := greatest(0, coalesce(p_offset, 0));
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if p_kind not in ('level', 'damage', 'strength') then
    raise exception 'geçersiz sıralama' using errcode = 'P0001';
  end if;
  return (
    with v as (
      select p.id, p.nickname, p.level, p.home_region_id, p.created_at,
             case p_kind when 'level' then p.level * 1e9 + p.xp when 'damage' then p.total_damage else p.strength end as val
      from public.players p
      where p.banned_until is null or p.banned_until <= now()
    ), r as (
      select v.*, rank() over (order by v.val desc) as rnk,
             row_number() over (order by v.val desc, v.created_at) as rn
      from v
    )
    select jsonb_build_object(
      'kind', p_kind,
      'total', (select count(*) from r),
      'rows', coalesce((
        select jsonb_agg(jsonb_build_object(
          'rank', r.rnk, 'nickname', r.nickname, 'level', r.level,
          'value', case when p_kind = 'level' then r.level else r.val end,
          'party', (select pa.name from public.party_members m join public.parties pa on pa.id = m.party_id where m.player_id = r.id),
          'state_color', (select s.color from public.regions g join public.states s on s.id = g.state_id where g.id = r.home_region_id),
          'is_me', r.id = v_uid) order by r.rn)
        from r where r.rn > v_offset and r.rn <= v_offset + 50), '[]'::jsonb),
      'me', (select jsonb_build_object('rank', r.rnk, 'value', case when p_kind = 'level' then r.level else r.val end)
             from r where r.id = v_uid)
    )
  );
end;
$$;
revoke all on function public.rankings(text, integer) from public, anon;
grant execute on function public.rankings(text, integer) to authenticated;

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
      'level', (select count(*) + 1 from public.players o where (o.level, o.xp) > (p.level, p.xp)),
      'damage', (select count(*) + 1 from public.players o where o.total_damage > p.total_damage))
  );
end;
$$;
revoke all on function public.home_overview() from public, anon;
grant execute on function public.home_overview() to authenticated;

revoke all on function public.home_overview() from public, anon;
grant execute on function public.home_overview() to authenticated;
