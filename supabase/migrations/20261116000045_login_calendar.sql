-- 30 günlük giriş takvimi: her gün girip ödül alınır, ödül gün gün büyür.
-- Gün atlanırsa takvim sıfırlanmaz, kalınan günden devam eder. 7, 14, 21 ve 30. gün sandık (büyük ödül);
-- 30. gün ayrıca premium günü verir. 30. günden sonra takvim yeniden 1. günden başlar.
-- Ayrıca: "üst üste giriş" serisi artık 7'de başa dönmüyor (önceden 30 günlük seri başarımı hiç alınamıyordu).

alter table public.daily_rewards add column if not exists cal_day smallint not null default 0 check (cal_day between 0 and 30);
update public.daily_rewards set cal_day = least(streak, 30) where cal_day = 0 and streak > 0;

create table if not exists public.login_calendar (
  day smallint primary key check (day between 1 and 30),
  money bigint not null check (money >= 0),
  gold numeric not null check (gold >= 0),
  premium_days smallint not null default 0,
  chest boolean not null default false
);
alter table public.login_calendar enable row level security;
revoke all on public.login_calendar from anon, authenticated;

-- Ödül tablosu: normal günler artan para + altın; 7/14/21/30 sandık
insert into public.login_calendar (day, money, gold, premium_days, chest)
select d,
       case when d in (7, 14, 21, 30) then 100000 * (d / 7) + case when d = 30 then 200000 else 0 end
            else 20000 + d * 2500 end,
       case d when 7 then 40 when 14 then 60 when 21 then 90 when 30 then 150 else 5 + d / 4 end,
       case when d = 30 then 3 else 0 end,
       d in (7, 14, 21, 30)
from generate_series(1, 30) d
on conflict (day) do nothing;

create or replace function public.daily_calendar()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  d public.daily_rewards;
  v_today date := (now() at time zone 'Europe/Istanbul')::date;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into d from public.daily_rewards where player_id = v_uid;
  return jsonb_build_object(
    'claimed_today', coalesce(d.last_claim_date = v_today, false),
    -- Bugün alındıysa alınan gün, alınmadıysa sıradaki gün
    'day', case when d.last_claim_date = v_today then greatest(d.cal_day, 1) else coalesce(d.cal_day, 0) % 30 + 1 end,
    'claimed_days', case when d.last_claim_date = v_today then greatest(d.cal_day, 1) else coalesce(d.cal_day, 0) % 30 end,
    'streak', coalesce(d.streak, 0),
    'rewards', (select jsonb_agg(jsonb_build_object('day', c.day, 'money', c.money, 'gold', c.gold,
                                                   'premium_days', c.premium_days, 'chest', c.chest) order by c.day)
                from public.login_calendar c)
  );
end;
$$;

create or replace function public.claim_daily_reward()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  d public.daily_rewards;
  v_today date := (now() at time zone 'Europe/Istanbul')::date;
  v_day integer;
  v_streak integer;
  c public.login_calendar;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if not exists (select 1 from public.players where id = v_uid) then
    raise exception 'oyuncu bulunamadı';
  end if;
  insert into public.daily_rewards (player_id) values (v_uid) on conflict do nothing;
  select * into d from public.daily_rewards where player_id = v_uid for update;
  if d.last_claim_date = v_today then
    raise exception 'bugünün ödülü alındı' using errcode = 'P0001';
  end if;
  v_day := d.cal_day % 30 + 1;
  v_streak := case when d.last_claim_date = v_today - 1 then d.streak + 1 else 1 end;
  select * into c from public.login_calendar where day = v_day;
  update public.daily_rewards set streak = least(v_streak, 32000), cal_day = v_day, last_claim_date = v_today
    where player_id = v_uid;
  if c.money > 0 then
    perform private.change_balance(v_uid, 'money', c.money, 'daily_reward', jsonb_build_object('day', v_day));
  end if;
  if c.gold > 0 then
    perform private.change_balance(v_uid, 'gold', c.gold, 'daily_reward', jsonb_build_object('day', v_day));
  end if;
  if c.premium_days > 0 then
    update public.players
      set premium_until = greatest(coalesce(premium_until, now()), now()) + make_interval(days => c.premium_days)
      where id = v_uid;
  end if;
  return jsonb_build_object('day', v_day, 'money', c.money, 'gold', c.gold, 'premium_days', c.premium_days,
                            'chest', c.chest, 'streak', v_streak);
end;
$$;

revoke all on function public.daily_calendar(), public.claim_daily_reward() from public, anon;
grant execute on function public.daily_calendar(), public.claim_daily_reward() to authenticated;
