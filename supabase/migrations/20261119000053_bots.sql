-- Botlar: beta döneminde oyunu canlı tutmak için 100 bot oyuncu. Normal oyuncu gibi görünürler (bot olduklarını
-- yalnız yönetim paneli gösterir). Fabrikada çalışır, stat eğitir, fabrika kurar, pazarda alım-satım teklifi verir,
-- partilere girer, seçimlerde ve kanunlarda oy kullanır, devletlerinin savaşlarında vururlar. Her şeyi oyuncuların
-- kullandığı aynı fonksiyonlarla (aynı kurallarla) yaparlar. Kanun önermez, cumhurbaşkanlığına aday olmazlar;
-- turnuva ve savaş ödülü almazlar. bots_enabled = 0 yapınca dururlar.

alter table public.players add column if not exists is_bot boolean not null default false;
revoke select (is_bot) on public.players from anon, authenticated;

create table if not exists private.bots (
  player_id uuid primary key references public.players (id) on delete cascade,
  persona text not null check (persona in ('worker', 'tycoon', 'politician', 'soldier')),
  activity numeric(3, 2) not null check (activity between 0 and 1),
  created_at timestamptz not null default now()
);

insert into public.game_config (key, value, note) values
  ('bots_enabled', 1, 'botlar çalışsın mı (1/0)'),
  ('bot_law_yes_pct', 75, 'botların kanunlara evet deme olasılığı (%)')
on conflict (key) do nothing;

-- Tek bot oluşturur (giriş yapamayan bir auth kaydıyla)
create or replace function private.create_bot(p_nick text, p_country text, p_persona text, p_activity numeric)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid := gen_random_uuid();
  v_region bigint;
  v_level integer := 1 + floor(power(random()::numeric, 1.6) * 30)::integer;
begin
  if exists (select 1 from public.players where nickname_lower = lower(p_nick)) then
    return null;
  end if;
  -- Ülkenin önerilen illerinde daha sık, diğer illerinde daha seyrek
  select id into v_region from public.regions
    where country = p_country
    order by case when is_starter then random()::numeric * 0.4 else random()::numeric end
    limit 1;
  if v_region is null then
    return null;
  end if;
  execute 'insert into auth.users (id, aud, role, email, raw_app_meta_data, created_at, updated_at)
           values ($1, ''authenticated'', ''authenticated'', $2, ''{"provider":"bot"}''::jsonb, now(), now())'
    using v_id, 'bot-' || replace(v_id::text, '-', '') || '@bots.invalid';
  insert into public.players (id, nickname, home_region_id, region_id, energy, energy_updated_at, money, gold, level, xp,
                              strength, education, endurance, work_exp, created_at, seen_at, factory_id, is_bot)
    values (v_id, p_nick, v_region, v_region,
            60 + floor(random()::numeric * 140)::integer, now(),
            300000 + floor(random()::numeric * 2700000)::bigint, 20 + floor(random()::numeric * 180),
            v_level, floor(random()::numeric * v_level * coalesce(private.cfg('xp_per_level'), 100)),
            30 + floor(random()::numeric * v_level * 3)::integer, 30 + floor(random()::numeric * v_level * 3)::integer, 30 + floor(random()::numeric * v_level * 3)::integer,
            floor(random()::numeric * v_level * 400)::bigint,
            now() - make_interval(days => 1 + floor(random()::numeric * 20)::integer, hours => floor(random()::numeric * 24)::integer),
            now() - make_interval(mins => floor(random()::numeric * 600)::integer),
            (select f.id from public.factories f where f.region_id = v_region and f.owner_id is null
              order by (f.resource = 'gold') desc, f.id limit 1),
            true);
  insert into public.daily_rewards (player_id) values (v_id) on conflict do nothing;
  perform private.give_start_pack(v_id);
  insert into private.bots (player_id, persona, activity) values (v_id, p_persona, p_activity);
  return v_id;
end;
$$;

-- Bot pazarı: kendi eski tekliflerini yeniler, elindeki kaynağı piyasa fiyatı civarında satar, ucuzdan alış teklifi verir
create or replace function private.bot_market(p_bot uuid, p_persona text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  o record;
  v_item text;
  v_have numeric;
  v_ref numeric;
  v_money bigint;
  v_amt numeric;
begin
  for o in select id from public.market_offers where player_id = p_bot and created_at < now() - interval '8 hours' loop
    begin
      perform public.cancel_offer(o.id);
    exception when others then null;
    end;
  end loop;
  if (select count(*) from public.market_offers where player_id = p_bot) >= 4 then
    return;
  end if;
  -- Satış: elindeki bir kaynağın bir kısmı
  select pr.resource, pr.amount into v_item, v_have from public.player_resources pr
    where pr.player_id = p_bot and pr.resource in ('oil', 'ore', 'coal', 'gas', 'uranium', 'diamonds') and pr.amount >= 20
    order by random()::numeric limit 1;
  if v_item is not null then
    v_ref := coalesce((select price from public.market_trades where item = v_item and created_at > now() - interval '3 days' order by id desc limit 1),
                      (select unit_value from public.resources where key = v_item));
    begin
      perform public.place_offer('sell', v_item, floor(v_have * (0.3 + random()::numeric * 0.3)), round(v_ref * (0.98 + random()::numeric * 0.22), 2));
    exception when others then null;
    end;
  end if;
  -- Alış: parasının küçük bir kısmıyla, piyasanın biraz altından
  v_money := (select money from public.players where id = p_bot);
  if random()::numeric < 0.5 and v_money > 400000 then
    v_item := (array['oil', 'ore', 'coal', 'gas', 'uranium', 'diamonds'])[1 + floor(random()::numeric * 6)::integer];
    v_ref := coalesce((select price from public.market_trades where item = v_item and created_at > now() - interval '3 days' order by id desc limit 1),
                      (select unit_value from public.resources where key = v_item));
    v_ref := round(v_ref * (0.8 + random()::numeric * 0.17), 2);
    v_amt := floor(least(v_money * 0.08 / v_ref, private.storage_limit(p_bot, v_item) * 0.3));
    if v_amt >= 1 then
      begin
        perform public.place_offer('buy', v_item, v_amt, v_ref);
      exception when others then null;
      end;
    end if;
  end if;
  -- Altın: zenginler ara sıra altın satar ya da alır
  if p_persona = 'tycoon' and random()::numeric < 0.4 then
    v_ref := coalesce((select price from public.market_trades where item = 'gold' and created_at > now() - interval '3 days' order by id desc limit 1),
                      (select unit_value from public.resources where key = 'gold'));
    begin
      if (select gold from public.players where id = p_bot) > 40 and random()::numeric < 0.6 then
        perform public.place_offer('sell', 'gold', 1 + floor(random()::numeric * 5), round(v_ref * (1.0 + random()::numeric * 0.15), 2));
      elsif v_money > 1000000 then
        perform public.place_offer('buy', 'gold', 1 + floor(random()::numeric * 3), round(v_ref * (0.85 + random()::numeric * 0.12), 2));
      end if;
    exception when others then null;
    end;
  end if;
end;
$$;

-- Bot ekonomisi: işi yoksa ilindeki en iyi fabrikaya girer, enerjisini çalışmaya ve savaşa harcar, stat eğitir,
-- zenginler fabrika kurar ve yükseltir
create or replace function private.bot_economy(p_bot uuid, p_persona text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  p public.players;
  v_f bigint;
  v_res text;
  v_e integer;
  v_war_e integer;
  v_war bigint;
  v_side text;
  v_state bigint;
begin
  p := private.refresh_energy(p_bot);
  if p.travel_to is not null then
    return;
  end if;
  -- Stat eğitimi
  if not exists (select 1 from public.perk_training where player_id = p_bot) and random()::numeric < 0.7 then
    begin
      perform public.start_perk(case when p_persona = 'soldier' then (array['strength', 'strength', 'endurance'])[1 + floor(random()::numeric * 3)::integer]
                                     else (array['strength', 'education', 'endurance'])[1 + floor(random()::numeric * 3)::integer] end, 'money');
    exception when others then null;
    end;
  end if;
  -- İş: fabrikası yoksa, başka ildeyse ya da ara sıra daha iyisine geçer
  if p.factory_id is null or random()::numeric < 0.05
     or (select region_id from public.factories where id = p.factory_id) is distinct from p.region_id then
    select f.id into v_f from public.factories f
      join public.region_resources rr on rr.region_id = f.region_id and rr.resource = f.resource
      where f.region_id = p.region_id and rr.reserve > 0 and (f.owner_id is null or f.owner_id <> p_bot)
      order by f.wage_pct * rr.idx * (0.8 + random()::numeric * 0.4) desc limit 1;
    if v_f is not null then
      begin
        perform public.join_factory(v_f);
      exception when others then null;
      end;
    end if;
  end if;
  -- Zenginler: fabrika kurar, ara sıra yükseltir
  if p_persona = 'tycoon' and random()::numeric < 0.3 then
    if (select count(*) from public.factories where owner_id = p_bot) < 2 and p.money > 800000 and p.gold >= 15 then
      select rr.resource into v_res from public.region_resources rr
        where rr.region_id = p.region_id and rr.idx > 0 order by rr.idx * (0.5 + random()::numeric) desc limit 1;
      if v_res is not null then
        begin
          perform public.build_factory(v_res, left(p.nickname || ' ' || (select name from public.resources where key = v_res), 30),
                                       40 + floor(random()::numeric * 16)::integer);
        exception when others then null;
        end;
      end if;
    elsif random()::numeric < 0.3 then
      select id into v_f from public.factories where owner_id = p_bot and upgrade_until is null order by level, id limit 1;
      if v_f is not null then
        begin
          perform public.upgrade_factory(v_f);
        exception when others then null;
        end;
      end if;
    end if;
  end if;
  -- Enerji: devletinin savaşı varsa bir kısmı cepheye, kalanı çalışmaya
  v_e := (p.energy / 10) * 10;
  if v_e < 10 then
    return;
  end if;
  v_state := private.citizen_state(p_bot);
  if v_state is not null and (p_persona = 'soldier' or random()::numeric < 0.4) then
    select x.id, case when x.attacker_state_id = v_state then 'attacker' else 'defender' end into v_war, v_side
      from public.wars x
      where x.finished_at is null and (x.ends_at is null or x.ends_at > now()) and x.kind <> 'training'
        and v_state in (x.attacker_state_id, x.defender_state_id)
      order by random()::numeric limit 1;
    if v_war is not null then
      v_war_e := case when p_persona = 'soldier' then v_e else greatest(10, (v_e / 20) * 10) end;
      begin
        perform public.hit_war(v_war, v_side, v_war_e, null);
        v_e := v_e - v_war_e;
      exception when others then null;
      end;
    end if;
  end if;
  if v_e >= 10 then
    begin
      perform public.work(v_e);
    exception when others then null;
    end;
  end if;
end;
$$;

-- Bot siyaseti: partiye girer (gerekirse kurar), seçimlerde ve kanunlarda oy kullanır. Kanun önermez, aday olmaz.
create or replace function private.bot_politics(p_bot uuid, p_persona text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_state bigint;
  v_party bigint;
  e record;
  l record;
  v_cand uuid;
  v_names text[] := array['Yeni Yol', 'Milli Birlik', 'Halkın Sesi', 'Adalet Hareketi', 'Hür Gelecek', 'Vatan Cephesi',
                          'Kalkınma', 'Demokrat Birlik', 'Refah ve Güç', 'Yükseliş', 'Ulusal Uyanış', 'Emek ve Barış',
                          'Özgür Halk', 'Cumhur İttifakı', 'Birlik ve Beraberlik', 'Doğu Rüzgarı', 'Bereket', 'Şafak'];
  v_name text;
begin
  v_state := private.citizen_state(p_bot);
  if v_state is null then
    return;
  end if;
  -- Parti
  if not exists (select 1 from public.party_members where player_id = p_bot) then
    if p_persona = 'politician' and (select count(*) from public.parties where state_id = v_state) < 3 and random()::numeric < 0.15 then
      v_name := v_names[1 + floor(random()::numeric * cardinality(v_names))::integer]
                || case when random()::numeric < 0.5 then ' Partisi' else ' Hareketi' end;
      if exists (select 1 from public.parties where name_lower = lower(v_name)) then
        v_name := left(v_name || ' ' || (select name from public.states where id = v_state), 30);
      end if;
      begin
        perform public.create_party(v_name, '#' || lpad(to_hex(floor(random()::numeric * 16777215)::integer), 6, '0'), null);
      exception when others then null;
      end;
    elsif random()::numeric < 0.5 then
      select pa.id into v_party from public.parties pa
        where pa.state_id = v_state
        order by (1 + (select count(*) from public.party_members m where m.party_id = pa.id)) * random()::numeric desc limit 1;
      if v_party is not null then
        begin
          perform public.join_party(v_party);
        exception when others then null;
        end;
      end if;
    end if;
  end if;
  -- Seçimler
  for e in select x.id, x.kind from public.elections x
           where x.state_id = v_state and x.finished_at is null and x.ends_at > now()
             and not exists (select 1 from public.election_votes v where v.election_id = x.id and v.voter_id = p_bot) loop
    begin
      if e.kind = 'parliament' then
        select pa.id into v_party from public.parties pa where pa.state_id = v_state
          order by (case when exists (select 1 from public.party_members m where m.party_id = pa.id and m.player_id = p_bot) then 5 else 1 end
                    + (select count(*) from public.party_members m where m.party_id = pa.id)) * random()::numeric desc limit 1;
        if v_party is not null then
          perform public.vote_election(e.id, v_party, null);
        end if;
      else
        -- Cumhurbaşkanlığı: gerçek oyuncu adaylar önde
        select c.player_id into v_cand from public.election_candidates c join public.players pl on pl.id = c.player_id
          where c.election_id = e.id order by (case when pl.is_bot then 1 else 3 end) * random()::numeric desc limit 1;
        if v_cand is not null then
          perform public.vote_election(e.id, null, v_cand);
        end if;
      end if;
    exception when others then null;
    end;
  end loop;
  -- Kanunlar
  for l in select x.id from public.laws x
           where x.state_id = v_state and x.status = 'voting' and x.ends_at > now()
             and not exists (select 1 from public.law_votes v where v.law_id = x.id and v.voter_id = p_bot) loop
    begin
      perform public.vote_law(l.id, random()::numeric * 100 < coalesce(private.cfg('bot_law_yes_pct'), 75));
    exception when others then null;
    end;
  end loop;
end;
$$;

-- Her 10 dakikada bir: etkin botlar sırayla hareket eder (her bot kendi kimliğiyle, oyuncu fonksiyonlarını çağırır)
create or replace function private.run_bots()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  b record;
  v_n integer := 0;
begin
  if coalesce(private.cfg('bots_enabled'), 0) = 0 then
    return 0;
  end if;
  for b in select pb.player_id, pb.persona, pb.activity from private.bots pb
           join public.players p on p.id = pb.player_id
           where p.banned_until is null or p.banned_until < now()
           order by random()::numeric loop
    continue when random()::numeric > b.activity;
    perform set_config('request.jwt.claim.sub', b.player_id::text, true);
    begin
      perform private.bot_economy(b.player_id, b.persona);
    exception when others then null;
    end;
    if random()::numeric < 0.35 then
      begin
        perform private.bot_market(b.player_id, b.persona);
      exception when others then null;
      end;
    end if;
    if random()::numeric < 0.4 then
      begin
        perform private.bot_politics(b.player_id, b.persona);
      exception when others then null;
      end;
    end if;
    update public.players set seen_at = now() where id = b.player_id;
    v_n := v_n + 1;
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
  -- Botların bildirimleri birikmesin
  delete from public.notifications n using private.bots pb
    where n.player_id = pb.player_id and n.created_at < now() - interval '1 day';
  return v_n;
end;
$$;

revoke all on function private.create_bot(text, text, text, numeric), private.bot_market(uuid, text), private.bot_economy(uuid, text),
  private.bot_politics(uuid, text), private.run_bots() from public, anon, authenticated;

-- 100 bot (bir kez; aynı adla bot varsa atlanır)
do $$
declare
  v record;
begin
  for v in select * from (values
  ('Kaya_Esra', 'Türkiye', 'worker', 0.51),
  ('Tuncay_1453', 'Türkiye', 'worker', 0.59),
  ('Yusuf1989', 'Türkiye', 'worker', 0.54),
  ('MustafaAksoy', 'Türkiye', 'soldier', 0.76),
  ('Onur2002', 'Türkiye', 'worker', 0.37),
  ('zekikara', 'Türkiye', 'worker', 0.39),
  ('Uğur_Kurt', 'Türkiye', 'worker', 0.48),
  ('AliReis', 'Türkiye', 'soldier', 0.86),
  ('gizemkara', 'Türkiye', 'tycoon', 0.72),
  ('ZeynepÖztürk', 'Türkiye', 'tycoon', 0.84),
  ('AliÖzdemir', 'Türkiye', 'politician', 0.74),
  ('Nur18', 'Türkiye', 'tycoon', 0.5),
  ('OzanŞ', 'Türkiye', 'worker', 0.45),
  ('denizözkan', 'Türkiye', 'politician', 0.79),
  ('uğurşimşek', 'Türkiye', 'worker', 0.73),
  ('Mustafa21', 'Türkiye', 'soldier', 0.49),
  ('ecedemir', 'Türkiye', 'tycoon', 0.64),
  ('Uçar_Seda', 'Türkiye', 'tycoon', 0.86),
  ('Gizem1989', 'Türkiye', 'worker', 0.63),
  ('Halil_bozkurt', 'Türkiye', 'politician', 0.62),
  ('ismail_usta', 'Türkiye', 'tycoon', 0.83),
  ('uğur_1923', 'Türkiye', 'politician', 0.44),
  ('Onur1905', 'Türkiye', 'politician', 0.8),
  ('theElif', 'Türkiye', 'politician', 0.78),
  ('theSeda', 'Türkiye', 'tycoon', 0.36),
  ('Hasan1905', 'Türkiye', 'soldier', 0.61),
  ('ayşeçelik', 'Türkiye', 'soldier', 0.55),
  ('Büşra5', 'Türkiye', 'worker', 0.69),
  ('volkan_sahin', 'Türkiye', 'soldier', 0.9),
  ('Cem1903', 'Türkiye', 'tycoon', 0.91),
  ('Hasan_Çetin', 'Türkiye', 'tycoon', 0.58),
  ('Deniz_27', 'Türkiye', 'worker', 0.62),
  ('deryaaydın', 'Türkiye', 'politician', 0.41),
  ('Erdem_Hasan', 'Türkiye', 'worker', 0.82),
  ('NecatiKoç', 'Türkiye', 'worker', 0.73),
  ('İsmail10', 'Türkiye', 'worker', 0.77),
  ('Kaya_Furkan', 'Türkiye', 'politician', 0.58),
  ('Çetin_Yusuf', 'Türkiye', 'soldier', 0.48),
  ('Korkmaz_Gökhan', 'Türkiye', 'tycoon', 0.81),
  ('Kerem54', 'Türkiye', 'worker', 0.91),
  ('Öztürk_Furkan', 'Türkiye', 'worker', 0.7),
  ('Derya18', 'Türkiye', 'tycoon', 0.83),
  ('Yıldız_Oğuz', 'Türkiye', 'tycoon', 0.57),
  ('Kerem1905', 'Türkiye', 'soldier', 0.72),
  ('Selim1903', 'Türkiye', 'soldier', 0.68),
  ('gökhan_61', 'Türkiye', 'worker', 0.5),
  ('Ozan_27', 'Türkiye', 'worker', 0.41),
  ('mustafa_tr', 'Türkiye', 'worker', 0.58),
  ('TuncayYılmaz', 'Türkiye', 'worker', 0.65),
  ('HüseyinK', 'Türkiye', 'politician', 0.43),
  ('OnurÖ', 'Türkiye', 'tycoon', 0.75),
  ('Kerem_Kaya', 'Türkiye', 'politician', 0.39),
  ('Akın_Ceren', 'Türkiye', 'worker', 0.39),
  ('Furkan_Özkan', 'Türkiye', 'worker', 0.52),
  ('Mustafa_55', 'Türkiye', 'soldier', 0.4),
  ('Halil24', 'Türkiye', 'soldier', 0.6),
  ('Kerem_Aslan', 'Türkiye', 'worker', 0.95),
  ('tuncaykara', 'Türkiye', 'worker', 0.41),
  ('HasanReis', 'Türkiye', 'worker', 0.42),
  ('Demir_Necati', 'Türkiye', 'worker', 0.64),
  ('shirin_27', 'İran', 'soldier', 0.54),
  ('BabakReis', 'İran', 'tycoon', 0.51),
  ('rezaahmadi', 'İran', 'tycoon', 0.5),
  ('SinaR', 'İran', 'politician', 0.7),
  ('BabakAhmadi', 'İran', 'tycoon', 0.76),
  ('Kaveh1967', 'İran', 'tycoon', 0.64),
  ('ShirinHan', 'İran', 'worker', 0.78),
  ('Dimitar2002', 'Bulgaristan', 'soldier', 0.93),
  ('georgi_01', 'Bulgaristan', 'soldier', 0.63),
  ('GeorgiD', 'Bulgaristan', 'worker', 0.73),
  ('stoyan_16', 'Bulgaristan', 'worker', 0.47),
  ('Elena2002', 'Bulgaristan', 'worker', 0.92),
  ('Ammar93', 'Irak', 'soldier', 0.75),
  ('yasir_beyim', 'Irak', 'soldier', 0.8),
  ('AlTikriti_Ammar', 'Irak', 'politician', 0.41),
  ('SaifSalman', 'Irak', 'politician', 0.63),
  ('Hiba_Kadhim', 'Irak', 'worker', 0.88),
  ('theMaria', 'Yunanistan', 'tycoon', 0.83),
  ('DimitrisGeorgiou', 'Yunanistan', 'politician', 0.63),
  ('DimitrisPappas', 'Yunanistan', 'politician', 0.64),
  ('StavrosP', 'Yunanistan', 'soldier', 0.8),
  ('NikosHan', 'Yunanistan', 'worker', 0.63),
  ('Fadi_Khoury', 'Suriye', 'worker', 0.46),
  ('MahmoudHan', 'Suriye', 'worker', 0.82),
  ('theMahmoud', 'Suriye', 'worker', 0.75),
  ('Khoury_Khaled', 'Suriye', 'politician', 0.93),
  ('Orxan54', 'Azerbaycan', 'worker', 0.5),
  ('Tural39', 'Azerbaycan', 'worker', 0.46),
  ('theRashad', 'Azerbaycan', 'tycoon', 0.45),
  ('ilkin_61', 'Azerbaycan', 'tycoon', 0.49),
  ('Nino_16', 'Gürcistan', 'soldier', 0.74),
  ('Tsiklauri_Nino', 'Gürcistan', 'politician', 0.65),
  ('NikaBeridze', 'Gürcistan', 'worker', 0.55),
  ('narek_07', 'Ermenistan', 'worker', 0.87),
  ('ArmenSargsyan', 'Ermenistan', 'worker', 0.38),
  ('haykharutyunyan', 'Ermenistan', 'politician', 0.37),
  ('DervişDenktaş', 'KKTC', 'soldier', 0.6),
  ('tufan_sahin', 'KKTC', 'politician', 0.48),
  ('marioschristodoulou', 'Güney Kıbrıs', 'soldier', 0.62),
  ('Costas_reis', 'Güney Kıbrıs', 'politician', 0.94)
  ) as t(nick, country, persona, activity) loop
    perform private.create_bot(v.nick, v.country, v.persona, v.activity);
  end loop;
end;
$$;

create or replace function private.tour_players(p_week date, p_kind text, p_limit integer)
returns table (rank bigint, player_id uuid, name text, value bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select rank() over (order by case p_kind when 'damage' then w.damage else w.work end desc),
         w.player_id, p.nickname, case p_kind when 'damage' then w.damage else w.work end
  from public.weekly_stats w join public.players p on p.id = w.player_id
  where w.week = p_week and not p.is_bot and case p_kind when 'damage' then w.damage else w.work end > 0
  order by 1, p.nickname
  limit p_limit;
$$;

create or replace function private.tour_groups(p_week date, p_kind text, p_limit integer)
returns table (rank bigint, group_id bigint, name text, value bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select rank() over (order by t.total desc), t.id, t.name, t.total
  from (
    select pa.id, pa.name, sum(w.damage)::bigint as total
    from public.parties pa join public.party_members m on m.party_id = pa.id
    join public.weekly_stats w on w.player_id = m.player_id and w.week = p_week
    join public.players pl on pl.id = m.player_id and not pl.is_bot
    where p_kind = 'party'
    group by pa.id, pa.name
    union all
    select a.id, a.name, sum(w.damage)::bigint
    from public.armies a join public.army_members m on m.army_id = a.id
    join public.weekly_stats w on w.player_id = m.player_id and w.week = p_week
    join public.players pl on pl.id = m.player_id and not pl.is_bot
    where p_kind = 'army'
    group by a.id, a.name
  ) t
  where t.total > 0
  order by 1, t.name
  limit p_limit;
$$;

create or replace function private.pay_tournament(p_week date)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  m record;
  v_gold numeric;
  v_n integer := 0;
  k text;
begin
  if p_week >= private.week_tr() then
    return 0;
  end if;
  perform pg_advisory_xact_lock(hashtext('tournament:' || p_week));
  if exists (select 1 from public.weekly_payouts where week = p_week) then
    return 0;
  end if;
  foreach k in array array['damage', 'work'] loop
    for r in select * from private.tour_players(p_week, k, 3) loop
      v_gold := coalesce(private.cfg('tour_gold_' || least(r.rank, 3)), 0);
      insert into public.weekly_payouts (week, category, rank, player_id, name, value, gold)
        values (p_week, k, r.rank, r.player_id, r.name, r.value, v_gold) on conflict do nothing;
      if v_gold > 0 then
        perform private.change_balance(r.player_id, 'gold', v_gold, 'tournament', jsonb_build_object('week', p_week, 'category', k, 'rank', r.rank));
        perform private.notify(r.player_id, 'tournament_reward', jsonb_build_object('category', k, 'rank', r.rank, 'gold', v_gold), '/turnuva');
      end if;
      v_n := v_n + 1;
    end loop;
  end loop;
  foreach k in array array['party', 'army'] loop
    for r in select * from private.tour_groups(p_week, k, 1) loop
      v_gold := coalesce(private.cfg('tour_group_gold'), 0);
      insert into public.weekly_payouts (week, category, rank, player_id, name, value, gold)
        values (p_week, k, 1, null, r.name, r.value, v_gold) on conflict do nothing;
      for m in
        select pm.player_id from public.party_members pm where k = 'party' and pm.party_id = r.group_id
        union
        select am.player_id from public.army_members am where k = 'army' and am.army_id = r.group_id
      loop
        if v_gold > 0 and not exists (select 1 from public.players where id = m.player_id and is_bot) then
          perform private.change_balance(m.player_id, 'gold', v_gold, 'tournament', jsonb_build_object('week', p_week, 'category', k, 'rank', 1));
          perform private.notify(m.player_id, 'tournament_reward', jsonb_build_object('category', k, 'rank', 1, 'gold', v_gold, 'group', r.name), '/turnuva');
        end if;
      end loop;
      v_n := v_n + 1;
    end loop;
  end loop;
  -- Hiç kazanan yoksa da hafta kapandı diye işaretlenir
  insert into public.weekly_payouts (week, category, rank, player_id, name, value, gold)
    values (p_week, 'closed', 0, null, '-', 0, 0) on conflict do nothing;
  return v_n;
end;
$$;

create or replace function private.trg_war_rewards()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  v_gold numeric;
  v_region text;
begin
  if old.finished_at is null and new.finished_at is not null and new.kind <> 'training' and new.winner is not null then
    select name into v_region from public.regions where id = new.region_id;
    for r in
      select d.player_id, d.damage, row_number() over (order by d.damage desc, d.player_id) as rn
      from public.war_damage d join public.players pl on pl.id = d.player_id and not pl.is_bot
      where d.war_id = new.id and d.side = new.winner and d.damage > 0
      order by d.damage desc limit 3
    loop
      v_gold := coalesce(private.cfg('war_top_gold_' || r.rn), 0);
      if v_gold > 0 then
        perform private.change_balance(r.player_id, 'gold', v_gold, 'war_reward', jsonb_build_object('war', new.id, 'rank', r.rn));
        perform private.notify(r.player_id, 'war_reward',
          jsonb_build_object('war', new.id, 'region', v_region, 'rank', r.rn, 'gold', v_gold), '/savas');
      end if;
    end loop;
  end if;
  return new;
end;
$$;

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
      'nickname', p.nickname, 'is_bot', p.is_bot, 'role', p.role, 'level', p.level, 'money', p.money, 'gold', p.gold, 'energy', p.energy,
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

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('bots', '3,13,23,33,43,53 * * * *', 'select private.run_bots()');
  end if;
end;
$$;
