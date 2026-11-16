-- Başarımlar: ölçüt eşiği geçilince açılır, oyuncu ödülünü alınca rozet profiline eklenir.

create table public.achievements (
  key text primary key,
  title text not null,
  description text not null,
  icon text not null,
  metric text not null,
  threshold numeric not null,
  gold numeric not null default 0,
  sort smallint not null default 0
);
alter table public.achievements enable row level security;
create policy achievements_read on public.achievements for select to authenticated using (true);
revoke insert, update, delete on public.achievements from anon, authenticated;

create table public.player_achievements (
  player_id uuid not null references public.players (id) on delete cascade,
  key text not null references public.achievements (key) on delete cascade,
  claimed_at timestamptz not null default now(),
  primary key (player_id, key)
);
create index player_achievements_key_idx on public.player_achievements (key);
alter table public.player_achievements enable row level security;

insert into public.achievements (key, title, description, icon, metric, threshold, gold, sort) values
  ('level_10', 'Çaylak', '10. seviyeye ulaş', '⭐', 'level', 10, 10, 10),
  ('level_25', 'Tecrübeli', '25. seviyeye ulaş', '⭐', 'level', 25, 25, 11),
  ('level_50', 'Usta', '50. seviyeye ulaş', '🌟', 'level', 50, 50, 12),
  ('level_100', 'Efsane', '100. seviyeye ulaş', '👑', 'level', 100, 100, 13),
  ('damage_10k', 'İlk kan', 'Savaşta toplam 10.000 hasar ver', '⚔', 'damage', 10000, 10, 20),
  ('damage_100k', 'Asker', 'Savaşta toplam 100.000 hasar ver', '⚔', 'damage', 100000, 25, 21),
  ('damage_1m', 'Savaş makinesi', 'Savaşta toplam 1.000.000 hasar ver', '🗡', 'damage', 1000000, 50, 22),
  ('damage_10m', 'Mareşal', 'Savaşta toplam 10.000.000 hasar ver', '🎖', 'damage', 10000000, 100, 23),
  ('conquest_1', 'Fatih', 'Kazanılan bir fetih savaşında saldır', '🏴', 'conquest', 1, 25, 30),
  ('conquest_10', 'Cihangir', '10 fetih savaşı kazan', '🏰', 'conquest', 10, 75, 31),
  ('defense_1', 'Kalkan', 'Kazanılan bir savunmada savaş', '🛡', 'defense', 1, 15, 32),
  ('defense_10', 'Kale', '10 savunma savaşı kazan', '🛡', 'defense', 10, 50, 33),
  ('work_1k', 'Çalışkan', 'Fabrikada toplam 1.000 enerji çalış', '⚒', 'work', 1000, 10, 40),
  ('work_10k', 'Emekçi', 'Fabrikada toplam 10.000 enerji çalış', '⚒', 'work', 10000, 25, 41),
  ('work_100k', 'Sanayici', 'Fabrikada toplam 100.000 enerji çalış', '🏭', 'work', 100000, 50, 42),
  ('factory_1', 'Patron', 'İlk fabrikanı kur', '🏭', 'factories', 1, 10, 43),
  ('factory_5', 'Holding', '5 fabrikan olsun', '🏢', 'factories', 5, 30, 44),
  ('factory_10', 'Sanayi devi', '10 fabrikan olsun', '🏙', 'factories', 10, 60, 45),
  ('trade_1', 'Tüccar', 'Pazarda ilk işlemini yap', '💱', 'trades', 1, 5, 50),
  ('trade_50', 'Borsacı', 'Pazarda 50 işlem yap', '📈', 'trades', 50, 25, 51),
  ('strength_50', 'Güçlü', 'Gücü 50 yap', '💪', 'strength', 50, 15, 60),
  ('strength_100', 'Dev', 'Gücü 100 yap', '💪', 'strength', 100, 30, 61),
  ('strength_200', 'Titan', 'Gücü 200 yap', '🦾', 'strength', 200, 100, 62),
  ('party_1', 'Partili', 'Bir partiye katıl', '🎗', 'party', 1, 5, 70),
  ('deputy_1', 'Milletvekili', 'Meclise gir', '🏛', 'deputy', 1, 20, 71),
  ('president_1', 'Devlet başkanı', 'Bir devletin başkanı ol', '👑', 'president', 1, 50, 72),
  ('commander_1', 'Komutan', 'Bir ordu kur ya da komutan ol', '🎖', 'commander', 1, 15, 73),
  ('streak_7', 'Sadık', '7 gün üst üste giriş yap', '📅', 'streak', 7, 20, 80),
  ('streak_30', 'Bağımlı', '30 gün üst üste giriş yap', '🔥', 'streak', 30, 60, 81),
  ('tournament_1', 'Şampiyon', 'Haftalık turnuvada ödül kazan', '🏆', 'tournament', 1, 30, 90)
on conflict (key) do nothing;

create or replace function private.achievement_value(p_player uuid, p_metric text)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select case p_metric
    when 'level' then (select level from public.players where id = p_player)
    when 'strength' then (select strength from public.players where id = p_player)
    when 'work' then (select work_exp from public.players where id = p_player)
    when 'damage' then (select coalesce(sum(damage), 0) from public.war_damage where player_id = p_player)
    when 'conquest' then (select count(distinct d.war_id) from public.war_damage d join public.wars w on w.id = d.war_id
                          where d.player_id = p_player and d.side = 'attacker' and d.damage > 0 and w.kind = 'attack' and w.winner = 'attacker')
    when 'defense' then (select count(distinct d.war_id) from public.war_damage d join public.wars w on w.id = d.war_id
                         where d.player_id = p_player and d.side = 'defender' and d.damage > 0 and w.kind <> 'training' and w.winner = 'defender')
    when 'factories' then (select count(*) from public.factories where owner_id = p_player)
    when 'trades' then (select count(*) from public.market_trades where seller_id = p_player or buyer_id = p_player)
    when 'party' then (select count(*) from public.party_members where player_id = p_player)
    when 'deputy' then (select count(*) from public.parliament_seats where player_id = p_player)
    when 'president' then (select count(*) from public.states where leader_id = p_player)
    when 'commander' then (select count(*) from public.armies where commander_id = p_player)
    when 'streak' then (select coalesce(max(streak), 0) from public.daily_rewards where player_id = p_player)
    when 'tournament' then (select count(*) from public.weekly_payouts where player_id = p_player and gold > 0)
    else 0
  end;
$$;

-- Kendi başarımların (ilerlemeyle) ya da başka bir oyuncunun kazandığı rozetler
create or replace function public.achievements_overview(p_nickname text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_target uuid;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if p_nickname is not null then
    select id into v_target from public.players where nickname_lower = lower(trim(p_nickname));
    return coalesce((
      select jsonb_agg(jsonb_build_object('key', a.key, 'title', a.title, 'icon', a.icon, 'at', pa.claimed_at) order by a.sort)
      from public.player_achievements pa join public.achievements a on a.key = pa.key
      where pa.player_id = v_target), '[]'::jsonb);
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
      'key', a.key, 'title', a.title, 'description', a.description, 'icon', a.icon, 'gold', a.gold,
      'threshold', a.threshold, 'progress', least(a.threshold, v.val), 'ready', v.val >= a.threshold,
      'claimed', pa.key is not null, 'owners', (select count(*) from public.player_achievements o where o.key = a.key)
    ) order by a.sort)
    from public.achievements a
    cross join lateral (select private.achievement_value(v_uid, a.metric) as val) v
    left join public.player_achievements pa on pa.player_id = v_uid and pa.key = a.key), '[]'::jsonb);
end;
$$;

create or replace function public.claim_achievement(p_key text)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  a public.achievements;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into a from public.achievements where key = p_key;
  if not found then
    raise exception 'başarım bulunamadı' using errcode = 'P0001';
  end if;
  if private.achievement_value(v_uid, a.metric) < a.threshold then
    raise exception 'başarım henüz açılmadı' using errcode = 'P0001';
  end if;
  begin
    insert into public.player_achievements (player_id, key) values (v_uid, a.key);
  exception when unique_violation then
    raise exception 'bu başarımın ödülü alındı' using errcode = 'P0001';
  end;
  if a.gold > 0 then
    perform private.change_balance(v_uid, 'gold', a.gold, 'achievement', jsonb_build_object('key', a.key));
  end if;
  return a.gold;
end;
$$;

revoke all on function private.achievement_value(uuid, text) from public, anon, authenticated;
revoke all on function public.achievements_overview(text), public.claim_achievement(text) from public, anon;
grant execute on function public.achievements_overview(text), public.claim_achievement(text) to authenticated;
