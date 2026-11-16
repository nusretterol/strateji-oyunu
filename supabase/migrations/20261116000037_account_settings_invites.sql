-- 37: Hesap silme, bildirim tercihleri, geri bildirim ve davet sistemi.
--   * delete_my_account: oyuncu kullanıcı adını yazarak hesabını kalıcı siler (Google Play şartı).
--     Partisi/ordusu başka üyeye geçer, fabrikaları devlete kalır, mesaj ve yazıları silinir.
--   * Bildirim tercihleri: kapatılan kategorideki bildirimler hiç yazılmaz (tetikleyici süzer).
--   * Geri bildirim: hata/öneri yönetim paneline düşer.
--   * Davet: davet kodu kullanıcı adıdır. Yeni oyuncu ilk invite_redeem_days gün içinde kodu girer;
--     invite_level seviyesine gelince iki taraf da altın alır. Aynı cihaz/ağdan gelen davet kabul edilmez.

insert into public.game_config (key, value, note) values
  ('invite_redeem_days', 3, 'davet kodunun girilebileceği gün sayısı (kayıttan sonra)'),
  ('invite_level', 10, 'davet ödülü için davet edilenin ulaşması gereken seviye'),
  ('invite_gold_inviter', 50, 'davet edene ödül (altın)'),
  ('invite_gold_invitee', 25, 'davet edilene ödül (altın)'),
  ('invite_max_rewards', 50, 'bir oyuncunun en fazla kaç davetten ödül alacağı')
on conflict (key) do nothing;

alter table public.players
  add column if not exists notify_prefs jsonb not null default '{}'::jsonb,
  add column if not exists invited_by uuid references public.players (id) on delete set null,
  add column if not exists invited_at timestamptz,
  add column if not exists invite_rewarded boolean not null default false;
create index if not exists players_invited_by_idx on public.players (invited_by);

-- ── Bildirim tercihleri
create or replace function private.notify_category(p_kind text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when p_kind in ('market_sold', 'market_bought') then 'market'
    when p_kind in ('war_end', 'war_reward', 'war_attacked', 'army_order', 'ally_attacked') then 'war'
    when p_kind in ('law_vote', 'law_result', 'deputy', 'president', 'treaty_offer', 'treaty_signed', 'treaty_ended') then 'politics'
    when p_kind in ('article_new', 'article_comment', 'article_reward', 'article_week') then 'press'
    else 'other'
  end;
$$;

create or replace function private.trg_filter_notification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  -- Ödül bildirimleri ('other' ve ödül türleri) her zaman gider; kapatılan kategoriler yazılmaz
  if new.kind not in ('war_reward', 'article_reward', 'article_week', 'tournament_reward', 'invite_reward')
     and exists (select 1 from public.players p
                 where p.id = new.player_id and (p.notify_prefs ->> private.notify_category(new.kind)) = 'false') then
    return null;
  end if;
  return new;
end;
$$;
drop trigger if exists notifications_filter on public.notifications;
create trigger notifications_filter before insert on public.notifications
  for each row execute function private.trg_filter_notification();

create or replace function public.set_notify_pref(p_category text, p_on boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_prefs jsonb;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if p_category not in ('market', 'war', 'politics', 'press') then
    raise exception 'geçersiz kategori' using errcode = 'P0001';
  end if;
  update public.players set notify_prefs = notify_prefs || jsonb_build_object(p_category, p_on)
    where id = v_uid returning notify_prefs into v_prefs;
  return v_prefs;
end;
$$;

-- ── Geri bildirim
create table if not exists public.feedback (
  id bigint generated always as identity primary key,
  player_id uuid references public.players (id) on delete set null,
  kind text not null check (kind in ('bug', 'idea', 'other')),
  body text not null check (char_length(body) between 5 and 1000),
  app_info text check (char_length(app_info) <= 200),
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  resolved_by uuid references public.players (id) on delete set null
);
create index if not exists feedback_open_idx on public.feedback (created_at) where resolved_at is null;
create index if not exists feedback_player_idx on public.feedback (player_id, created_at desc);
create index if not exists feedback_resolver_idx on public.feedback (resolved_by);
alter table public.feedback enable row level security;
revoke all on public.feedback from anon, authenticated;

create or replace function public.send_feedback(p_kind text, p_body text, p_app_info text default null)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_body text := btrim(coalesce(p_body, ''));
  v_id bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if p_kind not in ('bug', 'idea', 'other') then
    raise exception 'geri bildirim türü seç' using errcode = 'P0001';
  end if;
  if char_length(v_body) < 5 then
    raise exception 'biraz daha ayrıntı yaz' using errcode = 'P0001';
  end if;
  if (select count(*) from public.feedback where player_id = v_uid and created_at > now() - interval '1 day') >= 10 then
    raise exception 'bugün yeterince geri bildirim gönderdin, teşekkürler' using errcode = 'P0001';
  end if;
  insert into public.feedback (player_id, kind, body, app_info)
    values (v_uid, p_kind, left(v_body, 1000), left(p_app_info, 200))
    returning id into v_id;
  return v_id;
end;
$$;

create or replace function public.mod_feedback()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(1);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', f.id, 'kind', f.kind, 'body', f.body, 'app_info', f.app_info, 'at', f.created_at,
                                        'nickname', (select nickname from public.players where id = f.player_id)) order by f.created_at)
    from (select * from public.feedback where resolved_at is null order by created_at limit 100) f), '[]'::jsonb);
end;
$$;

create or replace function public.mod_resolve_feedback(p_id bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(1);
begin
  update public.feedback set resolved_at = now(), resolved_by = v_uid where id = p_id and resolved_at is null;
end;
$$;

-- ── Davet
create or replace function public.redeem_invite(p_code text)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  me public.players;
  v_inviter public.players;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into me from public.players where id = v_uid for update;
  if me.invited_by is not null then
    raise exception 'zaten bir davet kodu kullandın' using errcode = 'P0001';
  end if;
  if me.created_at + make_interval(days => private.cfg('invite_redeem_days')::integer) < now() then
    raise exception 'davet kodu yalnızca kayıttan sonraki % gün içinde girilebilir', private.cfg('invite_redeem_days')::integer
      using errcode = 'P0001';
  end if;
  select * into v_inviter from public.players where nickname_lower = lower(btrim(coalesce(p_code, '')));
  if not found then
    raise exception 'davet kodu bulunamadı' using errcode = 'P0001';
  end if;
  if v_inviter.id = v_uid then
    raise exception 'kendi davet kodunu kullanamazsın' using errcode = 'P0001';
  end if;
  if v_inviter.invited_by = v_uid then
    raise exception 'davet ettiğin kişinin kodunu kullanamazsın' using errcode = 'P0001';
  end if;
  -- Aynı cihaz ya da ağdan açılmış hesaplar birbirini davet edemez
  if exists (select 1 from public.session_log a join public.session_log b
               on (a.ip_hash = b.ip_hash or (a.install_id = b.install_id and a.install_id <> 'bilinmiyor'))
             where a.player_id = v_uid and b.player_id = v_inviter.id) then
    raise exception 'aynı cihaz ya da ağdan davet kabul edilmez' using errcode = 'P0001';
  end if;
  update public.players set invited_by = v_inviter.id, invited_at = now() where id = v_uid;
  perform private.notify(v_inviter.id, 'invite_joined', jsonb_build_object('nickname', me.nickname,
    'level', private.cfg('invite_level')), '/ayarlar');
  -- Zaten eşiği geçmişse hemen öde
  if me.level >= private.cfg('invite_level') then
    perform private.pay_invite(v_uid);
  end if;
  return v_inviter.nickname;
end;
$$;

create or replace function private.pay_invite(p_player uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  me public.players;
  v_count integer;
begin
  select * into me from public.players where id = p_player for update;
  if me.invited_by is null or me.invite_rewarded then
    return;
  end if;
  update public.players set invite_rewarded = true where id = me.id;
  perform private.change_balance(me.id, 'gold', private.cfg('invite_gold_invitee'), 'invite_reward', jsonb_build_object('role', 'invitee'));
  perform private.notify(me.id, 'invite_reward', jsonb_build_object('gold', private.cfg('invite_gold_invitee'),
    'nickname', (select nickname from public.players where id = me.invited_by)), '/ayarlar');
  select count(*) into v_count from public.players where invited_by = me.invited_by and invite_rewarded and id <> me.id;
  if v_count < private.cfg('invite_max_rewards') then
    perform private.change_balance(me.invited_by, 'gold', private.cfg('invite_gold_inviter'), 'invite_reward',
      jsonb_build_object('role', 'inviter', 'invitee', me.id));
    perform private.notify(me.invited_by, 'invite_reward', jsonb_build_object('gold', private.cfg('invite_gold_inviter'),
      'nickname', me.nickname), '/ayarlar');
  end if;
end;
$$;

create or replace function private.trg_invite_level()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.invited_by is not null and not new.invite_rewarded
     and new.level >= private.cfg('invite_level') and old.level < private.cfg('invite_level') then
    perform private.pay_invite(new.id);
  end if;
  return null;
end;
$$;
drop trigger if exists players_invite_level on public.players;
create trigger players_invite_level after update of level on public.players
  for each row when (new.invited_by is not null and not new.invite_rewarded and new.level > old.level)
  execute function private.trg_invite_level();

create or replace function public.settings_overview()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  me public.players;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into me from public.players where id = v_uid;
  return jsonb_build_object(
    'nickname', me.nickname,
    'notify_prefs', me.notify_prefs,
    'invite', jsonb_build_object(
      'code', me.nickname,
      'level', private.cfg('invite_level'),
      'gold_inviter', private.cfg('invite_gold_inviter'),
      'gold_invitee', private.cfg('invite_gold_invitee'),
      'redeem_until', case when me.invited_by is null
                           then me.created_at + make_interval(days => private.cfg('invite_redeem_days')::integer) end,
      'invited_by', (select nickname from public.players where id = me.invited_by),
      'rewarded', me.invite_rewarded,
      'friends', coalesce((select jsonb_agg(jsonb_build_object('nickname', p.nickname, 'level', p.level, 'rewarded', p.invite_rewarded)
                                            order by p.invited_at desc)
                           from (select * from public.players where invited_by = v_uid order by invited_at desc limit 50) p), '[]'::jsonb),
      'total', (select count(*) from public.players where invited_by = v_uid)));
end;
$$;

-- ── Hesap silme
create or replace function public.delete_my_account(p_confirm text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  me public.players;
  v_party bigint;
  v_army bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into me from public.players where id = v_uid for update;
  if not found then
    raise exception 'hesap bulunamadı' using errcode = 'P0001';
  end if;
  if lower(btrim(coalesce(p_confirm, ''))) <> me.nickname_lower then
    raise exception 'onay için kullanıcı adını aynen yaz' using errcode = 'P0001';
  end if;
  -- Parti ve ordudan çık: liderlik/komutanlık başka üyeye geçer, boş kalan silinir
  delete from public.party_members where player_id = v_uid returning party_id into v_party;
  if v_party is not null then
    perform private.party_after_leave(v_party);
  end if;
  delete from public.army_members where player_id = v_uid returning army_id into v_army;
  if v_army is not null then
    perform private.army_after_leave(v_army);
  end if;
  -- Kişisel içerik: sohbet mesajları (diğerleri bağlı tablolardan kendiliğinden silinir)
  delete from public.chat_messages where player_id = v_uid;
  delete from public.feedback where player_id = v_uid;
  insert into public.admin_actions (admin_id, action, target_id, details)
    values (null, 'account_deleted', null, jsonb_build_object('account_age_days', extract(day from now() - me.created_at)::int));
  -- Oyuncu satırı ve giriş hesabı (oturumlar dahil)
  delete from public.players where id = v_uid;
  delete from auth.users where id = v_uid;
end;
$$;

revoke all on function private.notify_category(text), private.trg_filter_notification(), private.pay_invite(uuid),
  private.trg_invite_level() from public, anon, authenticated;
revoke all on function public.set_notify_pref(text, boolean), public.send_feedback(text, text, text), public.mod_feedback(),
  public.mod_resolve_feedback(bigint), public.redeem_invite(text), public.settings_overview(), public.delete_my_account(text)
  from public, anon;
grant execute on function public.set_notify_pref(text, boolean), public.send_feedback(text, text, text), public.mod_feedback(),
  public.mod_resolve_feedback(bigint), public.redeem_invite(text), public.settings_overview(), public.delete_my_account(text)
  to authenticated;
