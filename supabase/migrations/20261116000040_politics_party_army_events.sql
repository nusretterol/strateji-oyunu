-- 40: Beta paketi B.
--   * Gensoru (yalnız başkanlık sisteminde) ve yönetim biçimi değişikliği: ikisi de üçte iki çoğunluk ister.
--     Başkanlık: seçimle başkan. Parlamenter: başkanlık seçimi yok, en büyük partinin genel başkanı devletin başı.
--     Diktatörlük: seçim yok; kanunu yalnız lider önerir ve hemen yürürlüğe girer (devrimle devrilir).
--   * Parti kasası: üyeler bağış yapar, genel başkan üyelere ödeme yapar; hareketler kayıtlı.
--   * Ordu rütbeleri (1 Er … 5 Albay): komutan verir; yüzbaşı (4) ve üstü emir verebilir.
--   * Etkinlikler: süreli XP / maaş / savaş hasarı çarpanı; yönetici başlatır, otomatik duyurulur.

alter table public.laws drop constraint if exists laws_kind_check;
alter table public.laws add constraint laws_kind_check
  check (kind in ('war', 'tax', 'build', 'develop', 'transfer', 'treaty', 'treaty_accept', 'treaty_end', 'impeach', 'gov_form'));

-- ── Etkinlikler
create table if not exists public.game_events (
  id bigint generated always as identity primary key,
  kind text not null check (kind in ('xp', 'wage', 'damage')),
  multiplier numeric not null check (multiplier > 1 and multiplier <= 3),
  title text not null,
  starts_at timestamptz not null default now(),
  ends_at timestamptz not null,
  created_by uuid references public.players (id) on delete set null,
  created_at timestamptz not null default now(),
  check (ends_at > starts_at)
);
create index if not exists game_events_ends_idx on public.game_events (ends_at desc);
create index if not exists game_events_creator_idx on public.game_events (created_by);
alter table public.game_events enable row level security;
revoke all on public.game_events from anon, authenticated;

create or replace function private.event_mult(p_kind text)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(max(multiplier), 1) from public.game_events
  where kind = p_kind and starts_at <= now() and ends_at > now();
$$;

create or replace function public.active_events()
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'multiplier', multiplier, 'title', title,
                                               'starts_at', starts_at, 'ends_at', ends_at, 'active', starts_at <= now())
                            order by starts_at), '[]'::jsonb)
  from public.game_events
  where ends_at > now() and starts_at < now() + interval '2 days' and (select auth.uid()) is not null;
$$;

create or replace function public.admin_create_event(p_kind text, p_multiplier numeric, p_hours integer, p_start_in_hours integer default 0)
returns bigint
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(2);
  v_start timestamptz := now() + make_interval(hours => greatest(coalesce(p_start_in_hours, 0), 0));
  v_end timestamptz;
  v_title text;
  v_id bigint;
begin
  if p_kind not in ('xp', 'wage', 'damage') then
    raise exception 'etkinlik türü seç' using errcode = 'P0001';
  end if;
  if p_multiplier is null or p_multiplier <= 1 or p_multiplier > 3 then
    raise exception 'çarpan 1 ile 3 arasında olmalı' using errcode = 'P0001';
  end if;
  if p_hours is null or p_hours < 1 or p_hours > 336 then
    raise exception 'süre 1-336 saat olmalı' using errcode = 'P0001';
  end if;
  v_end := v_start + make_interval(hours => p_hours);
  v_title := case p_kind when 'xp' then 'XP' when 'wage' then 'Maaş' else 'Savaş hasarı' end || ' ×' || trim(trailing '.' from trim(trailing '0' from p_multiplier::text));
  insert into public.game_events (kind, multiplier, title, starts_at, ends_at, created_by)
    values (p_kind, p_multiplier, v_title, v_start, v_end, v_uid) returning id into v_id;
  insert into public.announcements (title, body, created_by, expires_at)
    values ('🎉 Etkinlik: ' || v_title,
            case when p_start_in_hours > 0 then to_char(v_start at time zone 'Europe/Istanbul', 'DD.MM HH24:MI') || ' itibarıyla '
                 else 'Şu andan itibaren ' end || p_hours || ' saat boyunca ' ||
            case p_kind when 'xp' then 'kazandığın XP' when 'wage' then 'fabrikadan aldığın maaş' else 'savaşta verdiğin hasar' end ||
            ' ×' || trim(trailing '.' from trim(trailing '0' from p_multiplier::text)) || '!',
            v_uid, v_end);
  perform private.admin_log(v_uid, 'create_event', null, jsonb_build_object('kind', p_kind, 'multiplier', p_multiplier, 'hours', p_hours));
  return v_id;
end;
$$;

create or replace function public.admin_end_event(p_id bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(2);
begin
  update public.game_events set ends_at = greatest(starts_at + interval '1 second', now()) where id = p_id and ends_at > now();
  perform private.admin_log(v_uid, 'end_event', null, jsonb_build_object('id', p_id));
end;
$$;

-- Maaş çarpanı: maaş deftere yazılınca fark ayrı bir kayıtla ödenir (çalışma fonksiyonuna dokunmadan)
create or replace function private.trg_event_wage_bonus()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_mult numeric := private.event_mult('wage');
  v_extra numeric;
begin
  if v_mult > 1 and new.amount > 0 then
    v_extra := case when new.currency = 'money' then floor(new.amount * (v_mult - 1)) else round(new.amount * (v_mult - 1), 2) end;
    if v_extra > 0 then
      perform private.change_item(new.player_id, new.currency, v_extra, 'event_bonus', coalesce(new.ref, '{}'::jsonb) || jsonb_build_object('event', 'wage'));
    end if;
  end if;
  return null;
end;
$$;
drop trigger if exists ledger_event_wage on public.ledger;
create trigger ledger_event_wage after insert on public.ledger
  for each row when (new.reason = 'work_wage') execute function private.trg_event_wage_bonus();

-- ── Gensoru ve yönetim biçimi
create or replace function private.parliament_leader(p_state bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_new uuid;
begin
  if (select gov_form from public.states where id = p_state) <> 'parliamentary' then
    return;
  end if;
  select pa.leader_id into v_new
    from public.parties pa
    where pa.state_id = p_state and pa.leader_id is not null and private.citizen_state(pa.leader_id) = p_state
    order by (select count(*) from public.parliament_seats ps where ps.party_id = pa.id) desc, pa.created_at
    limit 1;
  if v_new is not null and exists (select 1 from public.parliament_seats ps join public.parties pa on pa.id = ps.party_id
                                   where pa.leader_id = v_new and ps.state_id = p_state) then
    update public.states set leader_id = null where leader_id = v_new and id <> p_state;
    update public.states set leader_id = v_new where id = p_state;
  end if;
end;
$$;

create or replace function private.check_gov_law(p_state bigint, p_kind text, p_params jsonb, p_uid uuid, out params jsonb, out title text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.states;
  v_form text;
begin
  select * into s from public.states where id = p_state;
  if p_kind = 'impeach' then
    if s.gov_form <> 'presidential' then
      raise exception 'gensoru yalnız başkanlık sisteminde verilir' using errcode = 'P0001';
    end if;
    if s.leader_id is null then
      raise exception 'devletin başkanı yok' using errcode = 'P0001';
    end if;
    if s.leader_id = p_uid then
      raise exception 'kendine gensoru veremezsin' using errcode = 'P0001';
    end if;
    if exists (select 1 from public.laws where state_id = p_state and kind = 'impeach' and status = 'voting') then
      raise exception 'oylamada zaten bir gensoru var' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('leader_id', s.leader_id);
    title := 'Başkan ' || (select nickname from public.players where id = s.leader_id) || ' için gensoru';
  else
    v_form := p_params->>'form';
    if v_form not in ('presidential', 'parliamentary', 'dictatorship') then
      raise exception 'yönetim biçimi seç' using errcode = 'P0001';
    end if;
    if v_form = s.gov_form then
      raise exception 'devlet zaten bu biçimde yönetiliyor' using errcode = 'P0001';
    end if;
    if v_form = 'dictatorship' and s.leader_id is null then
      raise exception 'diktatörlük için önce bir lider gerekli' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('form', v_form);
    title := 'Yönetim biçimi: ' || case v_form when 'presidential' then 'Başkanlık sistemi'
                                               when 'parliamentary' then 'Parlamenter sistem' else 'Diktatörlük' end;
  end if;
end;
$$;

create or replace function private.apply_gov_law(l public.laws)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.states;
  v_form text;
begin
  select * into s from public.states where id = l.state_id for update;
  if l.kind = 'impeach' then
    if s.leader_id is distinct from (l.params->>'leader_id')::uuid then
      raise exception 'başkan zaten değişti';
    end if;
    update public.states set leader_id = null where id = s.id;
    perform private.notify((l.params->>'leader_id')::uuid, 'impeached', jsonb_build_object('state', s.name), '/siyaset');
    perform private.notify_legislators(s.id, 'impeachment_passed', jsonb_build_object('state', s.name,
      'leader', (select nickname from public.players where id = (l.params->>'leader_id')::uuid)));
    -- Hemen yeni başkanlık seçimi
    if not exists (select 1 from public.elections where state_id = s.id and kind = 'president' and finished_at is null) then
      insert into public.elections (state_id, kind, ends_at)
        values (s.id, 'president', now() + make_interval(secs => private.cfg('election_vote_sec')))
        on conflict do nothing;
    end if;
  else
    v_form := l.params->>'form';
    if v_form = 'dictatorship' and s.leader_id is null then
      raise exception 'diktatörlük için lider gerekli';
    end if;
    update public.states set gov_form = v_form where id = s.id;
    -- Başkanlık seçimi artık yapılmayacaksa açık olan kapanır
    if v_form <> 'presidential' then
      update public.elections set finished_at = now(), result = '[]'::jsonb
        where state_id = s.id and kind = 'president' and finished_at is null;
    end if;
    if v_form = 'dictatorship' then
      update public.elections set finished_at = now(), result = '[]'::jsonb
        where state_id = s.id and finished_at is null;
    end if;
    perform private.parliament_leader(s.id);
    perform private.notify_legislators(s.id, 'gov_form_changed', jsonb_build_object('state', s.name, 'form', v_form));
  end if;
end;
$$;

-- ── Parti kasası
alter table public.parties
  add column if not exists money bigint not null default 0 check (money >= 0),
  add column if not exists gold numeric not null default 0 check (gold >= 0);
create table if not exists public.party_ledger (
  id bigint generated always as identity primary key,
  party_id bigint not null references public.parties (id) on delete cascade,
  player_id uuid references public.players (id) on delete set null,
  kind text not null check (kind in ('donation', 'payout')),
  money bigint not null default 0,
  gold numeric not null default 0,
  created_at timestamptz not null default now()
);
create index if not exists party_ledger_party_idx on public.party_ledger (party_id, id desc);
create index if not exists party_ledger_player_idx on public.party_ledger (player_id);
alter table public.party_ledger enable row level security;
revoke all on public.party_ledger from anon, authenticated;

create or replace function public.donate_to_party(p_money bigint, p_gold numeric)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_party bigint;
  v_money bigint := greatest(coalesce(p_money, 0), 0);
  v_gold numeric := round(greatest(coalesce(p_gold, 0), 0), 2);
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select party_id into v_party from public.party_members where player_id = v_uid;
  if v_party is null then
    raise exception 'bir partide değilsin' using errcode = 'P0001';
  end if;
  if v_money = 0 and v_gold = 0 then
    raise exception 'bağış miktarı yaz' using errcode = 'P0001';
  end if;
  perform 1 from public.parties where id = v_party for update;
  if v_money > 0 then
    perform private.change_balance(v_uid, 'money', -v_money, 'party_donation', jsonb_build_object('party', v_party));
  end if;
  if v_gold > 0 then
    perform private.change_balance(v_uid, 'gold', -v_gold, 'party_donation', jsonb_build_object('party', v_party));
  end if;
  update public.parties set money = money + v_money, gold = gold + v_gold where id = v_party;
  insert into public.party_ledger (party_id, player_id, kind, money, gold) values (v_party, v_uid, 'donation', v_money, v_gold);
  return (select jsonb_build_object('money', money, 'gold', gold) from public.parties where id = v_party);
end;
$$;

create or replace function public.party_pay(p_nickname text, p_money bigint, p_gold numeric)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  pa public.parties;
  v_to uuid;
  v_money bigint := greatest(coalesce(p_money, 0), 0);
  v_gold numeric := round(greatest(coalesce(p_gold, 0), 0), 2);
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into pa from public.parties where leader_id = v_uid for update;
  if not found then
    raise exception 'yalnız genel başkan kasadan ödeme yapar' using errcode = 'P0001';
  end if;
  select p.id into v_to from public.players p join public.party_members m on m.player_id = p.id and m.party_id = pa.id
    where p.nickname_lower = lower(btrim(coalesce(p_nickname, '')));
  if v_to is null then
    raise exception 'bu oyuncu partinin üyesi değil' using errcode = 'P0001';
  end if;
  if v_money = 0 and v_gold = 0 then
    raise exception 'ödeme miktarı yaz' using errcode = 'P0001';
  end if;
  if pa.money < v_money or pa.gold < v_gold then
    raise exception 'parti kasasında yeterli bakiye yok' using errcode = 'P0001';
  end if;
  update public.parties set money = money - v_money, gold = gold - v_gold where id = pa.id;
  if v_money > 0 then
    perform private.change_balance(v_to, 'money', v_money, 'party_payout', jsonb_build_object('party', pa.id));
  end if;
  if v_gold > 0 then
    perform private.change_balance(v_to, 'gold', v_gold, 'party_payout', jsonb_build_object('party', pa.id));
  end if;
  insert into public.party_ledger (party_id, player_id, kind, money, gold) values (pa.id, v_to, 'payout', v_money, v_gold);
  if v_to <> v_uid then
    perform private.notify(v_to, 'party_payout', jsonb_build_object('party', pa.name, 'money', v_money, 'gold', v_gold), '/parti/' || pa.id);
  end if;
  return (select jsonb_build_object('money', money, 'gold', gold) from public.parties where id = pa.id);
end;
$$;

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
  v_member boolean;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into pa from public.parties where id = p_party;
  if not found then
    return null;
  end if;
  v_member := exists (select 1 from public.party_members m where m.party_id = pa.id and m.player_id = v_uid);
  return jsonb_build_object(
    'id', pa.id, 'name', pa.name, 'color', pa.color, 'description', pa.description, 'created_at', pa.created_at,
    'state', (select jsonb_build_object('id', id, 'name', name, 'color', color) from public.states where id = pa.state_id),
    'leader', (select nickname from public.players where id = pa.leader_id),
    'seats', (select count(*) from public.parliament_seats ps where ps.party_id = pa.id),
    'is_member', v_member,
    'is_leader', pa.leader_id = v_uid,
    'can_join', private.citizen_state(v_uid) = pa.state_id
                and not exists (select 1 from public.party_members m where m.player_id = v_uid),
    'treasury', jsonb_build_object('money', pa.money, 'gold', pa.gold),
    'top_donors', coalesce((select jsonb_agg(jsonb_build_object('nickname', p.nickname, 'money', x.money, 'gold', x.gold) order by x.gold desc, x.money desc)
                            from (select player_id, sum(money) as money, sum(gold) as gold from public.party_ledger
                                  where party_id = pa.id and kind = 'donation' and player_id is not null
                                  group by player_id order by sum(gold) desc, sum(money) desc limit 5) x
                            join public.players p on p.id = x.player_id), '[]'::jsonb),
    'ledger', case when v_member then coalesce((
                 select jsonb_agg(jsonb_build_object('kind', l.kind, 'money', l.money, 'gold', l.gold, 'at', l.created_at,
                                                     'nickname', (select nickname from public.players where id = l.player_id)) order by l.id desc)
                 from (select * from public.party_ledger where party_id = pa.id order by id desc limit 15) l), '[]'::jsonb) else '[]'::jsonb end,
    'members', coalesce((select jsonb_agg(jsonb_build_object('nickname', p.nickname, 'level', p.level,
                           'leader', p.id = pa.leader_id,
                           'deputy', exists (select 1 from public.parliament_seats ps where ps.player_id = p.id))
                           order by p.id = pa.leader_id desc, m.joined_at)
                         from public.party_members m join public.players p on p.id = m.player_id
                         where m.party_id = pa.id), '[]'::jsonb));
end;
$$;

-- ── Ordu rütbeleri
alter table public.army_members add column if not exists rank smallint not null default 1 check (rank between 1 and 5);

create or replace function public.set_army_rank(p_player uuid, p_rank smallint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_army bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select id into v_army from public.armies where commander_id = v_uid for update;
  if v_army is null then
    raise exception 'rütbeyi yalnız komutan verir' using errcode = 'P0001';
  end if;
  if p_rank is null or p_rank < 1 or p_rank > 5 then
    raise exception 'rütbe 1-5 arası olmalı' using errcode = 'P0001';
  end if;
  if p_player = v_uid then
    raise exception 'komutanın rütbesi değişmez' using errcode = 'P0001';
  end if;
  update public.army_members set rank = p_rank where player_id = p_player and army_id = v_army;
  if not found then
    raise exception 'bu oyuncu ordunda değil' using errcode = 'P0001';
  end if;
  perform private.notify(p_player, 'army_rank', jsonb_build_object('rank', p_rank,
    'army', (select name from public.armies where id = v_army)), '/savas');
end;
$$;

-- Yeni bildirim türleri doğru kategoride süzülsün
create or replace function private.notify_category(p_kind text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when p_kind in ('market_sold', 'market_bought') then 'market'
    when p_kind in ('war_end', 'war_reward', 'war_attacked', 'army_order', 'ally_attacked', 'army_rank') then 'war'
    when p_kind in ('law_vote', 'law_result', 'deputy', 'president', 'treaty_offer', 'treaty_signed', 'treaty_ended',
                    'impeached', 'impeachment_passed', 'gov_form_changed', 'party_payout') then 'politics'
    when p_kind in ('article_new', 'article_comment', 'article_reward', 'article_week') then 'press'
    else 'other'
  end;
$$;

revoke all on function private.event_mult(text), private.trg_event_wage_bonus(), private.parliament_leader(bigint),
  private.check_gov_law(bigint, text, jsonb, uuid), private.apply_gov_law(public.laws) from public, anon, authenticated;
revoke all on function public.active_events(), public.admin_create_event(text, numeric, integer, integer), public.admin_end_event(bigint),
  public.donate_to_party(bigint, numeric), public.party_pay(text, bigint, numeric), public.set_army_rank(uuid, smallint) from public, anon;
grant execute on function public.active_events(), public.admin_create_event(text, numeric, integer, integer), public.admin_end_event(bigint),
  public.donate_to_party(bigint, numeric), public.party_pay(text, bigint, numeric), public.set_army_rank(uuid, smallint),
  public.party_profile(bigint) to authenticated;

-- ── Güncellenen fonksiyonlar
create or replace function private.settle_law(p_law bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  l public.laws;
  v_voters integer;
  v_form text;
  v_leader uuid;
begin
  select * into l from public.laws where id = p_law for update;
  if not found or l.status <> 'voting' then
    return;
  end if;
  select gov_form, leader_id into v_form, v_leader from public.states where id = l.state_id;
  -- Diktatörlükte liderin kanunu hemen yürürlüğe girer
  if v_form = 'dictatorship' and v_leader is not null and l.proposed_by = v_leader then
    perform private.apply_law(l.id);
    return;
  end if;
  v_voters := (select count(*) from public.parliament_seats where state_id = l.state_id)
            + case when v_leader is not null
                        and not exists (select 1 from public.parliament_seats ps where ps.player_id = v_leader)
                   then 1 else 0 end;
  if l.kind in ('impeach', 'gov_form') then
    -- Üçte iki çoğunluk (tüm oy hakkı olanların)
    if l.yes > 0 and l.yes * 3 >= v_voters * 2 then
      perform private.apply_law(l.id);
    elsif l.no * 3 > v_voters or l.ends_at <= now() then
      update public.laws set status = 'rejected', finished_at = now() where id = l.id;
    end if;
    return;
  end if;
  if l.yes * 2 > v_voters or (l.ends_at <= now() and l.yes > l.no) then
    perform private.apply_law(l.id);
  elsif (v_voters > 0 and l.no * 2 >= v_voters) or l.ends_at <= now() then
    update public.laws set status = 'rejected', finished_at = now() where id = l.id;
  end if;
end;
$$;

create or replace function private.can_legislate(p_player uuid, p_state bigint)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when exists (select 1 from public.states where id = p_state and gov_form = 'dictatorship' and leader_id is not null)
      then exists (select 1 from public.states where id = p_state and leader_id = p_player)
    else exists (select 1 from public.parliament_seats where player_id = p_player and state_id = p_state)
      or exists (select 1 from public.states where id = p_state and leader_id = p_player)
  end;
$$;

CREATE OR REPLACE FUNCTION public.propose_law(p_kind text, p_params jsonb)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_state bigint;
  g public.regions;
  v_title text;
  v_params jsonb := coalesce(p_params, '{}'::jsonb);
  v_pct integer;
  v_target uuid;
  v_amount numeric;
  v_id bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.clean_citizenship(v_uid);
  v_state := private.citizen_state(v_uid);
  if v_state is null or not private.can_legislate(v_uid, v_state) then
    raise exception 'kanunu milletvekilleri ve başkan önerir' using errcode = 'P0001';
  end if;
  if (select count(*) from public.laws where state_id = v_state and status = 'voting') >= private.cfg('law_max_open') then
    raise exception 'aynı anda en fazla % kanun oylanabilir', private.cfg('law_max_open') using errcode = 'P0001';
  end if;

  if p_kind = 'tax' then
    v_pct := (v_params->>'pct')::integer;
    if v_pct is null or v_pct < 0 or v_pct > 50 then
      raise exception 'vergi 0-50 arası olmalı' using errcode = 'P0001';
    end if;
    v_params := jsonb_build_object('pct', v_pct);
    v_title := 'Çalışma vergisi %' || v_pct;
  elsif p_kind in ('war', 'build', 'develop') then
    select * into g from public.regions where id = (v_params->>'region_id')::bigint;
    if not found then
      raise exception 'il seç' using errcode = 'P0001';
    end if;
    if p_kind = 'war' then
      if g.state_id = v_state then
        raise exception 'bu il zaten bizim' using errcode = 'P0001';
      end if;
      if not exists (select 1 from public.region_neighbors k
                     join public.regions n on n.id = case when k.a = g.id then k.b else k.a end
                     where (k.a = g.id or k.b = g.id) and n.state_id = v_state) then
        raise exception 'yalnız komşu ile savaşılır' using errcode = 'P0001';
      end if;
      if private.has_treaty(v_state, g.state_id) then
        raise exception 'bu devletle antlaşmamız var' using errcode = 'P0001';
      end if;
      v_params := jsonb_build_object('region_id', g.id);
      v_title := g.name || ' iline savaş ilanı';
    else
      if g.state_id is distinct from v_state then
        raise exception 'yalnız kendi illerimize yatırım yapılır' using errcode = 'P0001';
      end if;
      if p_kind = 'build' then
        if v_params->>'index' not in ('health', 'education', 'military', 'development') then
          raise exception 'endeks seç' using errcode = 'P0001';
        end if;
        v_params := jsonb_build_object('region_id', g.id, 'index', v_params->>'index');
        v_title := g.name || ' · ' || case v_params->>'index' when 'health' then 'hastane (sağlık +1)'
          when 'education' then 'okul (eğitim +1)' when 'military' then 'askeri üs (askeri +1)' else 'altyapı (kalkınma +1)' end;
      else
        if not exists (select 1 from public.region_resources where region_id = g.id and resource = v_params->>'resource') then
          raise exception 'kaynak seç' using errcode = 'P0001';
        end if;
        v_params := jsonb_build_object('region_id', g.id, 'resource', v_params->>'resource');
        v_title := g.name || ' · ' || (select name from public.resources where key = v_params->>'resource') || ' araştırması (+1)';
      end if;
    end if;
  elsif p_kind in ('treaty', 'treaty_accept', 'treaty_end') then
    select x.params, x.title into v_params, v_title from private.check_treaty_law(v_state, p_kind, v_params) x;

  elsif p_kind in ('impeach', 'gov_form') then
    select x.params, x.title into v_params, v_title from private.check_gov_law(v_state, p_kind, v_params, v_uid) x;

  elsif p_kind = 'transfer' then
    select id into v_target from public.players where nickname_lower = lower(trim(v_params->>'nickname'));
    v_amount := round((v_params->>'amount')::numeric, case when v_params->>'item' = 'money' then 0 else 2 end);
    if v_target is null then
      raise exception 'oyuncu bulunamadı' using errcode = 'P0001';
    end if;
    if v_amount is null or v_amount <= 0 then
      raise exception 'miktar geçersiz' using errcode = 'P0001';
    end if;
    if not exists (select 1 from public.resources where key = v_params->>'item') and v_params->>'item' is distinct from 'money' then
      raise exception 'aktarılacak şeyi seç' using errcode = 'P0001';
    end if;
    v_params := jsonb_build_object('player_id', v_target, 'item', v_params->>'item', 'amount', v_amount);
    v_title := (select nickname from public.players where id = v_target) || ' oyuncusuna ' || v_amount || ' '
               || coalesce((select name from public.resources where key = v_params->>'item'), 'para') || ' aktarımı';
  else
    raise exception 'kanun türü geçersiz' using errcode = 'P0001';
  end if;

  insert into public.laws (state_id, kind, params, title, proposed_by, ends_at)
    values (v_state, p_kind, v_params, v_title, v_uid, now() + make_interval(secs => private.cfg('law_vote_sec')))
    returning id into v_id;
  -- Öneren evet oyu verir
  insert into public.law_votes (law_id, voter_id, yes) values (v_id, v_uid, true);
  update public.laws set yes = 1 where id = v_id;
  perform private.settle_law(v_id);
  return v_id;
end;
$function$;

CREATE OR REPLACE FUNCTION private.apply_law(p_law bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  l public.laws;
  g public.regions;
  v_cost_gold numeric;
  v_cost_ore numeric;
  v_level integer;
  v_col text;
  v_res text;
  v_target uuid;
  v_amount numeric;
  v_item text;
begin
  select * into l from public.laws where id = p_law for update;
  -- Aynı kanun iki kez uygulanmasın (eşzamanlı çağrılar)
  if not found or l.status <> 'voting' then
    return;
  end if;
  begin
    if l.kind = 'tax' then
      update public.states set work_tax_pct = (l.params->>'pct')::smallint where id = l.state_id;

    elsif l.kind = 'war' then
      select * into g from public.regions where id = (l.params->>'region_id')::bigint;
      if g.state_id = l.state_id then
        raise exception 'il zaten bizim';
      end if;
      if not exists (select 1 from public.region_neighbors k
                     join public.regions n on n.id = case when k.a = g.id then k.b else k.a end
                     where (k.a = g.id or k.b = g.id) and n.state_id = l.state_id) then
        raise exception 'il artık komşumuz değil';
      end if;
      if exists (select 1 from public.wars where region_id = g.id and finished_at is null) then
        raise exception 'bu ilde zaten savaş var';
      end if;
      if private.has_treaty(l.state_id, g.state_id) then
        raise exception 'bu devletle antlaşmamız var';
      end if;
      update public.state_budget set amount = amount - private.cfg('war_declare_gold')
        where state_id = l.state_id and item = 'gold' and amount >= private.cfg('war_declare_gold');
      if not found then
        raise exception 'bütçede yeterli altın yok';
      end if;
      insert into public.wars (kind, region_id, attacker_state_id, defender_state_id, started_by, ends_at)
        values ('attack', g.id, l.state_id, g.state_id, l.proposed_by, now() + make_interval(secs => private.cfg('war_duration_sec')));

    elsif l.kind = 'build' then
      select * into g from public.regions where id = (l.params->>'region_id')::bigint for update;
      if g.state_id is distinct from l.state_id then
        raise exception 'il artık bizim değil';
      end if;
      v_col := l.params->>'index';
      v_level := case v_col when 'health' then g.health_index when 'education' then g.education_index
                            when 'military' then g.military_index else g.development_index end + 1;
      if v_level > 11 then
        raise exception 'endeks en üstte';
      end if;
      v_cost_gold := private.cfg('build_gold_per_level') * v_level;
      v_cost_ore := private.cfg('build_ore_per_level') * v_level;
      update public.state_budget set amount = amount - v_cost_gold
        where state_id = l.state_id and item = 'gold' and amount >= v_cost_gold;
      if not found then raise exception 'bütçede yeterli altın yok (% gerekli)', v_cost_gold; end if;
      update public.state_budget set amount = amount - v_cost_ore
        where state_id = l.state_id and item = 'ore' and amount >= v_cost_ore;
      if not found then raise exception 'bütçede yeterli cevher yok (% gerekli)', v_cost_ore; end if;
      update public.regions set
        health_index = case when v_col = 'health' then v_level else health_index end,
        education_index = case when v_col = 'education' then v_level else education_index end,
        military_index = case when v_col = 'military' then v_level else military_index end,
        development_index = case when v_col = 'development' then v_level else development_index end
        where id = g.id;

    elsif l.kind = 'develop' then
      v_res := l.params->>'resource';
      select * into g from public.regions where id = (l.params->>'region_id')::bigint;
      if g.state_id is distinct from l.state_id then
        raise exception 'il artık bizim değil';
      end if;
      select idx + 1 into v_level from public.region_resources where region_id = g.id and resource = v_res for update;
      if v_level is null or v_level > 10 then
        raise exception 'kaynak endeksi en üstte';
      end if;
      v_cost_gold := private.cfg('develop_gold_per_level') * v_level;
      update public.state_budget set amount = amount - v_cost_gold
        where state_id = l.state_id and item = 'gold' and amount >= v_cost_gold;
      if not found then raise exception 'bütçede yeterli altın yok (% gerekli)', v_cost_gold; end if;
      update public.region_resources rr set idx = v_level,
        reserve_max = v_level * (select reserve_base from public.resources where key = v_res)
        where rr.region_id = g.id and rr.resource = v_res;
      -- Kaynak yeni bulunduysa devlet fabrikası açılır
      insert into public.factories (owner_id, region_id, resource, name, level, wage_pct)
        select null, g.id, v_res, g.name || ' ' || r.name || ' Tesisi', 1, private.cfg('state_factory_wage_pct')::smallint
        from public.resources r where r.key = v_res
          and not exists (select 1 from public.factories f where f.region_id = g.id and f.resource = v_res and f.owner_id is null);

    elsif l.kind in ('treaty', 'treaty_accept', 'treaty_end') then
      perform private.apply_treaty_law(l);

    elsif l.kind in ('impeach', 'gov_form') then
      perform private.apply_gov_law(l);

    elsif l.kind = 'transfer' then
      v_target := (l.params->>'player_id')::uuid;
      v_amount := (l.params->>'amount')::numeric;
      v_item := l.params->>'item';
      update public.state_budget set amount = amount - v_amount
        where state_id = l.state_id and item = v_item and amount >= v_amount;
      if not found then raise exception 'bütçede yeterli % yok', v_item; end if;
      perform private.change_item(v_target, v_item, v_amount, 'state_transfer', jsonb_build_object('law', l.id));
    end if;
    update public.laws set status = 'passed', finished_at = now() where id = l.id;
  exception when others then
    update public.laws set status = 'failed', finished_at = now(), note = sqlerrm where id = l.id;
  end;
end;
$function$;

create or replace function private.run_elections(p_state bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  e public.elections;
  v_seats integer := private.cfg('parliament_seats')::integer;
  v_total bigint;
  v_winner uuid;
  v_kind text;
  v_last timestamptz;
  r record;
  v_given integer;
  v_form text;
  v_leader uuid;
begin
  if p_state is null then
    return;
  end if;
  for e in select * from public.elections
           where state_id = p_state and finished_at is null and ends_at <= now()
           for update skip locked
  loop
    if e.kind = 'parliament' then
      select count(*) into v_total from public.election_votes v
        join public.parties pa on pa.id = v.party_id and pa.state_id = p_state
        where v.election_id = e.id;
      if v_total > 0 then
        -- En büyük artık: önce tam kısım, kalan sandalyeler artığı büyük olana
        create temp table if not exists _alloc (party_id bigint, votes bigint, seats integer, rem numeric) on commit drop;
        delete from _alloc;
        insert into _alloc
          select v.party_id, count(*), floor(count(*) * v_seats::numeric / v_total)::integer,
                 count(*) * v_seats::numeric / v_total - floor(count(*) * v_seats::numeric / v_total)
          from public.election_votes v join public.parties pa on pa.id = v.party_id and pa.state_id = p_state
          where v.election_id = e.id group by v.party_id;
        v_given := (select coalesce(sum(seats), 0) from _alloc);
        update _alloc a set seats = seats + 1
          where a.party_id in (select party_id from _alloc order by rem desc, votes desc, party_id limit greatest(0, v_seats - v_given));
        delete from public.parliament_seats where state_id = p_state;
        for r in select * from _alloc where seats > 0 loop
          insert into public.parliament_seats (state_id, player_id, party_id)
            select p_state, m.player_id, r.party_id
            from public.party_members m
            join public.parties pa on pa.id = m.party_id
            where m.party_id = r.party_id and private.citizen_state(m.player_id) = p_state
              and not exists (select 1 from public.parliament_seats s where s.player_id = m.player_id)
            order by (m.player_id = pa.leader_id) desc, m.joined_at
            limit r.seats;
        end loop;
        update public.elections set finished_at = now(), result = (
          select jsonb_agg(jsonb_build_object('party', pa.name, 'votes', a.votes, 'seats', a.seats) order by a.votes desc)
          from _alloc a join public.parties pa on pa.id = a.party_id) where id = e.id;
        -- Parlamenter sistemde en büyük partinin genel başkanı devletin başına geçer
        perform private.parliament_leader(p_state);
      else
        update public.elections set finished_at = now(), result = '[]'::jsonb where id = e.id;
      end if;
    else
      select c.player_id into v_winner
        from public.election_candidates c
        left join public.election_votes v on v.election_id = c.election_id and v.candidate_id = c.player_id
        where c.election_id = e.id and private.citizen_state(c.player_id) = p_state
        group by c.player_id, c.registered_at
        order by count(v.voter_id) desc, c.registered_at
        limit 1;
      if v_winner is not null then
        update public.states set leader_id = null where leader_id = v_winner and id <> p_state;
        update public.states set leader_id = v_winner where id = p_state;
      end if;
      update public.elections set finished_at = now(), result = (
        select jsonb_agg(jsonb_build_object('candidate', pl.nickname,
                 'votes', (select count(*) from public.election_votes v where v.election_id = e.id and v.candidate_id = c.player_id),
                 'winner', c.player_id = v_winner) order by c.registered_at)
        from public.election_candidates c join public.players pl on pl.id = c.player_id
        where c.election_id = e.id) where id = e.id;
    end if;
  end loop;

  -- Zamanı gelen yeni seçimleri aç (diktatörlükte seçim yok; parlamenter sistemde başkanlık seçimi yok)
  select gov_form, leader_id into v_form, v_leader from public.states where id = p_state;
  if v_form = 'dictatorship' and v_leader is not null then
    return;
  end if;
  foreach v_kind in array case when v_form = 'parliamentary' then array['parliament'] else array['parliament', 'president'] end loop
    if not exists (select 1 from public.elections where state_id = p_state and kind = v_kind and finished_at is null) then
      select max(ends_at) into v_last from public.elections where state_id = p_state and kind = v_kind;
      if v_last is null or v_last + make_interval(secs => private.cfg(v_kind || '_cycle_sec')) <= now() then
        insert into public.elections (state_id, kind, ends_at)
          values (p_state, v_kind, now() + make_interval(secs => private.cfg('election_vote_sec')))
          on conflict do nothing;
      end if;
    end if;
  end loop;
end;
$$;

create or replace function public.army_overview()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_army bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select army_id into v_army from public.army_members where player_id = v_uid;
  return jsonb_build_object(
    'bonus', private.cfg('army_order_bonus'),
    'create_gold', private.cfg('army_create_gold'),
    'mine', (
      select jsonb_build_object(
        'id', a.id, 'name', a.name, 'description', a.description, 'total_damage', a.total_damage,
        'is_commander', a.commander_id = v_uid,
        'my_rank', (select rank from public.army_members where player_id = v_uid),
        'can_order', a.commander_id = v_uid
                     or exists (select 1 from public.army_members m where m.player_id = v_uid and m.army_id = a.id and m.rank >= 4),
        'commander', (select nickname from public.players where id = a.commander_id),
        'order', case when a.target_war_id is null then null else (
          select jsonb_build_object('war_id', w.id, 'side', a.target_side, 'kind', w.kind,
                                    'region', g.name, 'ends_at', w.ends_at,
                                    'attacker', case when w.kind = 'revolution' then 'Devrimciler' else sa.name end,
                                    'defender', sd.name, 'finished', w.finished_at is not null)
          from public.wars w
          left join public.regions g on g.id = w.region_id
          left join public.states sa on sa.id = w.attacker_state_id
          left join public.states sd on sd.id = w.defender_state_id
          where w.id = a.target_war_id) end,
        'members', coalesce((
          select jsonb_agg(jsonb_build_object('id', m.player_id, 'nickname', pl.nickname, 'level', pl.level,
                                              'damage', m.damage, 'is_commander', m.player_id = a.commander_id, 'rank', m.rank)
                           order by m.damage desc, m.joined_at)
          from public.army_members m join public.players pl on pl.id = m.player_id
          where m.army_id = a.id), '[]'::jsonb))
      from public.armies a where a.id = v_army),
    'armies', coalesce((
      select jsonb_agg(x order by (x->>'total_damage')::bigint desc)
      from (
        select jsonb_build_object('id', a.id, 'name', a.name, 'description', a.description,
          'total_damage', a.total_damage,
          'commander', (select nickname from public.players where id = a.commander_id),
          'members', (select count(*) from public.army_members m where m.army_id = a.id)) as x
        from public.armies a
        order by a.total_damage desc
        limit 30) t), '[]'::jsonb)
  );
end;
$$;

create or replace function public.set_army_order(p_war bigint, p_side text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_army bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  -- Komutan ya da yüzbaşı ve üstü rütbeli subay emir verir
  select coalesce((select id from public.armies where commander_id = v_uid),
                  (select army_id from public.army_members where player_id = v_uid and rank >= 4)) into v_army;
  if v_army is null then
    raise exception 'yalnız komutan ve yüzbaşı üstü subaylar emir verir' using errcode = 'P0001';
  end if;
  perform 1 from public.armies where id = v_army for update;
  if p_war is null then
    update public.armies set target_war_id = null, target_side = null where id = v_army;
    return;
  end if;
  if not exists (select 1 from public.wars where id = p_war and finished_at is null) then
    raise exception 'savaş bitti' using errcode = 'P0001';
  end if;
  if p_side not in ('attacker', 'defender') then
    raise exception 'taraf seç' using errcode = 'P0001';
  end if;
  update public.armies set target_war_id = p_war, target_side = p_side where id = v_army;
end;
$$;

create or replace function private.add_xp(p_player uuid, p_xp integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_max integer := coalesce(private.cfg('level_max'), 100)::integer;
begin
  -- Etkinlik: XP çarpanı
  update public.players set xp = xp + round(p_xp * private.event_mult('xp'))::integer where id = p_player and level < v_max;
  -- Seviye eşiği: seviye × xp_per_level
  update public.players
    set level = level + 1, xp = case when level + 1 >= v_max then 0 else xp - level * private.cfg('xp_per_level')::bigint end
    where id = p_player and level < v_max and xp >= level * private.cfg('xp_per_level')::bigint;
end;
$$;

CREATE OR REPLACE FUNCTION public.hit_war(p_war bigint, p_side text, p_energy integer, p_weapon text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  w public.wars;
  v_step integer := private.cfg('work_energy')::integer;
  v_hits integer;
  v_damage bigint;
  v_xp integer;
  v_gold numeric := 0;
  v_side text := p_side;
  v_army bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if p_energy is null or p_energy < v_step or p_energy % v_step <> 0 then
    raise exception 'enerji % katı olmalı', v_step using errcode = 'P0001';
  end if;
  perform private.resolve_wars();
  perform private.assert_not_traveling(v_uid);
  p := private.refresh_energy(v_uid);
  if p.energy < p_energy then
    raise exception 'yetersiz enerji' using errcode = 'P0001';
  end if;
  select * into w from public.wars where id = p_war for update;
  if not found or w.finished_at is not null or (w.ends_at is not null and w.ends_at <= now()) then
    raise exception 'savaş bitti' using errcode = 'P0001';
  end if;
  if w.kind = 'training' then
    v_side := 'attacker';
  elsif v_side not in ('attacker', 'defender') then
    raise exception 'taraf seç' using errcode = 'P0001';
  end if;

  v_hits := p_energy / v_step;
  if p_weapon is not null then
    if not exists (select 1 from public.weapons where key = p_weapon) then
      raise exception 'geçersiz silah' using errcode = 'P0001';
    end if;
    perform private.change_item(v_uid, p_weapon, -v_hits, 'war_use', jsonb_build_object('war', w.id));
  end if;
  v_damage := round(private.damage_per_10(p, p_weapon) * v_hits);
  -- Savunan taraf ilin askeri seviyesi kadar bonus alır (kale avantajı)
  if v_side = 'defender' and w.kind <> 'training' then
    v_damage := round(v_damage * (1 + coalesce((select military_index from public.regions where id = w.region_id), 0)
                                      * coalesce(private.cfg('defense_bonus_per_military'), 0.03)));
  end if;
  -- Ordu emrine uyan askere hasar bonusu
  select a.id into v_army
    from public.army_members m join public.armies a on a.id = m.army_id
    where m.player_id = v_uid;
  if v_army is not null and exists (select 1 from public.armies a
                                    where a.id = v_army and a.target_war_id = w.id and a.target_side = v_side) then
    v_damage := round(v_damage * (1 + private.cfg('army_order_bonus')));
  end if;
  -- Müttefik devletin tarafında savaşana bonus (kendi devleti değilse)
  if w.kind <> 'training' and private.is_ally(private.citizen_state(v_uid),
       case when v_side = 'attacker' then w.attacker_state_id else w.defender_state_id end) then
    v_damage := round(v_damage * (1 + coalesce(private.cfg('alliance_damage_bonus'), 0)));
  end if;
  -- Etkinlik: savaş haftası hasar çarpanı
  if w.kind <> 'training' then
    v_damage := round(v_damage * private.event_mult('damage'));
  end if;
  v_xp := (private.cfg('war_xp_per_10') * v_hits)::integer;

  update public.players set energy = energy - p_energy where id = v_uid;
  perform private.add_xp(v_uid, v_xp);
  if w.kind = 'training' then
    v_gold := round(private.cfg('training_gold_per_10') * v_hits, 2);
    if v_gold > 0 then
      perform private.change_balance(v_uid, 'gold', v_gold, 'training_war', jsonb_build_object('war', w.id));
    end if;
  end if;

  if v_side = 'attacker' then
    update public.wars set attacker_damage = attacker_damage + v_damage where id = w.id;
  else
    update public.wars set defender_damage = defender_damage + v_damage where id = w.id;
  end if;
  insert into public.war_damage (war_id, player_id, side, damage)
    values (w.id, v_uid, v_side, v_damage)
    on conflict (war_id, player_id, side) do update set damage = public.war_damage.damage + excluded.damage;

  if v_army is not null then
    update public.armies set total_damage = total_damage + v_damage where id = v_army;
    update public.army_members set damage = damage + v_damage where player_id = v_uid;
  end if;

  return jsonb_build_object('damage', v_damage, 'xp', v_xp, 'gold', v_gold, 'side', v_side);
end;
$function$;
