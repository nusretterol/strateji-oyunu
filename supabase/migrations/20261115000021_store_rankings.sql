-- Mağaza ürünleri (TL fiyatlı; ödeme Google Play ile sonra bağlanacak), sıralamalar ve güç bilgili profil.

create table public.store_products (
  sku text primary key,
  kind text not null check (kind in ('premium', 'gold', 'money', 'bundle')),
  title text not null,
  gold numeric not null default 0,
  money bigint not null default 0,
  premium_days integer not null default 0,
  price_try numeric(10, 2) not null,
  badge text,
  sort smallint not null default 0,
  one_time boolean not null default false,
  active boolean not null default true
);
alter table public.store_products enable row level security;
create policy store_products_read on public.store_products for select to authenticated using (active);
revoke insert, update, delete on public.store_products from anon, authenticated;

insert into public.store_products (sku, kind, title, gold, money, premium_days, price_try, badge, sort, one_time) values
  ('premium_7d',  'premium', 'Premium 7 gün', 0, 0, 7, 7.99, null, 1, false),
  ('premium_30d', 'premium', 'Premium 30 gün', 0, 0, 30, 14.99, 'En avantajlı', 2, false),
  ('gold_150',  'gold', '150 Altın', 150, 0, 0, 4.99, null, 10, false),
  ('gold_350',  'gold', '350 Altın', 350, 0, 0, 9.99, '+%17', 11, false),
  ('gold_800',  'gold', '800 Altın', 800, 0, 0, 19.99, 'En popüler', 12, false),
  ('gold_2200', 'gold', '2.200 Altın', 2200, 0, 0, 49.99, '+%47', 13, false),
  ('gold_5000', 'gold', '5.000 Altın', 5000, 0, 0, 99.99, 'En avantajlı', 14, false),
  ('money_500k', 'money', '500.000 Para', 0, 500000, 0, 4.99, null, 20, false),
  ('money_1250k', 'money', '1.250.000 Para', 0, 1250000, 0, 9.99, '+%25', 21, false),
  ('money_3m', 'money', '3.000.000 Para', 0, 3000000, 0, 19.99, 'En popüler', 22, false),
  ('money_8m', 'money', '8.000.000 Para', 0, 8000000, 0, 49.99, '+%60', 23, false),
  ('starter', 'bundle', 'Başlangıç paketi', 500, 1000000, 7, 19.99, 'Tek sefer', 0, true)
on conflict (sku) do nothing;

-- Premium artık gerçek parayla satılır; altınla alma kapalı (yönetim panelinden açılabilir).
insert into public.game_config (key, value, note) values
  ('premium_gold_enabled', 0, 'Premium altınla da alınabilsin mi (1 = evet)')
on conflict (key) do nothing;

create or replace function public.buy_premium(p_days integer)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_cost numeric;
  v_until timestamptz;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if coalesce(private.cfg('premium_gold_enabled'), 0) <> 1 then
    raise exception 'premium mağazadan satın alınır' using errcode = 'P0001';
  end if;
  if p_days = 7 then
    v_cost := private.cfg('premium_gold_7d');
  elsif p_days = 30 then
    v_cost := private.cfg('premium_gold_30d');
  else
    raise exception 'geçersiz süre' using errcode = 'P0001';
  end if;
  perform 1 from public.players where id = v_uid for update;
  perform private.change_balance(v_uid, 'gold', -v_cost, 'premium', jsonb_build_object('days', p_days));
  update public.players
    set premium_until = greatest(coalesce(premium_until, now()), now()) + make_interval(days => p_days)
    where id = v_uid
    returning premium_until into v_until;
  return v_until;
end;
$$;

-- Sıralama değerleri: seviye (seviye + XP), toplam savaş hasarı, güç
create or replace function private.rank_value(p public.players, p_kind text)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select case p_kind
    when 'level' then p.level * 1e9 + p.xp
    when 'damage' then coalesce((select sum(d.damage) from public.war_damage d where d.player_id = p.id), 0)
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
      select p.id, p.nickname, p.level, p.home_region_id, private.rank_value(p, p_kind) as val, p.created_at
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

-- Profil: güç ve hasar hesabı, sıralamadaki yer
create or replace function public.player_profile(p_nickname text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  p public.players;
  v_me boolean;
  v_rank_level bigint;
  v_rank_damage bigint;
  v_rank_strength bigint;
  v_damage numeric;
  v_above numeric;
begin
  if (select auth.uid()) is null then
    raise exception 'giriş gerekli';
  end if;
  select * into p from public.players where nickname_lower = lower(trim(p_nickname));
  if not found then
    return null;
  end if;
  v_me := p.id = (select auth.uid());
  v_damage := private.rank_value(p, 'damage');
  select count(*) + 1 into v_rank_level from public.players o
    where o.level * 1e9 + o.xp > p.level * 1e9 + p.xp and (o.banned_until is null or o.banned_until <= now());
  select count(*) + 1 into v_rank_strength from public.players o
    where o.strength > p.strength and (o.banned_until is null or o.banned_until <= now());
  select count(*) + 1, min(t.total) into v_rank_damage, v_above from (
    select sum(d.damage) as total from public.war_damage d group by d.player_id having sum(d.damage) > v_damage
  ) t;

  return (
    select jsonb_build_object(
      'id', p.id, 'nickname', p.nickname, 'level', p.level,
      'strength', p.strength, 'education', p.education, 'endurance', p.endurance,
      'created_at', p.created_at,
      'residence', h.name, 'location', l.name,
      'state', (select jsonb_build_object('name', s.name, 'color', s.color, 'is_president', s.leader_id = p.id)
                from public.states s where s.id = h.state_id),
      'party', (select jsonb_build_object('name', pa.name, 'color', pa.color, 'is_leader', pa.leader_id = p.id)
                from public.party_members m join public.parties pa on pa.id = m.party_id where m.player_id = p.id),
      'deputy', exists (select 1 from public.parliament_seats ps where ps.player_id = p.id),
      'army', (select jsonb_build_object('name', a.name, 'is_commander', a.commander_id = p.id)
               from public.army_members am join public.armies a on a.id = am.army_id where am.player_id = p.id),
      'war_damage', v_damage,
      'factories', (select count(*) from public.factories f where f.owner_id = p.id),
      'workplace', (select f.name from public.factories f where f.id = p.factory_id),
      'premium', private.is_premium(p),
      'ranks', jsonb_build_object('level', v_rank_level, 'damage', v_rank_damage, 'strength', v_rank_strength,
                                  'damage_gap', case when v_above is null then null else v_above - v_damage + 1 end),
      'power', jsonb_build_object(
        'per_10', round(private.damage_per_10(p, null)),
        'weapons', (select jsonb_object_agg(w.key, round(private.damage_per_10(p, w.key))) from public.weapons w),
        'energy_max', private.cfg('energy_max'),
        'energy_max_premium', private.cfg('energy_max_premium')),
      'is_me', v_me)
    from public.regions h, public.regions l
    where h.id = p.home_region_id and l.id = p.region_id
  );
end;
$$;

revoke all on function private.rank_value(public.players, text) from public, anon, authenticated;
revoke all on function public.rankings(text, integer) from public, anon;
grant execute on function public.rankings(text, integer) to authenticated;
