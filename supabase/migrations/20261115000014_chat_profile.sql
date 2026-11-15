-- =====================================================================
-- Sohbet ve oyuncu profili
--   Kanallar: 'world' (herkes), 'state:<id>' (vatandaşlar), 'party:<id>' (üyeler),
--   'army:<id>' (askerler). Okuma RLS ile kanala üye olanlara açık; yazma send_message()
--   ile (en fazla 300 karakter, chat_cooldown_sec'te bir mesaj).
--   Mesajlar Supabase Realtime ile anlık iletilir.
-- =====================================================================

create table public.chat_messages (
  id bigint generated always as identity primary key,
  channel text not null check (channel ~ '^(world|state:[0-9]+|party:[0-9]+|army:[0-9]+)$'),
  player_id uuid references public.players (id) on delete set null,
  nickname text not null,
  body text not null check (char_length(body) between 1 and 300),
  created_at timestamptz not null default now()
);
create index chat_messages_channel_idx on public.chat_messages (channel, id desc);
create index chat_messages_player_idx on public.chat_messages (player_id, created_at desc);

-- Oyuncunun okuyabildiği kanallar
create or replace function public.my_chat_channels()
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select array_remove(array[
    'world',
    (select 'state:' || g.state_id from public.players p join public.regions g on g.id = p.home_region_id
       where p.id = (select auth.uid()) and g.state_id is not null),
    (select 'party:' || m.party_id from public.party_members m where m.player_id = (select auth.uid())),
    (select 'army:' || a.army_id from public.army_members a where a.player_id = (select auth.uid()))
  ], null);
$$;
revoke all on function public.my_chat_channels() from public, anon;
grant execute on function public.my_chat_channels() to authenticated;

alter table public.chat_messages enable row level security;
create policy chat_messages_read on public.chat_messages for select to authenticated
  using (array[channel] <@ (select public.my_chat_channels()));
revoke insert, update, delete on public.chat_messages from anon, authenticated;
revoke all on public.chat_messages from anon;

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
  select max(created_at) into v_last from public.chat_messages where player_id = v_uid;
  if v_last is not null and v_last + make_interval(secs => private.cfg('chat_cooldown_sec')) > now() then
    raise exception 'biraz yavaş, % saniyede bir mesaj', private.cfg('chat_cooldown_sec') using errcode = 'P0001';
  end if;
  insert into public.chat_messages (channel, player_id, nickname, body) values (p_channel, v_uid, v_nick, v_body)
    returning id into v_id;
  return v_id;
end;
$$;

-- Kanalın son mesajları (eskiden yeniye)
create or replace function public.chat_history(p_channel text, p_limit integer default 60)
returns setof public.chat_messages
language sql
stable
security definer
set search_path = ''
as $$
  select * from (
    select * from public.chat_messages
    where channel = p_channel and p_channel = any (public.my_chat_channels())
    order by id desc
    limit least(greatest(coalesce(p_limit, 60), 1), 200)
  ) t order by id;
$$;

-- Oyuncu profili: herkese açık bilgiler (bakiye ve enerji gizli)
create or replace function public.player_profile(p_nickname text)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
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
    'war_damage', coalesce((select sum(damage) from public.war_damage d where d.player_id = p.id), 0),
    'factories', (select count(*) from public.factories f where f.owner_id = p.id),
    'workplace', (select f.name from public.factories f where f.id = p.factory_id),
    'is_me', p.id = (select auth.uid()))
  from public.players p
  join public.regions h on h.id = p.home_region_id
  join public.regions l on l.id = p.region_id
  where p.nickname_lower = lower(trim(p_nickname));
$$;

revoke all on function public.send_message(text, text), public.chat_history(text, integer), public.player_profile(text) from public, anon;
grant execute on function public.send_message(text, text), public.chat_history(text, integer), public.player_profile(text) to authenticated;

insert into public.game_config (key, value, note) values
  ('chat_cooldown_sec', 3, 'iki sohbet mesajı arası en az süre')
on conflict (key) do update set value = excluded.value, note = excluded.note;

-- Anlık iletim (Supabase'de yayın varsa)
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    alter publication supabase_realtime add table public.chat_messages;
  end if;
end $$;
