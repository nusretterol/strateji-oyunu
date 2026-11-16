-- Telefon bildirimleri: oyun kapalıyken önemli olaylar Expo push servisiyle telefona gider.
-- Akış: bildirim / özel mesaj → private.push_queue → cron (15 sn) → Expo push API (pg_net) → makbuz kontrolü.

do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_net')
     and not exists (select 1 from pg_extension where extname = 'pg_net') then
    create extension pg_net;
  end if;
end;
$$;

-- ── Cihaz anahtarları (bir oyuncunun birden çok telefonu olabilir)
create table if not exists public.push_tokens (
  token text primary key check (char_length(token) between 20 and 200),
  player_id uuid not null references public.players (id) on delete cascade,
  lang text not null default 'tr' check (lang in ('tr', 'en')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists push_tokens_player_idx on public.push_tokens (player_id, updated_at desc);
alter table public.push_tokens enable row level security;
revoke all on public.push_tokens from anon, authenticated;

create table if not exists private.push_queue (
  id bigint generated always as identity primary key,
  player_id uuid not null references public.players (id) on delete cascade,
  title text not null,
  body text not null,
  data jsonb not null default '{}'::jsonb,
  collapse text not null,
  created_at timestamptz not null default now(),
  sent_at timestamptz
);
create index if not exists push_queue_unsent_idx on private.push_queue (id) where sent_at is null;
create index if not exists push_queue_collapse_idx on private.push_queue (player_id, collapse, created_at desc);

create table if not exists private.push_batches (
  request_id bigint primary key,
  tokens text[] not null,
  created_at timestamptz not null default now()
);

-- ── Cihaz kaydı
create or replace function public.register_push_token(p_token text, p_lang text default 'tr')
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null or not exists (select 1 from public.players where id = v_uid) then
    raise exception 'giriş gerekli';
  end if;
  if p_token is null or p_token !~ '^Expo(nent)?PushToken\[[A-Za-z0-9_-]{10,180}\]$' then
    raise exception 'geçersiz cihaz anahtarı' using errcode = 'P0001';
  end if;
  -- Aynı telefon başka hesaba geçtiyse anahtar yeni hesaba taşınır
  insert into public.push_tokens (token, player_id, lang)
  values (p_token, v_uid, case when p_lang = 'en' then 'en' else 'tr' end)
  on conflict (token) do update set player_id = excluded.player_id, lang = excluded.lang, updated_at = now();
  -- Oyuncu başına en fazla 5 cihaz
  delete from public.push_tokens
  where player_id = v_uid
    and token not in (select token from public.push_tokens where player_id = v_uid order by updated_at desc limit 5);
end;
$$;

create or replace function public.unregister_push_token(p_token text)
returns void
language sql
security definer
set search_path = ''
as $$
  delete from public.push_tokens where token = p_token and player_id = (select auth.uid());
$$;

-- Bildirim tercihine 'push' (telefon bildirimleri) ve 'dm' (özel mesaj bildirimi) eklendi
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
  if p_category not in ('market', 'war', 'politics', 'press', 'push', 'dm') then
    raise exception 'geçersiz kategori' using errcode = 'P0001';
  end if;
  update public.players set notify_prefs = notify_prefs || jsonb_build_object(p_category, p_on)
    where id = v_uid returning notify_prefs into v_prefs;
  return v_prefs;
end;
$$;

-- ── Bildirim metni (sunucuda; oyuncunun telefon dilinde)
create or replace function private.push_text(p_kind text, p jsonb, p_lang text)
returns table (title text, body text)
language plpgsql
immutable
set search_path = ''
as $$
declare
  en boolean := p_lang = 'en';
  r text := coalesce(p ->> 'region', '');
  s text := coalesce(p ->> 'state', '');
  g text := coalesce(p ->> 'gold', '0');
  v_rank text[] := array['Er', 'Çavuş', 'Teğmen', 'Yüzbaşı', 'Albay'];
  v_rank_en text[] := array['Private', 'Sergeant', 'Lieutenant', 'Captain', 'Colonel'];
  v_stat text := case p ->> 'stat'
    when 'strength' then case when en then 'Strength' else 'Güç' end
    when 'education' then case when en then 'Education' else 'Eğitim' end
    when 'endurance' then case when en then 'Endurance' else 'Dayanıklılık' end
    else '' end;
begin
  case p_kind
    when 'war_attacked' then
      if p ->> 'kind' = 'revolution' then
        title := case when en then 'Revolution!' else 'Devrim!' end;
        body := case when en then format('A revolution started in %s! Defend your state.', r) else format('%s ilinde devrim başladı! Devletini savun.', r) end;
      else
        title := case when en then 'Under attack!' else 'Saldırı var!' end;
        body := case when en then format('%s is under attack! Get to the front.', r) else format('%s iline saldırı var! Cepheye koş.', r) end;
      end if;
    when 'ally_attacked' then
      title := case when en then 'Ally under attack' else 'Müttefik saldırı altında' end;
      body := case when en then format('Our ally %s is under attack: %s. Help them!', p ->> 'ally', r)
              else format('Müttefikimiz %s saldırı altında: %s. Yardıma koş!', p ->> 'ally', r) end;
    when 'army_order' then
      title := case when en then 'New army order' else 'Yeni ordu emri' end;
      body := case when en then format('%s set a new target: %s · %s', p ->> 'army', coalesce(nullif(r, ''), 'Training war'), case when p ->> 'side' = 'defender' then 'defend' else 'attack' end)
              else format('%s yeni hedef gösterdi: %s · %s', p ->> 'army', coalesce(nullif(r, ''), 'Eğitim savaşı'), case when p ->> 'side' = 'defender' then 'savun' else 'saldır' end) end;
    when 'war_end' then
      title := case when en then 'War over' else 'Savaş bitti' end;
      body := case
        when (p ->> 'won')::boolean then case when en then format('You won the war for %s!', r) else format('%s savaşını kazandınız!', r) end
        else case when en then format('You lost the war for %s.', r) else format('%s savaşını kaybettiniz.', r) end end;
    when 'war_reward' then
      title := case when en then 'War reward' else 'Savaş ödülü' end;
      body := case when en then format('Top %s in damage at %s · +%s gold', p ->> 'rank', r, g) else format('%s savaşında en çok vuranlar arasında %s. oldun · +%s altın', r, p ->> 'rank', g) end;
    when 'law_vote' then
      title := case when en then 'Your vote is needed' else 'Oylaman bekleniyor' end;
      body := coalesce(p ->> 'title', '');
    when 'law_result' then
      title := case when en then 'Law result' else 'Kanun sonucu' end;
      body := case when en then format('Your law was %s: %s', case p ->> 'status' when 'passed' then 'passed' when 'rejected' then 'rejected' else 'not applied' end, p ->> 'title')
              else format('Önerdiğin kanun %s: %s', case p ->> 'status' when 'passed' then 'kabul edildi' when 'rejected' then 'reddedildi' else 'uygulanamadı' end, p ->> 'title') end;
    when 'deputy' then
      title := case when en then 'You are in parliament' else 'Meclise girdin' end;
      body := case when en then 'You can now propose and vote on laws.' else 'Artık kanun önerip oylayabilirsin.' end;
    when 'president' then
      title := case when en then 'President!' else 'Başkan oldun!' end;
      body := case when en then format('You are now president of %s!', s) else format('%s başkanı oldun!', s) end;
    when 'impeached' then
      title := case when en then 'Impeached' else 'Görevden alındın' end;
      body := case when en then format('Parliament impeached you as president of %s.', s) else format('Meclis gensoruyla seni %s başkanlığından düşürdü.', s) end;
    when 'impeachment_passed' then
      title := case when en then 'Impeachment passed' else 'Gensoru kabul edildi' end;
      body := case when en then format('%s was removed. A new presidential election has started.', p ->> 'leader') else format('%s görevden alındı. Yeni başkanlık seçimi başladı.', p ->> 'leader') end;
    when 'gov_form_changed' then
      title := case when en then 'New form of government' else 'Yeni yönetim biçimi' end;
      body := format('%s: %s', s, case p ->> 'form'
        when 'parliamentary' then case when en then 'Parliamentary system' else 'Parlamenter sistem' end
        when 'dictatorship' then case when en then 'Dictatorship' else 'Diktatörlük' end
        else case when en then 'Presidential system' else 'Başkanlık sistemi' end end);
    when 'treaty_offer' then
      title := case when en then 'Treaty offer' else 'Antlaşma önerisi' end;
      body := case when en then format('%s proposes a %s.', s, case when p ->> 'kind' = 'peace' then 'peace treaty' else 'military alliance' end)
              else format('%s %s öneriyor.', s, case when p ->> 'kind' = 'peace' then 'barış antlaşması' else 'askeri ittifak' end) end;
    when 'treaty_signed' then
      title := case when en then 'Treaty signed' else 'Antlaşma imzalandı' end;
      body := case when en then format('%s with %s (%s days).', case when p ->> 'kind' = 'peace' then 'Peace treaty' else 'Military alliance' end, s, p ->> 'days')
              else format('%s ile %s (%s gün).', s, case when p ->> 'kind' = 'peace' then 'barış antlaşması imzalandı' else 'askeri ittifak kuruldu' end, p ->> 'days') end;
    when 'stat_done' then
      title := case when en then 'Training finished' else 'Eğitim bitti' end;
      body := case when en then format('%s training finished · Lv %s', v_stat, p ->> 'level') else format('%s eğitimin bitti · Sv %s', v_stat, p ->> 'level') end;
    when 'tournament_reward' then
      title := case when en then 'Weekly tournament' else 'Haftalık turnuva' end;
      body := case when en then format('You placed %s · +%s gold', p ->> 'rank', g) else format('%s. oldun · +%s altın', p ->> 'rank', g) end;
    when 'article_reward', 'article_week' then
      title := case when en then 'Your article' else 'Makalen' end;
      body := case when en then format('+%s gold: %s', g, p ->> 'title') else format('+%s altın: %s', g, p ->> 'title') end;
    when 'article_new' then
      title := coalesce(p ->> 'paper', '');
      body := coalesce(p ->> 'title', '');
    when 'article_comment' then
      title := case when en then 'New comment' else 'Yeni yorum' end;
      body := case when en then format('%s commented on: %s', p ->> 'by', p ->> 'title') else format('%s makalene yorum yaptı: %s', p ->> 'by', p ->> 'title') end;
    when 'invite_joined' then
      title := case when en then 'Invite accepted' else 'Davetin kabul edildi' end;
      body := case when en then format('%s joined with your invite!', p ->> 'nickname') else format('%s davetini kabul etti!', p ->> 'nickname') end;
    when 'invite_reward' then
      title := case when en then 'Invite reward' else 'Davet ödülü' end;
      body := format('+%s %s', g, case when en then 'gold' else 'altın' end);
    when 'party_payout' then
      title := coalesce(p ->> 'party', '');
      body := case when en then 'You received a payment from the party treasury.' else 'Parti kasasından ödeme aldın.' end;
    when 'army_rank' then
      title := coalesce(p ->> 'army', '');
      body := case when en then format('Your new rank: %s', v_rank_en[(p ->> 'rank')::int]) else format('Yeni rütben: %s', v_rank[(p ->> 'rank')::int]) end;
    else
      return; -- pazar satışları gibi sık olaylar telefona gitmez, oyun içinde görünür
  end case;
  return next;
end;
$$;

-- ── Kuyruğa ekleme (tek yer): telefon bildirimi kapalıysa ya da cihazı yoksa hiçbir şey yapmaz.
-- Aynı konudaki bildirimler 3 dakikada bir kez gider (ör. aynı kişiden art arda mesajlar).
create or replace function private.enqueue_push(p_player uuid, p_kind text, p_params jsonb, p_route text, p_collapse text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_lang text;
  v_title text;
  v_body text;
begin
  select t.lang into v_lang from public.push_tokens t where t.player_id = p_player order by t.updated_at desc limit 1;
  if v_lang is null then
    return;
  end if;
  if exists (select 1 from public.players where id = p_player and notify_prefs ->> 'push' = 'false') then
    return;
  end if;
  if exists (select 1 from private.push_queue q
             where q.player_id = p_player and q.collapse = p_collapse and q.created_at > now() - interval '3 minutes') then
    return;
  end if;
  select x.title, x.body into v_title, v_body from private.push_text(p_kind, p_params, v_lang) x;
  if v_body is null or v_body = '' then
    return;
  end if;
  insert into private.push_queue (player_id, title, body, data, collapse)
  values (p_player, left(coalesce(nullif(v_title, ''), 'Bildirim'), 80), left(v_body, 240),
          jsonb_build_object('route', p_route, 'kind', p_kind), p_collapse);
end;
$$;

create or replace function private.trg_push_notification()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.enqueue_push(new.player_id, new.kind, new.params, new.route,
    new.kind || ':' || coalesce(new.params ->> 'region', new.params ->> 'title', new.params ->> 'state', ''));
  return null;
end;
$$;
drop trigger if exists trg_push_notification on public.notifications;
create trigger trg_push_notification after insert on public.notifications
  for each row execute function private.trg_push_notification();

create or replace function private.trg_push_dm()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_from text;
  v_lang text;
begin
  if exists (select 1 from public.players where id = new.receiver_id and notify_prefs ->> 'dm' = 'false') then
    return null;
  end if;
  select nickname into v_from from public.players where id = new.sender_id;
  select t.lang into v_lang from public.push_tokens t where t.player_id = new.receiver_id order by t.updated_at desc limit 1;
  if v_lang is null or exists (select 1 from public.players where id = new.receiver_id and notify_prefs ->> 'push' = 'false')
     or exists (select 1 from private.push_queue q where q.player_id = new.receiver_id and q.collapse = 'dm:' || new.sender_id
                and q.created_at > now() - interval '3 minutes') then
    return null;
  end if;
  insert into private.push_queue (player_id, title, body, data, collapse)
  values (new.receiver_id, v_from, left(private.mask_text(new.body), 200),
          jsonb_build_object('route', '/sohbet?dm=' || v_from, 'kind', 'dm'), 'dm:' || new.sender_id);
  return null;
end;
$$;
drop trigger if exists trg_push_dm on public.dm_messages;
create trigger trg_push_dm after insert on public.dm_messages
  for each row execute function private.trg_push_dm();

-- ── Gönderim: kuyruktaki iletileri 99'luk paketlerle Expo'ya yollar
create or replace function private.push_flush()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_ids bigint[];
  v_msgs jsonb;
  v_tokens text[];
  v_req bigint;
  v_sent integer := 0;
  v_round integer := 0;
begin
  if not exists (select 1 from pg_extension where extname = 'pg_net') then
    return 0;
  end if;
  update private.push_queue q set sent_at = now()
  where q.sent_at is null and not exists (select 1 from public.push_tokens t where t.player_id = q.player_id);
  loop
    v_round := v_round + 1;
    exit when v_round > 10;
    with picked as (
      select q.id, q.title, q.body, q.data, t.token
      from (select * from private.push_queue where sent_at is null order by id limit 40 for update skip locked) q
      join public.push_tokens t on t.player_id = q.player_id
      order by q.id
      limit 99
    )
    select array_agg(distinct id), jsonb_agg(jsonb_build_object(
             'to', token, 'title', title, 'body', body, 'data', data,
             'sound', 'default', 'channelId', 'oyun', 'priority', 'high')),
           array_agg(token order by id)
      into v_ids, v_msgs, v_tokens
    from picked;
    exit when v_msgs is null;
    update private.push_queue set sent_at = now() where id = any (v_ids);
    execute 'select net.http_post(url := $1, body := $2, headers := $3, timeout_milliseconds := 10000)'
      into v_req
      using 'https://exp.host/--/api/v2/push/send', v_msgs,
            '{"Content-Type": "application/json", "Accept": "application/json"}'::jsonb;
    insert into private.push_batches (request_id, tokens) values (v_req, v_tokens);
    v_sent := v_sent + jsonb_array_length(v_msgs);
  end loop;
  -- Eski kayıtlar
  delete from private.push_queue where created_at < now() - interval '2 days';
  return v_sent;
end;
$$;

-- Makbuz: Expo "DeviceNotRegistered" dediyse (uygulama silinmiş) anahtar silinir
create or replace function private.push_receipts()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  b record;
  v_body jsonb;
  v_text text;
  v_dead integer := 0;
  i integer;
begin
  if not exists (select 1 from pg_extension where extname = 'pg_net') then
    return 0;
  end if;
  for b in select * from private.push_batches order by request_id limit 50 loop
    execute 'select content::text from net._http_response where id = $1' into v_text using b.request_id;
    if v_text is null then
      if b.created_at < now() - interval '10 minutes' then
        delete from private.push_batches where request_id = b.request_id;
      end if;
      continue;
    end if;
    begin
      v_body := v_text::jsonb;
      for i in 0 .. coalesce(jsonb_array_length(v_body -> 'data'), 0) - 1 loop
        if v_body -> 'data' -> i -> 'details' ->> 'error' = 'DeviceNotRegistered' then
          delete from public.push_tokens where token = b.tokens[i + 1];
          v_dead := v_dead + 1;
        end if;
      end loop;
    exception when others then
      null;
    end;
    delete from private.push_batches where request_id = b.request_id;
  end loop;
  return v_dead;
end;
$$;

revoke all on function private.push_text(text, jsonb, text), private.enqueue_push(uuid, text, jsonb, text, text),
  private.trg_push_notification(), private.trg_push_dm(), private.push_flush(), private.push_receipts()
  from public, anon, authenticated;
revoke all on function public.register_push_token(text, text), public.unregister_push_token(text) from public, anon;
grant execute on function public.register_push_token(text, text), public.unregister_push_token(text) to authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('push-send', '15 seconds', 'select private.push_flush(); select private.push_receipts();');
  end if;
end;
$$;
