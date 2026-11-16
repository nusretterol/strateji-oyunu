-- 38: Kapalı beta araçları.
--   * Ayar paketleri: 'beta' (hızlı tempo) ve 'launch' (açılış değerleri); yönetici tek tuşla uygular.
--     Bu migrasyon beta paketini hemen uygular.
--   * Uygulama hataları: istemci yakalanmamış hataları gönderir; aynı hata gruplanıp sayılır.
--   * Sezon sıfırlama: dünyanın başlangıç durumu (il sahipliği, endeksler, kaynaklar, devlet
--     fabrikaları) kaydedilir. private.season_reset hesapları korur, tüm ilerlemeyi sıfırlar ve
--     beta oyuncularına teşekkür rozeti + altın verir. Yalnızca SQL ile, onay metniyle çalışır.

-- ── Ayar paketleri
create table if not exists private.config_presets (
  preset text not null check (preset in ('beta', 'launch')),
  key text not null references public.game_config (key) on delete cascade,
  value numeric not null,
  primary key (preset, key)
);
insert into private.config_presets (preset, key, value) values
  ('beta', 'war_duration_sec', 7200),
  ('beta', 'election_vote_sec', 21600),
  ('beta', 'parliament_cycle_sec', 172800),
  ('beta', 'president_cycle_sec', 345600),
  ('launch', 'war_duration_sec', 21600),
  ('launch', 'election_vote_sec', 86400),
  ('launch', 'parliament_cycle_sec', 604800),
  ('launch', 'president_cycle_sec', 1209600)
on conflict (preset, key) do update set value = excluded.value;

create or replace function public.admin_apply_preset(p_preset text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(2);
begin
  if not exists (select 1 from private.config_presets where preset = p_preset) then
    raise exception 'ayar paketi bulunamadı' using errcode = 'P0001';
  end if;
  update public.game_config g set value = c.value
    from private.config_presets c where c.preset = p_preset and c.key = g.key;
  perform private.admin_log(v_uid, 'apply_preset', null, jsonb_build_object('preset', p_preset));
  return (select jsonb_object_agg(c.key, c.value) from private.config_presets c where c.preset = p_preset);
end;
$$;

-- Hangi paket şu an uygulanmış (değerler birebir tutuyorsa)
create or replace function public.admin_current_preset()
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select p.preset from (select distinct preset from private.config_presets) p
  where private.staff_level((select auth.uid())) >= 1
    and not exists (select 1 from private.config_presets c join public.game_config g on g.key = c.key
                    where c.preset = p.preset and g.value <> c.value)
  limit 1;
$$;

update public.game_config g set value = c.value
  from private.config_presets c where c.preset = 'beta' and c.key = g.key;

-- ── Uygulama hataları
create table if not exists public.client_errors (
  id bigint generated always as identity primary key,
  fingerprint text not null,
  message text not null,
  stack text,
  context jsonb not null default '{}'::jsonb,
  first_player uuid references public.players (id) on delete set null,
  players uuid[] not null default '{}',
  count integer not null default 1,
  first_seen timestamptz not null default now(),
  last_seen timestamptz not null default now(),
  resolved_at timestamptz
);
create unique index if not exists client_errors_open_fp_idx on public.client_errors (fingerprint) where resolved_at is null;
create index if not exists client_errors_last_idx on public.client_errors (last_seen desc) where resolved_at is null;
create index if not exists client_errors_player_idx on public.client_errors (first_player);
alter table public.client_errors enable row level security;
revoke all on public.client_errors from anon, authenticated;

create or replace function public.log_client_error(p_message text, p_stack text default null, p_context jsonb default '{}'::jsonb)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_msg text := left(coalesce(nullif(btrim(p_message), ''), 'bilinmeyen hata'), 500);
  -- Sayılar ve kimlikler gruplamayı bozmasın
  v_fp text := md5(regexp_replace(v_msg, '[0-9a-f]{8}-[0-9a-f-]{27}|\d+', '#', 'g'));
begin
  if v_uid is null then
    return;
  end if;
  -- Bir oyuncudan saatte en fazla 30 kayıt
  if (select count(*) from public.client_errors where v_uid = any (players) and last_seen > now() - interval '1 hour') >= 30 then
    return;
  end if;
  insert into public.client_errors (fingerprint, message, stack, context, first_player, players)
    values (v_fp, v_msg, left(p_stack, 4000), coalesce(p_context, '{}'::jsonb), v_uid, array[v_uid])
  on conflict (fingerprint) where resolved_at is null do update set
    count = public.client_errors.count + 1,
    last_seen = now(),
    context = excluded.context,
    players = case when v_uid = any (public.client_errors.players) or cardinality(public.client_errors.players) >= 50
                   then public.client_errors.players else public.client_errors.players || v_uid end;
end;
$$;

create or replace function public.mod_client_errors()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(1);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object('id', e.id, 'message', e.message, 'stack', left(e.stack, 1200), 'context', e.context,
             'count', e.count, 'players', cardinality(e.players), 'first_seen', e.first_seen, 'last_seen', e.last_seen,
             'first_player', (select nickname from public.players where id = e.first_player)) order by e.last_seen desc)
    from (select * from public.client_errors where resolved_at is null order by last_seen desc limit 50) e), '[]'::jsonb);
end;
$$;

create or replace function public.mod_resolve_client_error(p_id bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(1);
begin
  update public.client_errors set resolved_at = now() where id = p_id and resolved_at is null;
end;
$$;

-- ── Sezon başlangıç durumu
create table if not exists private.season_baseline_regions (
  region_id bigint primary key,
  state_id bigint,
  health_index smallint, education_index smallint, military_index smallint, development_index smallint
);
create table if not exists private.season_baseline_resources (
  region_id bigint not null,
  resource text not null,
  idx smallint not null,
  reserve_max numeric not null,
  primary key (region_id, resource)
);
create table if not exists private.season_baseline_states (
  state_id bigint primary key,
  capital_region_id bigint,
  work_tax_pct smallint
);

-- Başlangıç durumunu kaydeder (yalnızca bir kez; iller yüklendikten sonra çağrılmalı)
create or replace function private.capture_season_baseline()
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if exists (select 1 from private.season_baseline_regions) or not exists (select 1 from public.regions) then
    return false;
  end if;
  begin
    insert into private.season_baseline_regions
      select id, state_id, health_index, education_index, military_index, development_index from public.regions;
    insert into private.season_baseline_resources
      select region_id, resource, idx, reserve_max from public.region_resources;
    insert into private.season_baseline_states
      select id, capital_region_id, work_tax_pct from public.states;
    -- Test sırasında geçmiş yatırım kanunlarının etkisi geri alınır (en yeniden eskiye)
    update private.season_baseline_regions b set
      health_index = b.health_index - x.health, education_index = b.education_index - x.education,
      military_index = b.military_index - x.military, development_index = b.development_index - x.development
    from (select (params->>'region_id')::bigint as region_id,
                 count(*) filter (where params->>'index' = 'health') as health,
                 count(*) filter (where params->>'index' = 'education') as education,
                 count(*) filter (where params->>'index' = 'military') as military,
                 count(*) filter (where params->>'index' = 'development') as development
          from public.laws where status = 'passed' and kind = 'build' group by 1) x
    where x.region_id = b.region_id;
    update private.season_baseline_resources b set
      idx = greatest(0, b.idx - x.n),
      reserve_max = greatest(0, b.idx - x.n) * (select reserve_base from public.resources where key = b.resource)
    from (select (params->>'region_id')::bigint as region_id, params->>'resource' as resource, count(*) as n
          from public.laws where status = 'passed' and kind = 'develop' group by 1, 2) x
    where x.region_id = b.region_id and x.resource = b.resource;
  end;
  return true;
end;
$$;
revoke all on function private.capture_season_baseline() from public, anon, authenticated;
select private.capture_season_baseline();

insert into public.game_config (key, value, note) values
  ('season_beta_gold', 50, 'sezon sıfırlamada beta oyuncularına teşekkür altını')
on conflict (key) do nothing;
insert into public.achievements (key, title, description, icon, metric, threshold, gold, sort) values
  ('beta_tester', 'Kurucu oyuncu', 'Kapalı betaya katıldı', '🧪', 'manual', 1, 0, 0)
on conflict (key) do nothing;

-- Açılış: hesaplar, kullanıcı adları, ikamet, davetler, özel mesajlar, engeller, rehber ve
-- yönetim kayıtları kalır; oyun ilerlemesi ve dünya başlangıç durumuna döner.
-- Kullanım (Supabase SQL Editor): select private.season_reset('SEZONU SIFIRLA');
create or replace function private.season_reset(p_confirm text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_players integer;
begin
  if p_confirm is distinct from 'SEZONU SIFIRLA' then
    raise exception 'onay metni yanlış';
  end if;
  perform pg_advisory_xact_lock(hashtext('season_reset'));
  if not exists (select 1 from private.season_baseline_regions) then
    raise exception 'başlangıç durumu kaydedilmemiş: önce private.capture_season_baseline()';
  end if;

  -- Beta oyuncularına teşekkür rozeti
  insert into public.player_achievements (player_id, key)
    select id, 'beta_tester' from public.players on conflict do nothing;

  -- Oyun içeriği
  delete from public.market_offers;
  delete from public.market_trades;
  delete from public.war_damage;
  delete from public.wars where kind <> 'training';
  update public.wars set attacker_damage = 0, defender_damage = 0;
  delete from public.army_members;
  delete from public.armies;
  delete from public.election_votes;
  delete from public.election_candidates;
  delete from public.elections;
  delete from public.law_votes;
  delete from public.laws;
  delete from public.parliament_seats;
  delete from public.party_members;
  delete from public.parties;
  delete from public.treaties;
  delete from public.perk_training;
  delete from public.player_resources;
  delete from public.daily_progress;
  delete from public.daily_bonus_claims;
  delete from public.weekly_stats;
  delete from public.weekly_payouts;
  delete from public.article_awards;
  delete from public.newspapers;            -- makaleler, beğeniler, yorumlar, abonelikler da silinir
  delete from public.content_reports;
  delete from public.chat_reports;
  delete from public.chat_messages;
  delete from public.notifications;
  delete from public.player_events;
  delete from public.player_achievements where key <> 'beta_tester';
  delete from public.ledger;

  -- Dünya: oyuncu fabrikaları kalkar, devletler ve iller başlangıç durumuna döner
  update public.players set factory_id = null;
  delete from public.factories where owner_id is not null;
  update public.states set leader_id = null;
  update public.regions g set state_id = b.state_id, health_index = b.health_index, education_index = b.education_index,
      military_index = b.military_index, development_index = b.development_index
    from private.season_baseline_regions b where b.region_id = g.id;
  -- Sonradan kurulan (devrim) devletleri: ilsiz kaldılar, silinir
  delete from public.state_budget sb where not exists (select 1 from private.season_baseline_states b where b.state_id = sb.state_id);
  delete from public.states s where not exists (select 1 from private.season_baseline_states b where b.state_id = s.id);
  update public.states s set capital_region_id = b.capital_region_id, work_tax_pct = b.work_tax_pct
    from private.season_baseline_states b where b.state_id = s.id;
  update public.region_resources r set idx = b.idx, reserve_max = b.reserve_max, reserve = b.reserve_max
    from private.season_baseline_resources b where b.region_id = r.region_id and b.resource = r.resource;
  delete from public.region_resources r
    where not exists (select 1 from private.season_baseline_resources b where b.region_id = r.region_id and b.resource = r.resource);
  -- Endeksi sıfıra dönen kaynağın devlet fabrikası kapanır; kalanlar 1. seviyeye döner
  delete from public.factories f where f.owner_id is null
    and not exists (select 1 from public.region_resources r where r.region_id = f.region_id and r.resource = f.resource and r.idx > 0);
  update public.factories set level = 1, wage_pct = private.cfg('state_factory_wage_pct')::smallint where owner_id is null;
  update public.state_budget set amount = 0;

  -- Oyuncular: yeni başlamış gibi (ikamet ili kalır)
  update public.players p set
    level = 1, xp = 0, strength = 30, education = 30, endurance = 30,
    energy = private.cfg('energy_max')::integer, energy_updated_at = now(),
    money = private.cfg('start_money')::bigint, gold = private.cfg('season_beta_gold'),
    premium_until = null, region_id = p.home_region_id, work_exp = 0,
    travel_to = null, travel_started_at = null, travel_arrives_at = null, residence_changed_at = null,
    auto_work = false, invite_rewarded = false,
    factory_id = (select f.id from public.factories f where f.region_id = p.home_region_id and f.owner_id is null
                  and f.resource = 'gold' order by f.id limit 1);
  delete from public.daily_rewards;
  insert into public.daily_rewards (player_id) select id from public.players;
  get diagnostics v_players = row_count;

  insert into public.admin_actions (admin_id, action, details)
    values (null, 'season_reset', jsonb_build_object('players', v_players));
  return jsonb_build_object('players', v_players, 'at', now());
end;
$$;

revoke all on function private.season_reset(text) from public, anon, authenticated;
revoke all on function public.admin_apply_preset(text), public.admin_current_preset(), public.log_client_error(text, text, jsonb),
  public.mod_client_errors(), public.mod_resolve_client_error(bigint) from public, anon;
grant execute on function public.admin_apply_preset(text), public.admin_current_preset(), public.log_client_error(text, text, jsonb),
  public.mod_client_errors(), public.mod_resolve_client_error(bigint) to authenticated;
