-- 39: Beta paketi A.
--   * Duyurular: yönetici duyuru yazar; oyuncu açılışta okumadıklarını görür (güncelleme notları da böyle verilir).
--   * Rehber: gazete ve davet adımları.
--   * Arama (oyuncu, parti, devlet, gazete), devlet profili, parti profili.
--   * Küfür filtresi: mesaj, yorum ve yazılarda yıldızlama; oyuncu/parti/ordu/gazete adlarında reddetme.
--     Kelime listesi private.banned_words'te; SQL ile eklenip çıkarılabilir.

-- ── Duyurular
create table if not exists public.announcements (
  id bigint generated always as identity primary key,
  title text not null check (char_length(title) between 2 and 80),
  body text not null check (char_length(body) between 2 and 1500),
  created_by uuid references public.players (id) on delete set null,
  created_at timestamptz not null default now(),
  expires_at timestamptz
);
create index if not exists announcements_created_idx on public.announcements (created_at desc);
create index if not exists announcements_creator_idx on public.announcements (created_by);
alter table public.announcements enable row level security;
revoke all on public.announcements from anon, authenticated;

alter table public.players add column if not exists seen_announcement_id bigint not null default 0;

create or replace function public.unseen_announcements()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'title', a.title, 'body', a.body, 'at', a.created_at) order by a.id desc), '[]'::jsonb)
  from public.players p
  join lateral (select * from public.announcements a
                where a.id > p.seen_announcement_id and (a.expires_at is null or a.expires_at > now())
                  and a.created_at > p.created_at - interval '7 days'
                order by a.id desc limit 10) a on true
  where p.id = (select auth.uid());
$$;

create or replace function public.mark_announcements_seen(p_id bigint)
returns void
language sql
security definer
set search_path = ''
as $$
  update public.players set seen_announcement_id = greatest(seen_announcement_id, coalesce(p_id, 0))
  where id = (select auth.uid());
$$;

create or replace function public.announcements_list()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'title', a.title, 'body', a.body, 'at', a.created_at) order by a.id desc), '[]'::jsonb)
  from (select * from public.announcements where expires_at is null or expires_at > now() order by id desc limit 20) a
  where (select auth.uid()) is not null;
$$;

create or replace function public.admin_post_announcement(p_title text, p_body text, p_days integer default null)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(2);
  v_id bigint;
begin
  insert into public.announcements (title, body, created_by, expires_at)
    values (btrim(p_title), btrim(p_body), v_uid, case when p_days > 0 then now() + make_interval(days => p_days) end)
    returning id into v_id;
  perform private.admin_log(v_uid, 'announcement', null, jsonb_build_object('title', btrim(p_title)));
  return v_id;
end;
$$;

-- ── Rehber: gazete ve davet adımları
insert into public.tutorial_steps (step, title, hint, gold, route) values
  (9, 'Gazeteyi keşfet', 'Gazetede bir makaleyi beğen, yorum yap ya da bir gazeteye abone ol. İstersen kendi gazeteni kur.', 5, '/gazete'),
  (10, 'Bir arkadaşını davet et', 'Ayarlar → Davet: kodunu paylaş. Arkadaşın 10. seviyeye gelince ikiniz de altın kazanırsınız.', 10, '/ayarlar')
on conflict (step) do update set title = excluded.title, hint = excluded.hint, gold = excluded.gold, route = excluded.route;

create or replace function private.tutorial_done(p_player uuid, p_step smallint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case p_step
    when 1 then exists (select 1 from public.daily_rewards where player_id = p_player and last_claim_date is not null)
    when 2 then exists (select 1 from public.players where id = p_player and work_exp > 0)
    when 3 then exists (select 1 from public.perk_training where player_id = p_player)
             or exists (select 1 from public.ledger where player_id = p_player and reason = 'perk')
    when 4 then exists (select 1 from public.war_damage where player_id = p_player)
    when 5 then exists (select 1 from public.ledger where player_id = p_player and reason in ('market_escrow', 'market_buy', 'market_sell'))
    when 6 then exists (select 1 from public.ledger where player_id = p_player and reason = 'travel')
    when 7 then exists (select 1 from public.party_members where player_id = p_player)
    when 8 then exists (select 1 from public.army_members where player_id = p_player)
    when 9 then exists (select 1 from public.article_likes where player_id = p_player)
             or exists (select 1 from public.article_comments where player_id = p_player)
             or exists (select 1 from public.newspaper_subs where player_id = p_player)
             or exists (select 1 from public.newspapers where owner_id = p_player)
    when 10 then exists (select 1 from public.players where invited_by = p_player)
              or exists (select 1 from public.players where id = p_player and invited_by is not null)
    else false end;
$$;

-- ── Arama
create or replace function public.search_all(p_q text)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_q text := btrim(coalesce(p_q, ''));
  v_like text;
begin
  if (select auth.uid()) is null then
    raise exception 'giriş gerekli';
  end if;
  if char_length(v_q) < 2 then
    return jsonb_build_object('players', '[]'::jsonb, 'parties', '[]'::jsonb, 'states', '[]'::jsonb, 'papers', '[]'::jsonb);
  end if;
  v_like := '%' || replace(replace(replace(lower(v_q), '\', '\\'), '%', '\%'), '_', '\_') || '%';
  return jsonb_build_object(
    'players', coalesce((select jsonb_agg(jsonb_build_object('nickname', x.nickname, 'level', x.level,
                 'state', (select s.name from public.regions g join public.states s on s.id = g.state_id where g.id = x.home_region_id))
                 order by x.starts desc, x.level desc)
               from (select p.*, p.nickname_lower like lower(v_q) || '%' as starts from public.players p
                     where p.nickname_lower like v_like order by starts desc, level desc limit 8) x), '[]'::jsonb),
    'parties', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'color', x.color,
                 'state', (select name from public.states where id = x.state_id),
                 'members', (select count(*) from public.party_members m where m.party_id = x.id)))
               from (select * from public.parties where name_lower like v_like order by created_at limit 8) x), '[]'::jsonb),
    'states', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'color', x.color,
                 'regions', (select count(*) from public.regions g where g.state_id = x.id)))
               from (select * from public.states where lower(name) like v_like
                       and exists (select 1 from public.regions g where g.state_id = states.id) limit 8) x), '[]'::jsonb),
    'papers', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'subscribers', x.subscribers,
                 'owner', (select nickname from public.players where id = x.owner_id)) order by x.subscribers desc)
               from (select * from public.newspapers where name_lower like v_like order by subscribers desc limit 8) x), '[]'::jsonb));
end;
$$;

-- ── Devlet profili
create or replace function public.state_profile(p_state bigint)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  s public.states;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.expire_treaties();
  select * into s from public.states where id = p_state;
  if not found then
    return null;
  end if;
  return jsonb_build_object(
    'id', s.id, 'name', s.name, 'color', s.color, 'gov_form', s.gov_form, 'tax_pct', s.work_tax_pct,
    'created_at', s.created_at,
    'is_mine', private.citizen_state(v_uid) = s.id,
    'president', (select nickname from public.players where id = s.leader_id),
    'capital', (select jsonb_build_object('id', id, 'name', name) from public.regions where id = s.capital_region_id),
    'citizens', (select count(*) from public.players p join public.regions g on g.id = p.home_region_id where g.state_id = s.id),
    'budget', coalesce((select jsonb_object_agg(item, amount) from public.state_budget where state_id = s.id), '{}'::jsonb),
    'regions', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'dev', g.dev_score) order by g.dev_score desc, g.name)
                         from public.regions g where g.state_id = s.id), '[]'::jsonb),
    'parties', coalesce((select jsonb_agg(jsonb_build_object('id', pa.id, 'name', pa.name, 'color', pa.color,
                           'seats', (select count(*) from public.parliament_seats ps where ps.party_id = pa.id),
                           'members', (select count(*) from public.party_members m where m.party_id = pa.id))
                           order by (select count(*) from public.parliament_seats ps where ps.party_id = pa.id) desc, pa.created_at)
                         from public.parties pa where pa.state_id = s.id), '[]'::jsonb),
    'treaties', coalesce((select jsonb_agg(jsonb_build_object('kind', t.kind, 'ends_at', t.ends_at,
                            'other', jsonb_build_object('id', o.id, 'name', o.name, 'color', o.color)))
                          from public.treaties t
                          join public.states o on o.id = case when t.state_a = s.id then t.state_b else t.state_a end
                          where s.id in (t.state_a, t.state_b) and t.status = 'active' and t.ends_at > now()), '[]'::jsonb),
    'wars', coalesce((select jsonb_agg(jsonb_build_object('id', w.id, 'kind', w.kind, 'ends_at', w.ends_at,
                        'region', (select name from public.regions where id = w.region_id),
                        'side', case when w.attacker_state_id = s.id then 'attacker' else 'defender' end,
                        'other', (select name from public.states where id = case when w.attacker_state_id = s.id then w.defender_state_id else w.attacker_state_id end)))
                      from public.wars w where w.finished_at is null and w.kind <> 'training'
                        and s.id in (w.attacker_state_id, w.defender_state_id)), '[]'::jsonb));
end;
$$;

-- ── Parti profili
create or replace function public.party_profile(p_party bigint)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  pa public.parties;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into pa from public.parties where id = p_party;
  if not found then
    return null;
  end if;
  return jsonb_build_object(
    'id', pa.id, 'name', pa.name, 'color', pa.color, 'description', pa.description, 'created_at', pa.created_at,
    'state', (select jsonb_build_object('id', id, 'name', name, 'color', color) from public.states where id = pa.state_id),
    'leader', (select nickname from public.players where id = pa.leader_id),
    'seats', (select count(*) from public.parliament_seats ps where ps.party_id = pa.id),
    'is_member', exists (select 1 from public.party_members m where m.party_id = pa.id and m.player_id = v_uid),
    'can_join', private.citizen_state(v_uid) = pa.state_id
                and not exists (select 1 from public.party_members m where m.player_id = v_uid),
    'members', coalesce((select jsonb_agg(jsonb_build_object('nickname', p.nickname, 'level', p.level,
                           'leader', p.id = pa.leader_id,
                           'deputy', exists (select 1 from public.parliament_seats ps where ps.player_id = p.id))
                           order by p.id = pa.leader_id desc, m.joined_at)
                         from public.party_members m join public.players p on p.id = m.player_id
                         where m.party_id = pa.id), '[]'::jsonb));
end;
$$;

-- ── Küfür filtresi
create table if not exists private.banned_words (
  word text primary key,        -- ASCII'ye çevrilmiş, küçük harf (ç→c, ğ→g, ı/i→i, ö→o, ş→s, ü→u)
  prefix boolean not null default true   -- true: kelimeyle başlayan her şey; false: yalnızca tam kelime
);
insert into private.banned_words (word, prefix) values
  ('amk', false), ('amq', false), ('aq', false), ('mk', false), ('amina', true), ('amini', false), ('amcik', true),
  ('orospu', true), ('orosbu', true), ('orspu', true), ('pic', false), ('piclik', true), ('pickurusu', true),
  ('yarrak', true), ('yarrag', true), ('oruspu', true), ('yarak', false), ('dalyarak', true), ('sik', false), ('sikim', false), ('siktir', true),
  ('siktim', true), ('siktig', true), ('sikeyim', true), ('sikerim', true), ('sikik', true), ('sikis', true),
  ('gotveren', true), ('gotlek', true), ('ibne', true), ('ipne', true), ('kahpe', true), ('pezevenk', true),
  ('gavat', true), ('yavsak', true), ('serefsiz', true), ('kaltak', true), ('pust', false), ('kancik', true),
  ('fuck', true), ('fck', false), ('shit', false), ('bitch', true), ('cunt', true), ('asshole', true),
  ('motherf', true), ('nigg', true), ('fagg', true), ('whore', true), ('slut', true), ('bastard', true)
on conflict (word) do nothing;

-- Eşleştirme için metni ASCII küçük harfe çevirir; uzunluk aynı kalır (konumlar korunur)
create or replace function private.fold_text(p text)
returns text
language sql
immutable
set search_path = ''
as $$
  select lower(translate(p, 'İIıŞşÇçĞğÜüÖöÂâÎîÛû0134@$', 'iiissccgguuooaaiiuuoieaas'));
$$;

create or replace function private.banned_pattern()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select '(?:^|[^a-z0-9])(' || string_agg(case when prefix then word || '[a-z0-9]*' else word || '(?![a-z0-9])' end, '|' order by length(word) desc) || ')'
  from private.banned_words;
$$;

create or replace function private.has_banned(p text)
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_pat text := private.banned_pattern();
begin
  return p is not null and v_pat is not null and private.fold_text(p) ~ v_pat;
end;
$$;

-- Yasaklı kelimelerin ilk harfi kalır, gerisi yıldızlanır
create or replace function private.mask_text(p text)
returns text
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_pat text := private.banned_pattern();
  v_norm text;
  v_out text := p;
  v_pos integer;
  v_len integer;
  v_from integer := 1;
  v_guard integer := 0;
begin
  if p is null or v_pat is null then
    return p;
  end if;
  v_norm := private.fold_text(p);
  if v_norm !~ v_pat then
    return p;
  end if;
  loop
    v_guard := v_guard + 1;
    exit when v_guard > 200;
    v_pos := regexp_instr(v_norm, v_pat, v_from, 1, 0, '', 1);
    exit when v_pos is null or v_pos = 0;
    v_len := char_length(regexp_substr(v_norm, v_pat, v_from, 1, '', 1));
    exit when v_len is null or v_len = 0;
    v_out := overlay(v_out placing substr(v_out, v_pos, 1) || repeat('*', v_len - 1) from v_pos for v_len);
    v_from := v_pos + v_len;
  end loop;
  return v_out;
end;
$$;

create or replace function private.trg_mask_body()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.body := private.mask_text(new.body);
  return new;
end;
$$;

create or replace function private.trg_mask_article()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.title := private.mask_text(new.title);
  new.body := private.mask_text(new.body);
  return new;
end;
$$;

create or replace function private.trg_mask_description()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.description := private.mask_text(new.description);
  if private.has_banned(new.name) then
    raise exception 'bu ad uygun değil' using errcode = 'P0001';
  end if;
  return new;
end;
$$;

create or replace function private.trg_check_nickname()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if private.has_banned(new.nickname) then
    raise exception 'bu ad uygun değil' using errcode = 'P0001';
  end if;
  return new;
end;
$$;

drop trigger if exists chat_messages_mask on public.chat_messages;
create trigger chat_messages_mask before insert on public.chat_messages for each row execute function private.trg_mask_body();
drop trigger if exists dm_messages_mask on public.dm_messages;
create trigger dm_messages_mask before insert on public.dm_messages for each row execute function private.trg_mask_body();
drop trigger if exists article_comments_mask on public.article_comments;
create trigger article_comments_mask before insert on public.article_comments for each row execute function private.trg_mask_body();
drop trigger if exists articles_mask on public.articles;
create trigger articles_mask before insert or update of title, body on public.articles for each row execute function private.trg_mask_article();
drop trigger if exists newspapers_mask on public.newspapers;
create trigger newspapers_mask before insert or update of name, description on public.newspapers for each row execute function private.trg_mask_description();
drop trigger if exists parties_mask on public.parties;
create trigger parties_mask before insert or update of name, description on public.parties for each row execute function private.trg_mask_description();
drop trigger if exists armies_mask on public.armies;
create trigger armies_mask before insert or update of name, description on public.armies for each row execute function private.trg_mask_description();
drop trigger if exists players_nickname_check on public.players;
create trigger players_nickname_check before insert or update of nickname on public.players for each row execute function private.trg_check_nickname();

-- Kayıt ekranındaki uygunluk kontrolü de yasaklı adları reddeder
create or replace function public.username_available(p_username text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_username ~ '^[A-Za-z0-9_çğıöşüÇĞİÖŞÜ]{3,20}$'
     and not private.has_banned(p_username)
     and not exists (select 1 from public.players where nickname_lower = lower(p_username));
$$;

revoke all on function private.fold_text(text), private.banned_pattern(), private.has_banned(text), private.mask_text(text),
  private.trg_mask_body(), private.trg_mask_article(), private.trg_mask_description(), private.trg_check_nickname()
  from public, anon, authenticated;
revoke all on function public.unseen_announcements(), public.mark_announcements_seen(bigint), public.announcements_list(),
  public.admin_post_announcement(text, text, integer), public.search_all(text), public.state_profile(bigint),
  public.party_profile(bigint) from public, anon;
grant execute on function public.unseen_announcements(), public.mark_announcements_seen(bigint), public.announcements_list(),
  public.admin_post_announcement(text, text, integer), public.search_all(text), public.state_profile(bigint),
  public.party_profile(bigint), public.username_available(text) to authenticated;
