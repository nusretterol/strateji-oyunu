-- 31: Özel mesajlar (oyuncudan oyuncuya), engelleme ve para paketlerinin 2 katına çıkarılması.
--   * Mesajı yalnızca gönderen ve alan görür (RLS). Yazma yalnızca send_dm ile.
--   * Engellenen oyuncu sana yazamaz; sen de onu engellediğin sürece ona yazamazsın.
--   * Susturulan / yasaklanan oyuncu özel mesaj da gönderemez.
--   * Spam koruması: sohbetle aynı bekleme süresi ve günde en fazla dm_new_per_day yeni kişiye ilk mesaj.

-- ── Para paketleri ×2 (henüz satış başlamadığı için SKU'lar da yeni miktara göre adlandırıldı)
update public.store_products set sku = 'money_1m',    title = '1.000.000 Para',  money = 1000000  where sku = 'money_500k';
update public.store_products set sku = 'money_2500k', title = '2.500.000 Para',  money = 2500000  where sku = 'money_1250k';
update public.store_products set sku = 'money_6m',    title = '6.000.000 Para',  money = 6000000  where sku = 'money_3m';
update public.store_products set sku = 'money_16m',   title = '16.000.000 Para', money = 16000000 where sku = 'money_8m';

insert into public.game_config (key, value) values ('dm_new_per_day', 30)
  on conflict (key) do nothing;

-- ── Tablolar
create table if not exists public.dm_messages (
  id bigint generated always as identity primary key,
  sender_id uuid not null references public.players (id) on delete cascade,
  receiver_id uuid not null references public.players (id) on delete cascade,
  body text not null check (char_length(body) between 1 and 500),
  created_at timestamptz not null default now(),
  read_at timestamptz,
  check (sender_id <> receiver_id)
);
create index if not exists dm_messages_pair_idx on public.dm_messages (least(sender_id, receiver_id), greatest(sender_id, receiver_id), id desc);
create index if not exists dm_messages_receiver_unread_idx on public.dm_messages (receiver_id) where read_at is null;
create index if not exists dm_messages_sender_idx on public.dm_messages (sender_id, created_at desc);

alter table public.dm_messages enable row level security;
drop policy if exists dm_messages_read on public.dm_messages;
create policy dm_messages_read on public.dm_messages for select to authenticated
  using ((select auth.uid()) in (sender_id, receiver_id));
revoke all on public.dm_messages from anon;
revoke insert, update, delete on public.dm_messages from authenticated;

create table if not exists public.player_blocks (
  blocker_id uuid not null references public.players (id) on delete cascade,
  blocked_id uuid not null references public.players (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);
create index if not exists player_blocks_blocked_idx on public.player_blocks (blocked_id);
alter table public.player_blocks enable row level security;
drop policy if exists player_blocks_read on public.player_blocks;
create policy player_blocks_read on public.player_blocks for select to authenticated
  using (blocker_id = (select auth.uid()));
revoke all on public.player_blocks from anon;
revoke insert, update, delete on public.player_blocks from authenticated;

-- Gelen mesajlar anlık düşsün (RLS gereği her oyuncu yalnızca kendi mesajlarını alır)
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (select 1 from pg_publication_tables where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'dm_messages') then
    alter publication supabase_realtime add table public.dm_messages;
  end if;
end;
$$;

-- ── Mesaj gönder
create or replace function public.send_dm(p_nickname text, p_body text)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_body text := btrim(regexp_replace(coalesce(p_body, ''), '[ \t]+', ' ', 'g'));
  v_to uuid;
  v_last timestamptz;
  v_new int;
  v_id bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select id into v_to from public.players where nickname_lower = lower(btrim(coalesce(p_nickname, '')));
  if v_to is null then
    raise exception 'oyuncu bulunamadı' using errcode = 'P0001';
  end if;
  if v_to = v_uid then
    raise exception 'kendine mesaj gönderemezsin' using errcode = 'P0001';
  end if;
  if char_length(v_body) = 0 then
    raise exception 'mesaj boş' using errcode = 'P0001';
  end if;
  if char_length(v_body) > 500 then
    raise exception 'mesaj en fazla 500 karakter' using errcode = 'P0001';
  end if;
  -- Aynı anda iki gönderim bekleme süresini aşmasın
  perform 1 from public.players where id = v_uid for update;
  if exists (select 1 from public.players where id = v_uid and (muted_until > now() or banned_until > now())) then
    raise exception 'şu an mesaj gönderemezsin' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.player_blocks where blocker_id = v_uid and blocked_id = v_to) then
    raise exception 'bu oyuncuyu engelledin' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.player_blocks where blocker_id = v_to and blocked_id = v_uid) then
    raise exception 'bu oyuncu mesajlarını kabul etmiyor' using errcode = 'P0001';
  end if;
  select max(created_at) into v_last from public.dm_messages where sender_id = v_uid;
  if v_last is not null and v_last + make_interval(secs => private.cfg('chat_cooldown_sec')) > now() then
    raise exception 'biraz yavaş, % saniyede bir mesaj', private.cfg('chat_cooldown_sec') using errcode = 'P0001';
  end if;
  -- Daha önce yazışılmamış birine ilk mesaj: günlük sınır
  if not exists (
    select 1 from public.dm_messages
    where (sender_id = v_uid and receiver_id = v_to) or (sender_id = v_to and receiver_id = v_uid)
  ) then
    select count(distinct receiver_id) into v_new from public.dm_messages m
    where m.sender_id = v_uid and m.created_at > now() - interval '1 day'
      and not exists (select 1 from public.dm_messages o
                      where o.sender_id = m.receiver_id and o.receiver_id = v_uid and o.created_at < m.created_at)
      and m.id = (select min(x.id) from public.dm_messages x where x.sender_id = v_uid and x.receiver_id = m.receiver_id);
    if v_new >= private.cfg('dm_new_per_day') then
      raise exception 'bugün çok fazla yeni kişiye yazdın, yarın tekrar dene' using errcode = 'P0001';
    end if;
  end if;
  insert into public.dm_messages (sender_id, receiver_id, body) values (v_uid, v_to, v_body) returning id into v_id;
  return v_id;
end;
$$;

-- ── Yazışma listesi: her kişiyle son mesaj ve okunmamış sayısı
create or replace function public.dm_conversations()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  with mine as (
    select case when m.sender_id = (select auth.uid()) then m.receiver_id else m.sender_id end as peer, m.*
    from public.dm_messages m
    where (select auth.uid()) in (m.sender_id, m.receiver_id)
  ), last as (
    select distinct on (peer) peer, id, body, created_at, sender_id from mine order by peer, id desc
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'nickname', p.nickname,
      'premium', coalesce(p.premium_until > now(), false),
      'last_body', l.body,
      'last_at', l.created_at,
      'last_mine', l.sender_id = (select auth.uid()),
      'unread', (select count(*) from public.dm_messages u where u.sender_id = l.peer and u.receiver_id = (select auth.uid()) and u.read_at is null),
      'blocked', exists (select 1 from public.player_blocks b where b.blocker_id = (select auth.uid()) and b.blocked_id = l.peer)
    ) order by l.id desc), '[]'::jsonb)
  from (select * from last order by id desc limit 100) l
  join public.players p on p.id = l.peer;
$$;

-- ── Bir kişiyle yazışma (eskiye doğru sayfalı); açınca gelenler okunmuş sayılır
create or replace function public.dm_history(p_nickname text, p_before bigint default null, p_limit integer default 50)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_peer uuid;
  v_items jsonb;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select id into v_peer from public.players where nickname_lower = lower(btrim(coalesce(p_nickname, '')));
  if v_peer is null then
    raise exception 'oyuncu bulunamadı' using errcode = 'P0001';
  end if;
  update public.dm_messages set read_at = now()
    where sender_id = v_peer and receiver_id = v_uid and read_at is null;
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'mine', sender_id = v_uid, 'body', body, 'at', created_at, 'read', read_at is not null) order by id), '[]'::jsonb)
  into v_items
  from (
    select * from public.dm_messages
    where ((sender_id = v_uid and receiver_id = v_peer) or (sender_id = v_peer and receiver_id = v_uid))
      and (p_before is null or id < p_before)
    order by id desc
    limit least(greatest(coalesce(p_limit, 50), 1), 100)
  ) x;
  return jsonb_build_object(
    'items', v_items,
    'blocked', exists (select 1 from public.player_blocks where blocker_id = v_uid and blocked_id = v_peer),
    'blocked_me', exists (select 1 from public.player_blocks where blocker_id = v_peer and blocked_id = v_uid));
end;
$$;

create or replace function public.dm_unread()
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select count(*)::int from public.dm_messages m
  where m.receiver_id = (select auth.uid()) and m.read_at is null
    and not exists (select 1 from public.player_blocks b where b.blocker_id = m.receiver_id and b.blocked_id = m.sender_id);
$$;

-- ── Engelle / engeli kaldır
create or replace function public.block_player(p_nickname text, p_block boolean default true)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_peer uuid;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select id into v_peer from public.players where nickname_lower = lower(btrim(coalesce(p_nickname, '')));
  if v_peer is null then
    raise exception 'oyuncu bulunamadı' using errcode = 'P0001';
  end if;
  if v_peer = v_uid then
    raise exception 'kendini engelleyemezsin' using errcode = 'P0001';
  end if;
  if p_block then
    if (select count(*) from public.player_blocks where blocker_id = v_uid) >= 500 then
      raise exception 'engel listen dolu' using errcode = 'P0001';
    end if;
    insert into public.player_blocks (blocker_id, blocked_id) values (v_uid, v_peer) on conflict do nothing;
    -- Engellenenin okunmamış mesajları rozeti şişirmesin
    update public.dm_messages set read_at = now() where sender_id = v_peer and receiver_id = v_uid and read_at is null;
  else
    delete from public.player_blocks where blocker_id = v_uid and blocked_id = v_peer;
  end if;
  return p_block;
end;
$$;

create or replace function public.is_blocked(p_nickname text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.player_blocks b join public.players p on p.id = b.blocked_id
    where b.blocker_id = (select auth.uid()) and p.nickname_lower = lower(btrim(coalesce(p_nickname, ''))));
$$;

revoke all on function public.send_dm(text, text), public.dm_conversations(), public.dm_history(text, bigint, integer),
  public.dm_unread(), public.block_player(text, boolean), public.is_blocked(text) from public, anon;
grant execute on function public.send_dm(text, text), public.dm_conversations(), public.dm_history(text, bigint, integer),
  public.dm_unread(), public.block_player(text, boolean), public.is_blocked(text) to authenticated;
