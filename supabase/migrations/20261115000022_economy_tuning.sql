-- Ekonomi ayarı: kahraman seviyesi 100'de biter, fabrika 100. seviyeye ulaşılabilir hale gelir,
-- para kazanmak kolaylaşır (daha yüksek maaş, başlangıç parası, görevlerden para ödülü).

insert into public.game_config (key, value, note) values
  ('level_max', 100, 'Kahraman seviyesi üst sınırı'),
  ('daily_quests_bonus_money', 100000, 'Tüm günlük görevler bitince verilen para bonusu')
on conflict (key) do nothing;

update public.game_config set value = 10000 where key = 'factory_upgrade_money';   -- 100.000 × sv² → 10.000 × sv²
update public.game_config set value = 1 where key = 'factory_upgrade_gold';        -- 5 × sv → 1 × sv altın
update public.game_config set value = 100000 where key = 'factory_build_money';    -- 250.000 → 100.000
update public.game_config set value = 12000 where key = 'work_base_value';         -- maaş ve üretim %50 artar
update public.game_config set value = 250000 where key = 'start_money';            -- yeni oyuncu hemen fabrika kurabilir

-- Seviye 100'de durur; XP birikmez.
create or replace function private.add_xp(p_player uuid, p_xp integer)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_max integer := coalesce(private.cfg('level_max'), 100)::integer;
begin
  update public.players set xp = xp + p_xp where id = p_player and level < v_max;
  -- Seviye eşiği: seviye × xp_per_level
  update public.players
    set level = level + 1, xp = case when level + 1 >= v_max then 0 else xp - level * private.cfg('xp_per_level')::bigint end
    where id = p_player and level < v_max and xp >= level * private.cfg('xp_per_level')::bigint;
end;
$$;

-- Günlük görevler altına ek olarak para da verir.
alter table public.daily_quests add column money bigint not null default 0;
update public.daily_quests set money = 25000;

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
  if q.money > 0 then
    perform private.change_balance(v_uid, 'money', q.money, 'quest', jsonb_build_object('quest', q.key));
  end if;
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
  v_money numeric := coalesce(private.cfg('daily_quests_bonus_money'), 0);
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
  if v_money > 0 then
    perform private.change_balance(v_uid, 'money', v_money, 'quest_bonus', jsonb_build_object('day', v_day));
  end if;
  return v_gold;
end;
$$;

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
      select jsonb_agg(jsonb_build_object('key', q.key, 'title', q.title, 'target', q.target, 'gold', q.gold, 'money', q.money, 'route', q.route,
        'progress', least(q.target, coalesce(d.progress, 0)), 'claimed', coalesce(d.claimed, false)) order by q.sort)
      from public.daily_quests q
      left join public.daily_progress d on d.player_id = v_uid and d.day = v_day and d.quest = q.key), '[]'::jsonb),
    'bonus_gold', private.cfg('daily_quests_bonus_gold'),
    'bonus_money', coalesce(private.cfg('daily_quests_bonus_money'), 0),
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
