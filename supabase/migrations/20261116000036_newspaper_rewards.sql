-- 36: Gazete ödülleri.
--   * Beğeni eşikleri (10 / 25 / 50): yazar bir kez altın kazanır. Yalnızca en az article_min_level
--     seviyedeki oyuncuların beğenileri sayılır (yeni açılmış hesaplarla şişirmeyi zorlaştırır).
--   * Haftanın makalesi: haftanın en çok beğenilen makalesi (en az article_week_min_likes) yazarına
--     article_week_gold altın kazandırır. Pazartesi 00:07'de (TR) dağıtılır; gazete açılınca da geçen
--     hafta ödenmemişse ödenir. Tekrar çalıştırmak güvenli.
--   * Gazete başarımları.

insert into public.game_config (key, value, note) values
  ('article_like_gold_10', 5, '10 geçerli beğeniye ulaşan makalenin yazarına altın'),
  ('article_like_gold_25', 10, '25 geçerli beğeniye ulaşan makalenin yazarına altın'),
  ('article_like_gold_50', 20, '50 geçerli beğeniye ulaşan makalenin yazarına altın'),
  ('article_week_gold', 50, 'haftanın makalesi ödülü (altın)'),
  ('article_week_min_likes', 5, 'haftanın makalesi için en az beğeni')
on conflict (key) do nothing;

alter table public.articles add column if not exists rewarded_tier smallint not null default 0;

create table if not exists public.article_awards (
  week date primary key,
  article_id bigint references public.articles (id) on delete set null,
  author_id uuid references public.players (id) on delete set null,
  title text,
  paper text,
  likes integer,
  gold numeric not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists article_awards_article_idx on public.article_awards (article_id);
create index if not exists article_awards_author_idx on public.article_awards (author_id);
alter table public.article_awards enable row level security;
revoke all on public.article_awards from anon, authenticated;

-- Beğenilerden yalnızca yeterli seviyedekiler sayılır
create or replace function private.valid_likes(p_article bigint)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select count(*)::int from public.article_likes l join public.players p on p.id = l.player_id
  where l.article_id = p_article and p.level >= private.cfg('article_min_level');
$$;

-- Eşik geçildiyse yazara (her eşik bir kez) altın öder; çağıran makale satırını kilitlemiş olmalı
create or replace function private.reward_article_likes(p_article bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.articles;
  v_valid integer;
  v_tier integer;
  v_gold numeric;
begin
  select * into a from public.articles where id = p_article;
  if not found then
    return;
  end if;
  v_valid := private.valid_likes(a.id);
  foreach v_tier in array array[10, 25, 50] loop
    if v_valid >= v_tier and a.rewarded_tier < v_tier then
      v_gold := coalesce(private.cfg('article_like_gold_' || v_tier), 0);
      update public.articles set rewarded_tier = v_tier where id = a.id;
      a.rewarded_tier := v_tier;
      if v_gold > 0 then
        perform private.change_balance(a.author_id, 'gold', v_gold, 'article_reward', jsonb_build_object('article', a.id, 'tier', v_tier));
        perform private.notify(a.author_id, 'article_reward',
          jsonb_build_object('title', a.title, 'likes', v_tier, 'gold', v_gold), '/makale/' || a.id);
      end if;
    end if;
  end loop;
end;
$$;

-- like_article: beğeni sayısını günceller ve eşik ödülünü dener
create or replace function public.like_article(p_article bigint, p_like boolean default true)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  a public.articles;
  v_n integer;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into a from public.articles where id = p_article for update;
  if not found then
    raise exception 'makale bulunamadı' using errcode = 'P0001';
  end if;
  if a.author_id = v_uid then
    raise exception 'kendi makaleni beğenemezsin' using errcode = 'P0001';
  end if;
  if p_like then
    insert into public.article_likes (article_id, player_id) values (a.id, v_uid) on conflict do nothing;
  else
    delete from public.article_likes where article_id = a.id and player_id = v_uid;
  end if;
  update public.articles set likes = (select count(*) from public.article_likes where article_id = a.id)
    where id = a.id returning likes into v_n;
  if p_like then
    perform private.reward_article_likes(a.id);
  end if;
  return v_n;
end;
$$;

-- Haftanın makalesi: p_week (pazartesi) haftasında yayımlanan en çok beğenilen makale
create or replace function private.pay_article_of_week(p_week date)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  a public.articles;
  v_gold numeric := coalesce(private.cfg('article_week_gold'), 0);
begin
  perform pg_advisory_xact_lock(hashtext('article_of_week'));
  if exists (select 1 from public.article_awards where week = p_week) then
    return;
  end if;
  select x.* into a from public.articles x
  where (x.created_at at time zone 'Europe/Istanbul')::date >= p_week
    and (x.created_at at time zone 'Europe/Istanbul')::date < p_week + 7
    and x.likes >= private.cfg('article_week_min_likes')
  order by x.likes desc, x.created_at
  limit 1;
  if not found then
    -- Ödülsüz hafta da işaretlenir: tekrar tekrar aranmasın
    insert into public.article_awards (week) values (p_week);
    return;
  end if;
  insert into public.article_awards (week, article_id, author_id, title, paper, likes, gold)
    values (p_week, a.id, a.author_id, a.title, (select name from public.newspapers where id = a.newspaper_id), a.likes, v_gold);
  if v_gold > 0 then
    perform private.change_balance(a.author_id, 'gold', v_gold, 'article_of_week', jsonb_build_object('article', a.id, 'week', p_week));
  end if;
  perform private.notify(a.author_id, 'article_week', jsonb_build_object('title', a.title, 'gold', v_gold), '/makale/' || a.id);
end;
$$;

-- Gazete ödül bilgisi: geçen haftanın makalesi (gerekirse önce öder) ve bu haftanın lideri
create or replace function public.newspaper_awards()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_week date := private.week_tr();
begin
  if (select auth.uid()) is null then
    raise exception 'giriş gerekli';
  end if;
  if not exists (select 1 from public.article_awards where week = v_week - 7) then
    perform private.pay_article_of_week(v_week - 7);
  end if;
  return jsonb_build_object(
    'week_gold', private.cfg('article_week_gold'),
    'min_likes', private.cfg('article_week_min_likes'),
    'like_gold', jsonb_build_object('10', private.cfg('article_like_gold_10'), '25', private.cfg('article_like_gold_25'), '50', private.cfg('article_like_gold_50')),
    'ends_at', ((v_week + 7)::timestamp at time zone 'Europe/Istanbul'),
    'last', (select case when w.article_id is null and w.title is null then null else jsonb_build_object(
               'id', w.article_id, 'title', w.title, 'paper', w.paper, 'likes', w.likes, 'gold', w.gold,
               'author', (select nickname from public.players where id = w.author_id)) end
             from public.article_awards w where w.week = v_week - 7),
    'leader', (select jsonb_build_object('id', x.id, 'title', x.title, 'likes', x.likes,
                 'author', (select nickname from public.players where id = x.author_id),
                 'paper', (select name from public.newspapers where id = x.newspaper_id))
               from public.articles x
               where (x.created_at at time zone 'Europe/Istanbul')::date >= v_week
               order by x.likes desc, x.created_at limit 1));
end;
$$;

revoke all on function private.valid_likes(bigint), private.reward_article_likes(bigint), private.pay_article_of_week(date) from public, anon, authenticated;
revoke all on function public.newspaper_awards() from public, anon;
grant execute on function public.like_article(bigint, boolean), public.newspaper_awards() to authenticated;

-- Pazar 21:07 UTC = pazartesi 00:07 TR (turnuvadan 2 dk sonra)
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('weekly-article', '7 21 * * 0', 'select private.pay_article_of_week(private.week_tr() - 7)');
  end if;
end;
$$;

-- ── Gazete başarımları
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
    when 'articles' then (select count(*) from public.articles where author_id = p_player)
    when 'article_likes' then (select coalesce(sum(likes), 0) from public.articles where author_id = p_player)
    when 'subscribers' then (select coalesce(max(subscribers), 0) from public.newspapers where owner_id = p_player)
    when 'article_of_week' then (select count(*) from public.article_awards where author_id = p_player and gold > 0)
    else 0
  end;
$$;

insert into public.achievements (key, title, description, icon, metric, threshold, gold, sort) values
  ('article_1', 'Kalem', 'İlk makaleni yayımla', '📰', 'articles', 1, 5, 70),
  ('article_10', 'Köşe yazarı', '10 makale yayımla', '✒', 'articles', 10, 15, 71),
  ('likes_100', 'Sevilen kalem', 'Makalelerin toplam 100 beğeni alsın', '❤', 'article_likes', 100, 25, 72),
  ('subs_50', 'Yayın patronu', 'Gazeten 50 aboneye ulaşsın', '🗞', 'subscribers', 50, 40, 73),
  ('article_week_1', 'Haftanın makalesi', 'Haftanın makalesi seçil', '🏅', 'article_of_week', 1, 30, 74)
on conflict (key) do nothing;
