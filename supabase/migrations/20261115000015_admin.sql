-- =====================================================================
-- Yönetim ve moderasyon
--   Roller: player · moderator (sohbet: sil, sustur, şikayet) · admin (hepsi + ban,
--   bakiye, ayarlar, roller). Her yönetici işlemi admin_actions'a yazılır.
--   Ban: oyuncu oyuna giremez (get_me), Supabase Auth'ta da yasaklanır ve oturumları kapatılır.
--   Çoklu hesap tespiti: uygulama açılışta record_session() çağırır; IP adresi
--   özetlenmiş (md5 + tuz) ve kurulum kimliği saklanır. Aynı IP özetini ya da kurulumu
--   paylaşan hesaplar yönetim ekranında listelenir.
-- =====================================================================

alter table public.players
  add column role text not null default 'player' check (role in ('player', 'moderator', 'admin')),
  add column muted_until timestamptz,
  add column banned_until timestamptz,
  add column ban_reason text;

create table public.chat_reports (
  id bigint generated always as identity primary key,
  message_id bigint not null references public.chat_messages (id) on delete cascade,
  reporter_id uuid not null references public.players (id) on delete cascade,
  reason text check (char_length(reason) <= 140),
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  resolved_by uuid references public.players (id) on delete set null,
  unique (message_id, reporter_id)
);
create index chat_reports_open_idx on public.chat_reports (resolved_at, created_at);
create index chat_reports_reporter_idx on public.chat_reports (reporter_id);
create index chat_reports_resolver_idx on public.chat_reports (resolved_by);

create table public.admin_actions (
  id bigint generated always as identity primary key,
  admin_id uuid references public.players (id) on delete set null,
  action text not null,
  target_id uuid references public.players (id) on delete set null,
  details jsonb,
  created_at timestamptz not null default now()
);
create index admin_actions_created_idx on public.admin_actions (created_at desc);
create index admin_actions_admin_idx on public.admin_actions (admin_id);
create index admin_actions_target_idx on public.admin_actions (target_id);

create table public.session_log (
  player_id uuid not null references public.players (id) on delete cascade,
  ip_hash text not null,
  install_id text not null,
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  hits integer not null default 1,
  primary key (player_id, ip_hash, install_id)
);
create index session_log_ip_idx on public.session_log (ip_hash);
create index session_log_install_idx on public.session_log (install_id);
create index session_log_seen_idx on public.session_log (last_seen desc);

alter table public.chat_reports enable row level security;
alter table public.admin_actions enable row level security;
alter table public.session_log enable row level security;
revoke all on public.chat_reports, public.admin_actions, public.session_log from anon, authenticated;

-- ---------------------------------------------------------------------
-- Yardımcılar
-- ---------------------------------------------------------------------
create or replace function private.staff_level(p_player uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select case role when 'admin' then 2 when 'moderator' then 1 else 0 end from public.players where id = p_player;
$$;

create or replace function private.require_staff(p_min integer)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or coalesce(private.staff_level(v_uid), 0) < p_min then
    raise exception 'yetkin yok' using errcode = 'P0001';
  end if;
  return v_uid;
end;
$$;

create or replace function private.player_by_nick(p_nickname text)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  select id into v_id from public.players where nickname_lower = lower(trim(p_nickname));
  if v_id is null then
    raise exception 'oyuncu bulunamadı: %', p_nickname using errcode = 'P0001';
  end if;
  return v_id;
end;
$$;

create or replace function private.admin_log(p_admin uuid, p_action text, p_target uuid, p_details jsonb)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.admin_actions (admin_id, action, target_id, details) values (p_admin, p_action, p_target, p_details);
$$;

revoke all on function private.staff_level(uuid), private.require_staff(integer), private.player_by_nick(text),
  private.admin_log(uuid, text, uuid, jsonb) from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- Herkese açık: oturum kaydı ve şikayet
-- ---------------------------------------------------------------------
create or replace function public.record_session(p_install text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_headers json := nullif(current_setting('request.headers', true), '')::json;
  v_ip text;
begin
  if v_uid is null or not exists (select 1 from public.players where id = v_uid) then
    return;
  end if;
  v_ip := coalesce(split_part(v_headers->>'x-forwarded-for', ',', 1), v_headers->>'cf-connecting-ip', 'bilinmiyor');
  insert into public.session_log (player_id, ip_hash, install_id)
    values (v_uid, md5('sv-tuz-2026:' || btrim(v_ip)), left(coalesce(nullif(p_install, ''), 'bilinmiyor'), 64))
  on conflict (player_id, ip_hash, install_id) do update set last_seen = now(), hits = public.session_log.hits + 1;
end;
$$;

create or replace function public.report_message(p_message bigint, p_reason text default null)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  m public.chat_messages;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into m from public.chat_messages where id = p_message;
  if not found or not (m.channel = any (public.my_chat_channels())) then
    raise exception 'mesaj bulunamadı' using errcode = 'P0001';
  end if;
  if m.player_id = v_uid then
    raise exception 'kendi mesajını şikayet edemezsin' using errcode = 'P0001';
  end if;
  insert into public.chat_reports (message_id, reporter_id, reason) values (m.id, v_uid, left(p_reason, 140))
    on conflict (message_id, reporter_id) do nothing;
end;
$$;

-- ---------------------------------------------------------------------
-- Moderatör ve yönetici işlemleri
-- ---------------------------------------------------------------------
create or replace function public.mod_delete_message(p_message bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(1);
  m public.chat_messages;
begin
  select * into m from public.chat_messages where id = p_message;
  if not found then
    raise exception 'mesaj bulunamadı' using errcode = 'P0001';
  end if;
  perform private.admin_log(v_uid, 'delete_message', m.player_id, jsonb_build_object('channel', m.channel, 'body', m.body));
  delete from public.chat_messages where id = m.id;
end;
$$;

create or replace function public.mod_resolve_report(p_report bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(1);
begin
  update public.chat_reports set resolved_at = now(), resolved_by = v_uid
    where message_id = (select message_id from public.chat_reports where id = p_report) and resolved_at is null;
  perform private.admin_log(v_uid, 'dismiss_report', null, jsonb_build_object('report', p_report));
end;
$$;

-- p_minutes = 0 susturmayı kaldırır.
create or replace function public.mod_mute(p_nickname text, p_minutes integer, p_reason text default null)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(1);
  v_target uuid := private.player_by_nick(p_nickname);
  v_until timestamptz := case when coalesce(p_minutes, 0) <= 0 then null else now() + make_interval(mins => p_minutes) end;
begin
  if private.staff_level(v_target) >= private.staff_level(v_uid) and v_target <> v_uid then
    raise exception 'kendi yetkindeki ya da üstündeki birini susturamazsın' using errcode = 'P0001';
  end if;
  update public.players set muted_until = v_until where id = v_target;
  perform private.admin_log(v_uid, case when v_until is null then 'unmute' else 'mute' end, v_target,
    jsonb_build_object('minutes', p_minutes, 'reason', p_reason));
  return v_until;
end;
$$;

-- p_hours = 0 banı kaldırır, -1 süresiz.
create or replace function public.admin_ban(p_nickname text, p_hours integer, p_reason text default null)
returns timestamptz
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(2);
  v_target uuid := private.player_by_nick(p_nickname);
  v_until timestamptz := case when coalesce(p_hours, 0) = 0 then null
                              when p_hours < 0 then now() + interval '100 years'
                              else now() + make_interval(hours => p_hours) end;
begin
  if v_target = v_uid then
    raise exception 'kendini banlayamazsın' using errcode = 'P0001';
  end if;
  update public.players set banned_until = v_until, ban_reason = case when v_until is null then null else p_reason end
    where id = v_target;
  -- Supabase Auth: yasakla ve açık oturumları kapat (yerel testte bu tablolar yok)
  begin
    execute 'update auth.users set banned_until = $1 where id = $2' using v_until, v_target;
    if v_until is not null then
      execute 'delete from auth.sessions where user_id = $1' using v_target;
    end if;
  exception when undefined_column or undefined_table then
    null;
  end;
  perform private.admin_log(v_uid, case when v_until is null then 'unban' else 'ban' end, v_target,
    jsonb_build_object('hours', p_hours, 'reason', p_reason));
  return v_until;
end;
$$;

create or replace function public.admin_grant_balance(p_nickname text, p_money bigint, p_gold numeric, p_reason text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(2);
  v_target uuid := private.player_by_nick(p_nickname);
  v_reason text := coalesce(nullif(trim(p_reason), ''), 'destek');
begin
  if coalesce(p_money, 0) <> 0 then
    perform private.change_balance(v_target, 'money', p_money, 'admin:' || v_reason, jsonb_build_object('by', v_uid));
  end if;
  if coalesce(p_gold, 0) <> 0 then
    perform private.change_balance(v_target, 'gold', p_gold, 'admin:' || v_reason, jsonb_build_object('by', v_uid));
  end if;
  perform private.admin_log(v_uid, 'grant_balance', v_target, jsonb_build_object('money', p_money, 'gold', p_gold, 'reason', v_reason));
  return (select jsonb_build_object('money', money, 'gold', gold) from public.players where id = v_target);
end;
$$;

create or replace function public.admin_refill(p_nickname text)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(2);
  v_target uuid := private.player_by_nick(p_nickname);
  v_energy integer;
begin
  v_energy := private.admin_refill_energy(p_nickname);
  perform private.admin_log(v_uid, 'refill_energy', v_target, null);
  return v_energy;
end;
$$;

create or replace function public.admin_set_role(p_nickname text, p_role text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(2);
  v_target uuid := private.player_by_nick(p_nickname);
begin
  if p_role not in ('player', 'moderator', 'admin') then
    raise exception 'geçersiz rol' using errcode = 'P0001';
  end if;
  if v_target = v_uid then
    raise exception 'kendi rolünü değiştiremezsin' using errcode = 'P0001';
  end if;
  update public.players set role = p_role where id = v_target;
  perform private.admin_log(v_uid, 'set_role', v_target, jsonb_build_object('role', p_role));
end;
$$;

create or replace function public.admin_set_config(p_key text, p_value numeric)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(2);
  v_old numeric;
begin
  select value into v_old from public.game_config where key = p_key for update;
  if not found then
    raise exception 'ayar bulunamadı' using errcode = 'P0001';
  end if;
  if p_value is null then
    raise exception 'değer gir' using errcode = 'P0001';
  end if;
  update public.game_config set value = p_value where key = p_key;
  perform private.admin_log(v_uid, 'set_config', null, jsonb_build_object('key', p_key, 'old', v_old, 'new', p_value));
end;
$$;

-- Oyuncu dosyası: bakiye, durum, son hareketler, bağlantılı hesaplar
create or replace function public.admin_player(p_nickname text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(1);
  v_target uuid := private.player_by_nick(p_nickname);
begin
  return (
    select jsonb_build_object(
      'nickname', p.nickname, 'role', p.role, 'level', p.level, 'money', p.money, 'gold', p.gold, 'energy', p.energy,
      'created_at', p.created_at, 'muted_until', p.muted_until, 'banned_until', p.banned_until, 'ban_reason', p.ban_reason,
      'region', (select name from public.regions where id = p.region_id),
      'last_seen', (select max(last_seen) from public.session_log where player_id = p.id),
      'reports_against', (select count(*) from public.chat_reports r join public.chat_messages m on m.id = r.message_id where m.player_id = p.id),
      'ledger', coalesce((select jsonb_agg(jsonb_build_object('at', l.created_at, 'currency', l.currency, 'amount', l.amount,
                                                              'reason', l.reason, 'balance', l.balance_after) order by l.id desc)
                          from (select * from public.ledger where player_id = p.id order by id desc limit 20) l), '[]'::jsonb),
      'linked', coalesce((select jsonb_agg(distinct jsonb_build_object('nickname', o.nickname,
                                   'same', case when s2.install_id = s1.install_id and s2.install_id <> 'bilinmiyor' then 'cihaz' else 'ip' end))
                          from public.session_log s1
                          join public.session_log s2 on s2.player_id <> s1.player_id
                            and (s2.ip_hash = s1.ip_hash or (s2.install_id = s1.install_id and s2.install_id <> 'bilinmiyor'))
                          join public.players o on o.id = s2.player_id
                          where s1.player_id = p.id), '[]'::jsonb))
    from public.players p where p.id = v_target);
end;
$$;

create or replace function public.mod_overview()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(1);
begin
  return jsonb_build_object(
    'my_role', (select role from public.players where id = v_uid),
    'stats', jsonb_build_object(
      'players', (select count(*) from public.players),
      'online_15m', (select count(distinct player_id) from public.session_log where last_seen > now() - interval '15 minutes'),
      'active_24h', (select count(distinct player_id) from public.session_log where last_seen > now() - interval '24 hours'),
      'money', (select coalesce(sum(money), 0) from public.players),
      'gold', (select coalesce(sum(gold), 0) from public.players),
      'banned', (select count(*) from public.players where banned_until > now())),
    'reports', coalesce((
      select jsonb_agg(x order by (x->>'count')::int desc, (x->>'last')::timestamptz desc)
      from (
        select jsonb_build_object('report_id', min(r.id), 'message_id', m.id, 'body', m.body, 'channel', m.channel,
                                  'author', m.nickname, 'count', count(*), 'last', max(r.created_at),
                                  'reasons', jsonb_agg(r.reason) filter (where r.reason is not null)) as x
        from public.chat_reports r join public.chat_messages m on m.id = r.message_id
        where r.resolved_at is null
        group by m.id
        limit 50) t), '[]'::jsonb),
    'actions', coalesce((
      select jsonb_agg(jsonb_build_object('at', a.created_at, 'action', a.action, 'details', a.details,
        'admin', (select nickname from public.players where id = a.admin_id),
        'target', (select nickname from public.players where id = a.target_id)) order by a.id desc)
      from (select * from public.admin_actions order by id desc limit 25) a), '[]'::jsonb),
    'config', case when private.staff_level(v_uid) >= 2 then coalesce((
      select jsonb_agg(jsonb_build_object('key', key, 'value', value, 'note', note) order by key)
      from public.game_config), '[]'::jsonb) else '[]'::jsonb end
  );
end;
$$;

-- Banlı oyuncu oyuna giremez
create or replace function public.get_me()
returns public.players
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ban timestamptz;
  v_reason text;
begin
  if (select auth.uid()) is null then
    raise exception 'giriş gerekli';
  end if;
  select banned_until, ban_reason into v_ban, v_reason from public.players where id = (select auth.uid());
  if v_ban > now() then
    raise exception 'hesabın askıya alındı (% tarihine kadar)%',
      to_char(v_ban at time zone 'Europe/Istanbul', 'DD.MM.YYYY HH24:MI'),
      coalesce(': ' || v_reason, '') using errcode = 'P0001';
  end if;
  perform private.complete_perk((select auth.uid()));
  perform private.complete_travel((select auth.uid()));
  return private.refresh_energy((select auth.uid()));
end;
$$;

create or replace function public.send_message(p_channel text, p_body text)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_body text := btrim(regexp_replace(coalesce(p_body, ''), '\s+', ' ', 'g'));
  v_nick text;
  v_last timestamptz;
  v_id bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if not (p_channel = any (public.my_chat_channels())) then
    raise exception 'bu kanala yazamazsın' using errcode = 'P0001';
  end if;
  if char_length(v_body) = 0 then
    raise exception 'mesaj boş' using errcode = 'P0001';
  end if;
  if char_length(v_body) > 300 then
    raise exception 'mesaj en fazla 300 karakter' using errcode = 'P0001';
  end if;
  select nickname into v_nick from public.players where id = v_uid for update;
  if exists (select 1 from public.players where id = v_uid and muted_until > now()) then
    raise exception 'sohbette susturuldun: % tarihine kadar',
      (select to_char(muted_until at time zone 'Europe/Istanbul', 'DD.MM HH24:MI') from public.players where id = v_uid)
      using errcode = 'P0001';
  end if;
  select max(created_at) into v_last from public.chat_messages where player_id = v_uid;
  if v_last is not null and v_last + make_interval(secs => private.cfg('chat_cooldown_sec')) > now() then
    raise exception 'biraz yavaş, % saniyede bir mesaj', private.cfg('chat_cooldown_sec') using errcode = 'P0001';
  end if;
  insert into public.chat_messages (channel, player_id, nickname, body) values (p_channel, v_uid, v_nick, v_body)
    returning id into v_id;
  return v_id;
end;
$$;

revoke all on function public.record_session(text), public.report_message(bigint, text), public.mod_delete_message(bigint),
  public.mod_resolve_report(bigint), public.mod_mute(text, integer, text), public.admin_ban(text, integer, text),
  public.admin_grant_balance(text, bigint, numeric, text), public.admin_refill(text), public.admin_set_role(text, text),
  public.admin_set_config(text, numeric), public.admin_player(text), public.mod_overview() from public, anon;
grant execute on function public.record_session(text), public.report_message(bigint, text), public.mod_delete_message(bigint),
  public.mod_resolve_report(bigint), public.mod_mute(text, integer, text), public.admin_ban(text, integer, text),
  public.admin_grant_balance(text, bigint, numeric, text), public.admin_refill(text), public.admin_set_role(text, text),
  public.admin_set_config(text, numeric), public.admin_player(text), public.mod_overview() to authenticated;
