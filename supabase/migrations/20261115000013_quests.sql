-- =====================================================================
-- Günlük görevler ve ilk giriş rehberi
--   İlerleme oyun fonksiyonlarına dokunmadan, tablolardaki değişikliklerden
--   tetikleyicilerle sayılır (çalışma enerjisi, savaş hasarı, pazar, perk, oy).
--   Gün İstanbul saatiyle döner. Görev ödülleri ve "hepsini bitir" bonusu altındır.
--   Rehber: oyunu tanıtan sıralı adımlar; her adım bir kez ödül verir.
-- =====================================================================

create table public.daily_quests (
  key text primary key,
  title text not null,
  target integer not null check (target > 0),
  gold numeric not null check (gold >= 0),
  route text not null, -- istemcide "Git" düğmesinin açacağı ekran
  sort smallint not null default 0
);

create table public.daily_progress (
  player_id uuid not null references public.players (id) on delete cascade,
  day date not null,
  quest text not null references public.daily_quests (key) on delete cascade,
  progress bigint not null default 0,
  claimed boolean not null default false,
  primary key (player_id, day, quest)
);
create index daily_progress_quest_idx on public.daily_progress (quest);

create table public.daily_bonus_claims (
  player_id uuid not null references public.players (id) on delete cascade,
  day date not null,
  primary key (player_id, day)
);

create table public.tutorial_steps (
  step smallint primary key,
  title text not null,
  hint text not null,
  gold numeric not null,
  route text not null
);

create table public.tutorial_claims (
  player_id uuid not null references public.players (id) on delete cascade,
  step smallint not null references public.tutorial_steps (step) on delete cascade,
  claimed_at timestamptz not null default now(),
  primary key (player_id, step)
);
create index tutorial_claims_step_idx on public.tutorial_claims (step);

alter table public.daily_quests enable row level security;
alter table public.daily_progress enable row level security;
alter table public.daily_bonus_claims enable row level security;
alter table public.tutorial_steps enable row level security;
alter table public.tutorial_claims enable row level security;
create policy daily_quests_read on public.daily_quests for select to authenticated using (true);
create policy daily_progress_read_own on public.daily_progress for select to authenticated using ((select auth.uid()) = player_id);
create policy daily_bonus_read_own on public.daily_bonus_claims for select to authenticated using ((select auth.uid()) = player_id);
create policy tutorial_steps_read on public.tutorial_steps for select to authenticated using (true);
create policy tutorial_claims_read_own on public.tutorial_claims for select to authenticated using ((select auth.uid()) = player_id);
revoke insert, update, delete on public.daily_quests, public.daily_progress, public.daily_bonus_claims,
  public.tutorial_steps, public.tutorial_claims from anon, authenticated;
revoke all on public.daily_quests, public.daily_progress, public.daily_bonus_claims,
  public.tutorial_steps, public.tutorial_claims from anon;

-- ---------------------------------------------------------------------
-- İlerleme sayacı ve tetikleyiciler
-- ---------------------------------------------------------------------
create or replace function private.today_tr()
returns date
language sql
stable
set search_path = ''
as $$
  select (now() at time zone 'Europe/Istanbul')::date;
$$;

create or replace function private.quest_add(p_player uuid, p_quest text, p_amount bigint)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.daily_progress (player_id, day, quest, progress)
    select p_player, private.today_tr(), p_quest, p_amount
    where p_player is not null and p_amount > 0 and exists (select 1 from public.daily_quests where key = p_quest)
  on conflict (player_id, day, quest) do update set progress = public.daily_progress.progress + excluded.progress;
$$;

create or replace function private.trg_quest_work()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.work_exp > old.work_exp then
    perform private.quest_add(new.id, 'work', new.work_exp - old.work_exp);
  end if;
  return null;
end;
$$;
create trigger quest_work after update of work_exp on public.players
  for each row execute function private.trg_quest_work();

create or replace function private.trg_quest_war()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.quest_add(new.player_id, 'war',
    new.damage - case when tg_op = 'UPDATE' then old.damage else 0 end);
  return null;
end;
$$;
create trigger quest_war after insert or update of damage on public.war_damage
  for each row execute function private.trg_quest_war();

create or replace function private.trg_quest_market_offer()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.quest_add(new.player_id, 'market', 1);
  return null;
end;
$$;
create trigger quest_market_offer after insert on public.market_offers
  for each row execute function private.trg_quest_market_offer();

create or replace function private.trg_quest_market_trade()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.quest_add(new.buyer_id, 'market', 1);
  perform private.quest_add(new.seller_id, 'market', 1);
  return null;
end;
$$;
create trigger quest_market_trade after insert on public.market_trades
  for each row execute function private.trg_quest_market_trade();

create or replace function private.trg_quest_perk()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.quest_add(new.player_id, 'perk', 1);
  return null;
end;
$$;
create trigger quest_perk after insert on public.perk_training
  for each row execute function private.trg_quest_perk();

create or replace function private.trg_quest_vote_election()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.quest_add(new.voter_id, 'vote', 1);
  return null;
end;
$$;
create trigger quest_vote_election after insert on public.election_votes
  for each row execute function private.trg_quest_vote_election();

create or replace function private.trg_quest_vote_law()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.quest_add(new.voter_id, 'vote', 1);
  return null;
end;
$$;
create trigger quest_vote_law after insert on public.law_votes
  for each row execute function private.trg_quest_vote_law();

-- Rehber adımlarının tamamlanıp tamamlanmadığı oyun durumundan okunur.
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
    else false end;
$$;

revoke all on function private.quest_add(uuid, text, bigint), private.trg_quest_work(), private.trg_quest_war(),
  private.trg_quest_market_offer(), private.trg_quest_market_trade(), private.trg_quest_perk(),
  private.trg_quest_vote_election(), private.trg_quest_vote_law(), private.tutorial_done(uuid, smallint)
  from public, anon, authenticated;

-- ---------------------------------------------------------------------
-- Oyun fonksiyonları
-- ---------------------------------------------------------------------
create or replace function public.quests_overview()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_day date := private.today_tr();
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  return jsonb_build_object(
    'day', v_day,
    'resets_at', ((v_day + 1)::timestamp at time zone 'Europe/Istanbul'),
    'quests', coalesce((
      select jsonb_agg(jsonb_build_object('key', q.key, 'title', q.title, 'target', q.target, 'gold', q.gold, 'route', q.route,
        'progress', least(q.target, coalesce(d.progress, 0)), 'claimed', coalesce(d.claimed, false)) order by q.sort)
      from public.daily_quests q
      left join public.daily_progress d on d.player_id = v_uid and d.day = v_day and d.quest = q.key), '[]'::jsonb),
    'bonus_gold', private.cfg('daily_quests_bonus_gold'),
    'bonus_claimed', exists (select 1 from public.daily_bonus_claims where player_id = v_uid and day = v_day),
    'daily_claimed', exists (select 1 from public.daily_rewards where player_id = v_uid and last_claim_date = v_day),
    'daily_streak', (select streak from public.daily_rewards where player_id = v_uid),
    'tutorial', coalesce((
      select jsonb_agg(jsonb_build_object('step', t.step, 'title', t.title, 'hint', t.hint, 'gold', t.gold, 'route', t.route,
        'done', private.tutorial_done(v_uid, t.step),
        'claimed', exists (select 1 from public.tutorial_claims c where c.player_id = v_uid and c.step = t.step)) order by t.step)
      from public.tutorial_steps t), '[]'::jsonb)
  );
end;
$$;

create or replace function public.claim_quest(p_quest text)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  q public.daily_quests;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into q from public.daily_quests where key = p_quest;
  if not found then
    raise exception 'görev bulunamadı' using errcode = 'P0001';
  end if;
  update public.daily_progress set claimed = true
    where player_id = v_uid and day = private.today_tr() and quest = q.key and progress >= q.target and not claimed;
  if not found then
    raise exception 'görev henüz bitmedi ya da ödül alındı' using errcode = 'P0001';
  end if;
  perform private.change_balance(v_uid, 'gold', q.gold, 'quest', jsonb_build_object('quest', q.key));
  return q.gold;
end;
$$;

create or replace function public.claim_quest_bonus()
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_day date := private.today_tr();
  v_gold numeric := private.cfg('daily_quests_bonus_gold');
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if (select count(*) from public.daily_progress where player_id = v_uid and day = v_day and claimed)
     < (select count(*) from public.daily_quests) then
    raise exception 'önce tüm görevlerin ödülünü al' using errcode = 'P0001';
  end if;
  begin
    insert into public.daily_bonus_claims (player_id, day) values (v_uid, v_day);
  exception when unique_violation then
    raise exception 'bugünün bonusu alındı' using errcode = 'P0001';
  end;
  perform private.change_balance(v_uid, 'gold', v_gold, 'quest_bonus', jsonb_build_object('day', v_day));
  return v_gold;
end;
$$;

create or replace function public.claim_tutorial(p_step smallint)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  t public.tutorial_steps;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into t from public.tutorial_steps where step = p_step;
  if not found then
    raise exception 'adım bulunamadı' using errcode = 'P0001';
  end if;
  if not private.tutorial_done(v_uid, t.step) then
    raise exception 'bu adım henüz yapılmadı' using errcode = 'P0001';
  end if;
  begin
    insert into public.tutorial_claims (player_id, step) values (v_uid, t.step);
  exception when unique_violation then
    raise exception 'ödül alındı' using errcode = 'P0001';
  end;
  perform private.change_balance(v_uid, 'gold', t.gold, 'tutorial', jsonb_build_object('step', t.step));
  return t.gold;
end;
$$;

revoke all on function public.quests_overview(), public.claim_quest(text), public.claim_quest_bonus(),
  public.claim_tutorial(smallint) from public, anon;
grant execute on function public.quests_overview(), public.claim_quest(text), public.claim_quest_bonus(),
  public.claim_tutorial(smallint) to authenticated;

-- Görevler (toplam 20 + bonus 10 = günde 30 altın; ekonomi tablosundaki hedefle aynı)
insert into public.daily_quests (key, title, target, gold, route, sort) values
  ('work', 'Fabrikada 100 enerji çalış', 100, 5, '/', 1),
  ('war', 'Savaşta 1.000 hasar ver', 1000, 5, '/savas', 2),
  ('perk', 'Bir perk eğitimi başlat', 1, 3, '/perkler', 3),
  ('market', 'Pazarda bir işlem yap', 1, 3, '/pazar', 4),
  ('vote', 'Seçimde ya da kanunda oy kullan', 1, 4, '/siyaset', 5)
on conflict (key) do update set title = excluded.title, target = excluded.target, gold = excluded.gold,
  route = excluded.route, sort = excluded.sort;

insert into public.tutorial_steps (step, title, hint, gold, route) values
  (1, 'Günlük ödülünü al', 'Her gün gir, seriyi büyüt. 7. gün en büyük ödül.', 2, '/'),
  (2, 'Fabrikada çalış', 'Ana üste "Çalış" de. Enerji harcar, maaş kazanırsın.', 3, '/'),
  (3, 'Bir perk eğit', 'Güç savaşta, Dayanıklılık fabrikada işe yarar. Perkler sekmesinden başlat.', 3, '/perkler'),
  (4, 'Eğitim savaşında vur', 'Savaş sekmesinde eğitim savaşına vur; XP ve altın kazan.', 3, '/savas'),
  (5, 'Pazarda işlem yap', 'Ekonomi → Pazar: bir teklif ver ya da birinden al.', 3, '/pazar'),
  (6, 'Başka bir ile git', 'Haritada bir ile dokun ve "Git" de.', 3, '/harita'),
  (7, 'Bir partiye katıl', 'Siyaset → Partiler: katıl ya da kendi partini kur. Seçimle meclise gir.', 5, '/siyaset'),
  (8, 'Bir orduya katıl', 'Savaş → Ordu: bir orduya katıl, komutanın hedefine vur.', 5, '/savas')
on conflict (step) do update set title = excluded.title, hint = excluded.hint, gold = excluded.gold, route = excluded.route;

insert into public.game_config (key, value, note) values
  ('daily_quests_bonus_gold', 10, 'tüm günlük görevleri bitirme bonusu (altın)')
on conflict (key) do update set value = excluded.value, note = excluded.note;
