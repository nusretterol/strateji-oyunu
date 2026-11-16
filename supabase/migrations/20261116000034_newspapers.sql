-- 34: Gazete ve makaleler.
--   * Her oyuncu bir gazete kurabilir (newspaper_cost_money). Makale yalnızca gazetesi olan, en az
--     article_min_level seviyesindeki oyuncu tarafından yazılır; article_cooldown_sec'te bir makale.
--   * Makale yazarın o anki ikamet devletine bağlanır ("Devletim" akışı için).
--   * Beğeni (kendi makaleni beğenemezsin), yorum (sohbet bekleme süresiyle), gazete aboneliği.
--     Abonelere yeni makale bildirimi gider; yazara yorum bildirimi gider.
--   * Makale ve yorum şikayet edilebilir; moderatör siler ya da kapatır.
--   * Tüm tablolara doğrudan erişim kapalı, her şey aşağıdaki fonksiyonlardan.

insert into public.game_config (key, value, note) values
  ('newspaper_cost_money', 100000, 'gazete kurma bedeli (para)'),
  ('article_min_level', 3, 'makale yazmak için en az seviye'),
  ('article_cooldown_sec', 3600, 'iki makale arası en az süre')
on conflict (key) do nothing;

create table if not exists public.newspapers (
  id bigint generated always as identity primary key,
  owner_id uuid not null unique references public.players (id) on delete cascade,
  name text not null check (char_length(name) between 3 and 40),
  name_lower text generated always as (lower(name)) stored unique,
  description text check (char_length(description) <= 200),
  subscribers integer not null default 0 check (subscribers >= 0),
  created_at timestamptz not null default now()
);

create table if not exists public.articles (
  id bigint generated always as identity primary key,
  newspaper_id bigint not null references public.newspapers (id) on delete cascade,
  author_id uuid not null references public.players (id) on delete cascade,
  state_id bigint references public.states (id) on delete set null,
  title text not null check (char_length(title) between 3 and 80),
  body text not null check (char_length(body) between 20 and 5000),
  likes integer not null default 0 check (likes >= 0),
  comments integer not null default 0 check (comments >= 0),
  created_at timestamptz not null default now()
);
create index if not exists articles_created_idx on public.articles (created_at desc);
create index if not exists articles_state_idx on public.articles (state_id, created_at desc);
create index if not exists articles_paper_idx on public.articles (newspaper_id, created_at desc);
create index if not exists articles_author_idx on public.articles (author_id, created_at desc);

create table if not exists public.article_likes (
  article_id bigint not null references public.articles (id) on delete cascade,
  player_id uuid not null references public.players (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (article_id, player_id)
);
create index if not exists article_likes_player_idx on public.article_likes (player_id);

create table if not exists public.article_comments (
  id bigint generated always as identity primary key,
  article_id bigint not null references public.articles (id) on delete cascade,
  player_id uuid not null references public.players (id) on delete cascade,
  body text not null check (char_length(body) between 1 and 300),
  created_at timestamptz not null default now()
);
create index if not exists article_comments_article_idx on public.article_comments (article_id, id);
create index if not exists article_comments_player_idx on public.article_comments (player_id, created_at desc);

create table if not exists public.newspaper_subs (
  newspaper_id bigint not null references public.newspapers (id) on delete cascade,
  player_id uuid not null references public.players (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (newspaper_id, player_id)
);
create index if not exists newspaper_subs_player_idx on public.newspaper_subs (player_id);

create table if not exists public.content_reports (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('article', 'comment')),
  target_id bigint not null,
  reporter_id uuid not null references public.players (id) on delete cascade,
  reason text check (char_length(reason) <= 140),
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  resolved_by uuid references public.players (id) on delete set null,
  unique (kind, target_id, reporter_id)
);
create index if not exists content_reports_open_idx on public.content_reports (created_at) where resolved_at is null;
create index if not exists content_reports_reporter_idx on public.content_reports (reporter_id);
create index if not exists content_reports_resolver_idx on public.content_reports (resolved_by);

do $$
declare r text;
begin
  foreach r in array array['newspapers', 'articles', 'article_likes', 'article_comments', 'newspaper_subs', 'content_reports'] loop
    execute format('alter table public.%I enable row level security', r);
    execute format('revoke all on public.%I from anon, authenticated', r);
  end loop;
end;
$$;

-- ── Ortak: susturulmuş/yasaklı mı
create or replace function private.require_can_post(p_uid uuid)
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from public.players where id = p_uid and (muted_until > now() or banned_until > now())) then
    raise exception 'şu an yazı yayımlayamazsın' using errcode = 'P0001';
  end if;
end;
$$;

-- Makaleyi listede gösterilecek kısa hâle çevirir
create or replace function private.article_card(a public.articles, p_uid uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'id', a.id,
    'title', a.title,
    'excerpt', left(regexp_replace(a.body, '\s+', ' ', 'g'), 160),
    'author', (select nickname from public.players where id = a.author_id),
    'paper', n.name,
    'paper_id', n.id,
    'state', (select name from public.states where id = a.state_id),
    'likes', a.likes,
    'comments', a.comments,
    'at', a.created_at,
    'liked', exists (select 1 from public.article_likes l where l.article_id = a.id and l.player_id = p_uid))
  from public.newspapers n where n.id = a.newspaper_id;
$$;

-- ── Gazete kur / düzenle
create or replace function public.create_newspaper(p_name text, p_description text default null)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
  v_id bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform 1 from public.players where id = v_uid for update;
  perform private.require_can_post(v_uid);
  if exists (select 1 from public.newspapers where owner_id = v_uid) then
    raise exception 'zaten bir gazeten var' using errcode = 'P0001';
  end if;
  if char_length(v_name) < 3 or char_length(v_name) > 40 then
    raise exception 'gazete adı 3-40 karakter olmalı' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.newspapers where name_lower = lower(v_name)) then
    raise exception 'bu adda bir gazete var' using errcode = 'P0001';
  end if;
  perform private.change_balance(v_uid, 'money', -private.cfg('newspaper_cost_money'), 'newspaper', jsonb_build_object('name', v_name));
  insert into public.newspapers (owner_id, name, description)
    values (v_uid, v_name, nullif(left(btrim(coalesce(p_description, '')), 200), ''))
    returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.update_newspaper(p_description text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  perform private.require_can_post(v_uid);
  update public.newspapers set description = nullif(left(btrim(coalesce(p_description, '')), 200), '')
    where owner_id = v_uid;
  if not found then
    raise exception 'gazeten yok' using errcode = 'P0001';
  end if;
end;
$$;

-- ── Makale yayımla / sil
create or replace function public.publish_article(p_title text, p_body text)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_title text := btrim(regexp_replace(coalesce(p_title, ''), '\s+', ' ', 'g'));
  -- Paragraflar korunur, en fazla iki boş satır
  v_body text := btrim(regexp_replace(regexp_replace(coalesce(p_body, ''), '[ \t]+', ' ', 'g'), '\n{3,}', E'\n\n', 'g'));
  v_paper public.newspapers;
  v_level integer;
  v_last timestamptz;
  v_state bigint;
  v_id bigint;
  v_author text;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select level, nickname into v_level, v_author from public.players where id = v_uid for update;
  perform private.require_can_post(v_uid);
  select * into v_paper from public.newspapers where owner_id = v_uid;
  if not found then
    raise exception 'önce bir gazete kurmalısın' using errcode = 'P0001';
  end if;
  if v_level < private.cfg('article_min_level') then
    raise exception 'makale yazmak için en az % seviye olmalısın', private.cfg('article_min_level')::integer using errcode = 'P0001';
  end if;
  if char_length(v_title) < 3 or char_length(v_title) > 80 then
    raise exception 'başlık 3-80 karakter olmalı' using errcode = 'P0001';
  end if;
  if char_length(v_body) < 20 or char_length(v_body) > 5000 then
    raise exception 'makale 20-5000 karakter olmalı' using errcode = 'P0001';
  end if;
  select max(created_at) into v_last from public.articles where author_id = v_uid;
  if v_last is not null and v_last + make_interval(secs => private.cfg('article_cooldown_sec')) > now() then
    raise exception 'yeni makale için % dakika bekle',
      ceil(extract(epoch from (v_last + make_interval(secs => private.cfg('article_cooldown_sec')) - now())) / 60)::integer
      using errcode = 'P0001';
  end if;
  select g.state_id into v_state from public.players p join public.regions g on g.id = p.home_region_id where p.id = v_uid;
  insert into public.articles (newspaper_id, author_id, state_id, title, body)
    values (v_paper.id, v_uid, v_state, v_title, v_body)
    returning id into v_id;
  -- Abonelere bildirim
  insert into public.notifications (player_id, kind, params, route)
    select s.player_id, 'article_new', jsonb_build_object('paper', v_paper.name, 'title', v_title, 'author', v_author), '/makale/' || v_id
    from public.newspaper_subs s where s.newspaper_id = v_paper.id and s.player_id <> v_uid;
  return v_id;
end;
$$;

create or replace function public.delete_article(p_article bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  a public.articles;
begin
  select * into a from public.articles where id = p_article;
  if not found then
    raise exception 'makale bulunamadı' using errcode = 'P0001';
  end if;
  if a.author_id <> v_uid then
    raise exception 'yalnızca kendi makaleni silebilirsin' using errcode = 'P0001';
  end if;
  delete from public.articles where id = a.id;
end;
$$;

-- ── Akış: top (son 3 günün en beğenilenleri), new, state (ikamet devletim), subs (aboneliklerim), paper (bir gazete)
create or replace function public.articles_feed(p_kind text, p_newspaper bigint default null, p_offset integer default 0)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_state bigint;
  v_off integer := greatest(coalesce(p_offset, 0), 0);
  v_items jsonb;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if p_kind not in ('top', 'new', 'state', 'subs', 'paper') then
    raise exception 'geçersiz akış' using errcode = 'P0001';
  end if;
  select g.state_id into v_state from public.players p join public.regions g on g.id = p.home_region_id where p.id = v_uid;
  select coalesce(jsonb_agg(private.article_card(a, v_uid)
           order by case when p_kind = 'top' then a.likes end desc nulls last, a.created_at desc, a.id desc), '[]'::jsonb)
  into v_items
  from (
    select a.* from public.articles a
    where case p_kind
            when 'top' then a.created_at > now() - interval '3 days'
            when 'new' then true
            when 'state' then a.state_id = v_state
            when 'subs' then a.newspaper_id in (select newspaper_id from public.newspaper_subs where player_id = v_uid)
            when 'paper' then a.newspaper_id = p_newspaper
          end
    order by case when p_kind = 'top' then a.likes end desc nulls last, a.created_at desc, a.id desc
    offset v_off limit 20
  ) a;
  return jsonb_build_object('items', v_items, 'state', (select name from public.states where id = v_state));
end;
$$;

-- ── Makale oku: gövde, yorumlar (son 100), beğeni/abonelik durumu
create or replace function public.article_get(p_article bigint)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  a public.articles;
begin
  select * into a from public.articles where id = p_article;
  if not found then
    return null;
  end if;
  return private.article_card(a, v_uid) || jsonb_build_object(
    'body', a.body,
    'mine', a.author_id = v_uid,
    'subscribed', exists (select 1 from public.newspaper_subs s where s.newspaper_id = a.newspaper_id and s.player_id = v_uid),
    'is_owner', exists (select 1 from public.newspapers n where n.id = a.newspaper_id and n.owner_id = v_uid),
    'comment_list', coalesce((
      select jsonb_agg(jsonb_build_object('id', c.id, 'nickname', p.nickname, 'body', c.body, 'at', c.created_at, 'mine', c.player_id = v_uid) order by c.id)
      from (select * from public.article_comments where article_id = a.id order by id desc limit 100) c
      join public.players p on p.id = c.player_id), '[]'::jsonb));
end;
$$;

-- ── Beğen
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
  return v_n;
end;
$$;

-- ── Yorum yaz / sil
create or replace function public.comment_article(p_article bigint, p_body text)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_body text := btrim(regexp_replace(coalesce(p_body, ''), '\s+', ' ', 'g'));
  a public.articles;
  v_last timestamptz;
  v_id bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform 1 from public.players where id = v_uid for update;
  perform private.require_can_post(v_uid);
  select * into a from public.articles where id = p_article for update;
  if not found then
    raise exception 'makale bulunamadı' using errcode = 'P0001';
  end if;
  if char_length(v_body) = 0 then
    raise exception 'yorum boş' using errcode = 'P0001';
  end if;
  if char_length(v_body) > 300 then
    raise exception 'yorum en fazla 300 karakter' using errcode = 'P0001';
  end if;
  select max(created_at) into v_last from public.article_comments where player_id = v_uid;
  if v_last is not null and v_last + make_interval(secs => private.cfg('chat_cooldown_sec')) > now() then
    raise exception 'biraz yavaş, % saniyede bir mesaj', private.cfg('chat_cooldown_sec') using errcode = 'P0001';
  end if;
  insert into public.article_comments (article_id, player_id, body) values (a.id, v_uid, v_body) returning id into v_id;
  update public.articles set comments = comments + 1 where id = a.id;
  -- Yazara bildirim: aynı makaleye okunmamış yorum bildirimi zaten varsa yenisi eklenmez
  if a.author_id <> v_uid and not exists (
    select 1 from public.notifications where player_id = a.author_id and kind = 'article_comment'
      and route = '/makale/' || a.id and read_at is null) then
    perform private.notify(a.author_id, 'article_comment',
      jsonb_build_object('title', a.title, 'by', (select nickname from public.players where id = v_uid)), '/makale/' || a.id);
  end if;
  return v_id;
end;
$$;

create or replace function public.delete_comment(p_comment bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  c public.article_comments;
begin
  select * into c from public.article_comments where id = p_comment;
  if not found then
    raise exception 'yorum bulunamadı' using errcode = 'P0001';
  end if;
  -- Kendi yorumunu ya da kendi makalendeki yorumu silebilirsin
  if c.player_id <> v_uid and not exists (select 1 from public.articles where id = c.article_id and author_id = v_uid) then
    raise exception 'bu yorumu silemezsin' using errcode = 'P0001';
  end if;
  perform 1 from public.articles where id = c.article_id for update;
  delete from public.article_comments where id = c.id;
  update public.articles set comments = greatest(comments - 1, 0) where id = c.article_id;
end;
$$;

-- ── Abonelik
create or replace function public.subscribe_newspaper(p_newspaper bigint, p_on boolean default true)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  n public.newspapers;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into n from public.newspapers where id = p_newspaper for update;
  if not found then
    raise exception 'gazete bulunamadı' using errcode = 'P0001';
  end if;
  if n.owner_id = v_uid then
    raise exception 'kendi gazetene abone olamazsın' using errcode = 'P0001';
  end if;
  if p_on then
    if (select count(*) from public.newspaper_subs where player_id = v_uid) >= 200 then
      raise exception 'en fazla 200 gazeteye abone olabilirsin' using errcode = 'P0001';
    end if;
    insert into public.newspaper_subs (newspaper_id, player_id) values (n.id, v_uid) on conflict do nothing;
  else
    delete from public.newspaper_subs where newspaper_id = n.id and player_id = v_uid;
  end if;
  update public.newspapers set subscribers = (select count(*) from public.newspaper_subs where newspaper_id = n.id)
    where id = n.id returning subscribers into n.subscribers;
  return n.subscribers;
end;
$$;

-- ── Gazete bilgisi: id ya da sahibinin adıyla; ikisi de yoksa kendi gazetem. Kurma koşulları da döner.
create or replace function public.newspaper_info(p_newspaper bigint default null, p_owner text default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  n public.newspapers;
begin
  if p_newspaper is not null then
    select * into n from public.newspapers where id = p_newspaper;
  elsif p_owner is not null then
    select x.* into n from public.newspapers x join public.players p on p.id = x.owner_id
      where p.nickname_lower = lower(btrim(p_owner));
  else
    select * into n from public.newspapers where owner_id = v_uid;
  end if;
  return jsonb_build_object(
    'paper', case when n.id is null then null else jsonb_build_object(
      'id', n.id, 'name', n.name, 'description', n.description, 'subscribers', n.subscribers,
      'owner', (select nickname from public.players where id = n.owner_id),
      'mine', n.owner_id = v_uid,
      'subscribed', exists (select 1 from public.newspaper_subs s where s.newspaper_id = n.id and s.player_id = v_uid),
      'articles', (select count(*) from public.articles where newspaper_id = n.id)) end,
    'cost', private.cfg('newspaper_cost_money'),
    'min_level', private.cfg('article_min_level'),
    'cooldown_sec', private.cfg('article_cooldown_sec'),
    'my_level', (select level from public.players where id = v_uid),
    'next_article_at', (select max(created_at) + make_interval(secs => private.cfg('article_cooldown_sec'))
                        from public.articles where author_id = v_uid));
end;
$$;

-- ── Şikayet ve moderasyon
create or replace function public.report_content(p_kind text, p_target bigint, p_reason text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_author uuid;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if p_kind = 'article' then
    select author_id into v_author from public.articles where id = p_target;
  elsif p_kind = 'comment' then
    select player_id into v_author from public.article_comments where id = p_target;
  else
    raise exception 'geçersiz şikayet' using errcode = 'P0001';
  end if;
  if v_author is null then
    raise exception 'içerik bulunamadı' using errcode = 'P0001';
  end if;
  if v_author = v_uid then
    raise exception 'kendi yazını şikayet edemezsin' using errcode = 'P0001';
  end if;
  if (select count(*) from public.content_reports where reporter_id = v_uid and created_at > now() - interval '1 day') >= 30 then
    raise exception 'bugün çok fazla şikayet gönderdin' using errcode = 'P0001';
  end if;
  insert into public.content_reports (kind, target_id, reporter_id, reason)
    values (p_kind, p_target, v_uid, left(nullif(btrim(p_reason), ''), 140))
    on conflict (kind, target_id, reporter_id) do nothing;
end;
$$;

create or replace function public.mod_content_reports()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(1);
begin
  -- Silinmiş içeriğin açık şikayetleri kendiliğinden kapanır
  update public.content_reports r set resolved_at = now(), resolved_by = v_uid
  where r.resolved_at is null and (
    (r.kind = 'article' and not exists (select 1 from public.articles where id = r.target_id)) or
    (r.kind = 'comment' and not exists (select 1 from public.article_comments where id = r.target_id)));
  return coalesce((
    select jsonb_agg(x order by (x->>'count')::int desc, x->>'last' desc)
    from (
      select jsonb_build_object(
        'report_id', min(r.id), 'kind', r.kind, 'target_id', r.target_id,
        'count', count(*), 'last', max(r.created_at),
        'reasons', jsonb_agg(r.reason) filter (where r.reason is not null),
        'author', coalesce((select p.nickname from public.articles a join public.players p on p.id = a.author_id where r.kind = 'article' and a.id = r.target_id),
                           (select p.nickname from public.article_comments c join public.players p on p.id = c.player_id where r.kind = 'comment' and c.id = r.target_id)),
        'title', case when r.kind = 'article' then (select title from public.articles where id = r.target_id) end,
        'body', case when r.kind = 'article' then (select left(body, 600) from public.articles where id = r.target_id)
                     else (select body from public.article_comments where id = r.target_id) end) as x
      from public.content_reports r
      where r.resolved_at is null
      group by r.kind, r.target_id
      limit 50) t), '[]'::jsonb);
end;
$$;

create or replace function public.mod_resolve_content_report(p_report bigint, p_delete boolean default false)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(1);
  r public.content_reports;
  v_author uuid;
  v_article bigint;
begin
  select * into r from public.content_reports where id = p_report;
  if not found then
    raise exception 'şikayet bulunamadı' using errcode = 'P0001';
  end if;
  if p_delete then
    if r.kind = 'article' then
      select author_id into v_author from public.articles where id = r.target_id;
      perform private.admin_log(v_uid, 'delete_article', v_author,
        jsonb_build_object('title', (select title from public.articles where id = r.target_id)));
      delete from public.articles where id = r.target_id;
    else
      select player_id, article_id into v_author, v_article from public.article_comments where id = r.target_id;
      perform private.admin_log(v_uid, 'delete_comment', v_author,
        jsonb_build_object('body', (select body from public.article_comments where id = r.target_id)));
      delete from public.article_comments where id = r.target_id;
      update public.articles set comments = greatest(comments - 1, 0) where id = v_article;
    end if;
  else
    perform private.admin_log(v_uid, 'dismiss_content_report', null, jsonb_build_object('kind', r.kind, 'target', r.target_id));
  end if;
  update public.content_reports set resolved_at = now(), resolved_by = v_uid
    where kind = r.kind and target_id = r.target_id and resolved_at is null;
end;
$$;

revoke all on function private.require_can_post(uuid), private.article_card(public.articles, uuid) from public, anon, authenticated;

revoke all on function public.create_newspaper(text, text), public.update_newspaper(text), public.publish_article(text, text),
  public.delete_article(bigint), public.articles_feed(text, bigint, integer), public.article_get(bigint),
  public.like_article(bigint, boolean), public.comment_article(bigint, text), public.delete_comment(bigint),
  public.subscribe_newspaper(bigint, boolean), public.newspaper_info(bigint, text), public.report_content(text, bigint, text),
  public.mod_content_reports(), public.mod_resolve_content_report(bigint, boolean) from public, anon;
grant execute on function public.create_newspaper(text, text), public.update_newspaper(text), public.publish_article(text, text),
  public.delete_article(bigint), public.articles_feed(text, bigint, integer), public.article_get(bigint),
  public.like_article(bigint, boolean), public.comment_article(bigint, text), public.delete_comment(bigint),
  public.subscribe_newspaper(bigint, boolean), public.newspaper_info(bigint, text), public.report_content(text, bigint, text),
  public.mod_content_reports(), public.mod_resolve_content_report(bigint, boolean) to authenticated;
