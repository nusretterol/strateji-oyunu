-- 100 bot daha ve 10 parti. Partileri ülkelerinin siyasetçi botları kurar; diğer botların çoğu
-- kendi devletindeki partilerden birine katılır. (Hepsi oyuncu fonksiyonlarıyla, aynı kurallarla yapılır.)

do $$
declare
  v record;
begin
  for v in select * from (values
  ('MuratHan', 'Türkiye', 'soldier', 0.61),
  ('zeynepavcı', 'Türkiye', 'worker', 0.56),
  ('MelisA', 'Türkiye', 'soldier', 0.51),
  ('Hakan_Arslan', 'Türkiye', 'worker', 0.63),
  ('theCan', 'Türkiye', 'worker', 0.43),
  ('Oğuz2002', 'Türkiye', 'soldier', 0.76),
  ('aslı_kartal', 'Türkiye', 'worker', 0.88),
  ('HakanReis', 'Türkiye', 'tycoon', 0.6),
  ('YusufReis', 'Türkiye', 'politician', 0.87),
  ('DamlaŞimşek', 'Türkiye', 'tycoon', 0.88),
  ('SelinHan', 'Türkiye', 'worker', 0.75),
  ('necatidemir', 'Türkiye', 'worker', 0.58),
  ('Hakan3', 'Türkiye', 'soldier', 0.73),
  ('Furkan_Sarı', 'Türkiye', 'tycoon', 0.62),
  ('Yılmaz_Derya', 'Türkiye', 'soldier', 0.65),
  ('Orhan1907', 'Türkiye', 'worker', 0.72),
  ('Özkan44', 'Türkiye', 'tycoon', 0.85),
  ('Furkan_komutan', 'Türkiye', 'tycoon', 0.43),
  ('Hakan_Keskin', 'Türkiye', 'soldier', 0.95),
  ('PınarHan', 'Türkiye', 'worker', 0.81),
  ('Orhan1967', 'Türkiye', 'worker', 0.9),
  ('Ahmet19', 'Türkiye', 'tycoon', 0.39),
  ('Esra_Avcı', 'Türkiye', 'worker', 0.52),
  ('OğuzReis', 'Türkiye', 'worker', 0.69),
  ('Kaya_Mehmet', 'Türkiye', 'soldier', 0.73),
  ('HüseyinReis', 'Türkiye', 'tycoon', 0.75),
  ('MerveReis', 'Türkiye', 'worker', 0.94),
  ('batuhan_efe', 'Türkiye', 'politician', 0.78),
  ('MehmetReis', 'Türkiye', 'politician', 0.4),
  ('İsmail_42', 'Türkiye', 'tycoon', 0.85),
  ('MustafaReis', 'Türkiye', 'worker', 0.72),
  ('Korkmaz55', 'Türkiye', 'tycoon', 0.82),
  ('Barış91', 'Türkiye', 'tycoon', 0.83),
  ('Öztürk_Onur', 'Türkiye', 'worker', 0.79),
  ('İremHan', 'Türkiye', 'worker', 0.39),
  ('theKaan', 'Türkiye', 'worker', 0.74),
  ('Elif_kaptan', 'Türkiye', 'politician', 0.78),
  ('Esra_07', 'Türkiye', 'worker', 0.9),
  ('hakankara', 'Türkiye', 'politician', 0.72),
  ('MehmetHan', 'Türkiye', 'politician', 0.79),
  ('CerenHan', 'Türkiye', 'worker', 0.79),
  ('Kaan55', 'Türkiye', 'worker', 0.95),
  ('CanReis', 'Türkiye', 'tycoon', 0.79),
  ('Mustafa_han', 'Türkiye', 'soldier', 0.42),
  ('tuba_42', 'Türkiye', 'worker', 0.64),
  ('Çelik76', 'Türkiye', 'politician', 0.7),
  ('theFurkan', 'Türkiye', 'politician', 0.53),
  ('Özkan_Ece', 'Türkiye', 'politician', 0.49),
  ('ElifYılmaz', 'Türkiye', 'soldier', 0.57),
  ('HalilAksoy', 'Türkiye', 'tycoon', 0.58),
  ('Tekin_Zeynep', 'Türkiye', 'politician', 0.39),
  ('babakjafari', 'İran', 'worker', 0.45),
  ('farhadjafari', 'İran', 'worker', 0.59),
  ('theBabak', 'İran', 'worker', 0.91),
  ('Nasrin_Rezaei', 'İran', 'worker', 0.93),
  ('Omid_71', 'İran', 'worker', 0.62),
  ('Navid1967', 'İran', 'politician', 0.55),
  ('Ali1989', 'İran', 'soldier', 0.56),
  ('ArashReis', 'İran', 'tycoon', 0.6),
  ('Dimitar_kartal', 'Bulgaristan', 'worker', 0.76),
  ('Dimitrov_Kalina', 'Bulgaristan', 'soldier', 0.64),
  ('BorisReis', 'Bulgaristan', 'politician', 0.65),
  ('Nikolai_aslan', 'Bulgaristan', 'politician', 0.51),
  ('georgipopov', 'Bulgaristan', 'soldier', 0.94),
  ('Ivanov_Kalina', 'Bulgaristan', 'worker', 0.92),
  ('AmmarHan', 'Irak', 'tycoon', 0.54),
  ('MustafaAbbas', 'Irak', 'worker', 0.69),
  ('yasirsalman', 'Irak', 'tycoon', 0.61),
  ('Omar1907', 'Irak', 'worker', 0.42),
  ('Zaid_Salman', 'Irak', 'politician', 0.44),
  ('theNoor', 'Irak', 'worker', 0.78),
  ('theDimitris', 'Yunanistan', 'worker', 0.94),
  ('Eleni33', 'Yunanistan', 'soldier', 0.75),
  ('Giorgos1903', 'Yunanistan', 'soldier', 0.47),
  ('NikosReis', 'Yunanistan', 'politician', 0.73),
  ('GiorgosHan', 'Yunanistan', 'soldier', 0.73),
  ('stavrospappas', 'Yunanistan', 'soldier', 0.78),
  ('TarekN', 'Suriye', 'soldier', 0.55),
  ('Nasser49', 'Suriye', 'worker', 0.91),
  ('SamerReis', 'Suriye', 'worker', 0.8),
  ('Khaled1967', 'Suriye', 'tycoon', 0.79),
  ('RanaS', 'Suriye', 'worker', 0.73),
  ('theOrxan', 'Azerbaycan', 'worker', 0.73),
  ('Ismayilov28', 'Azerbaycan', 'worker', 0.94),
  ('Huseynov_Orxan', 'Azerbaycan', 'worker', 0.36),
  ('AyselReis', 'Azerbaycan', 'politician', 0.91),
  ('Hasanov70', 'Azerbaycan', 'tycoon', 0.51),
  ('LevanM', 'Gürcistan', 'politician', 0.95),
  ('Lomidze_Levan', 'Gürcistan', 'politician', 0.9),
  ('giorgilomidze', 'Gürcistan', 'soldier', 0.83),
  ('SandroM', 'Gürcistan', 'soldier', 0.39),
  ('ani_komutan', 'Ermenistan', 'worker', 0.91),
  ('Ani_Grigoryan', 'Ermenistan', 'politician', 0.44),
  ('Sargsyan_Ani', 'Ermenistan', 'tycoon', 0.85),
  ('emine_55', 'KKTC', 'worker', 0.4),
  ('gülsen_efe', 'KKTC', 'politician', 0.95),
  ('Talat77', 'KKTC', 'tycoon', 0.73),
  ('costas_dayi', 'Güney Kıbrıs', 'soldier', 0.5),
  ('MichalisReis', 'Güney Kıbrıs', 'tycoon', 0.6),
  ('Costas84', 'Güney Kıbrıs', 'worker', 0.4)
  ) as t(nick, country, persona, activity) loop
    perform private.create_bot(v.nick, v.country, v.persona, v.activity);
  end loop;
end;
$$;

do $$
declare
  v record;
  v_leader uuid;
  b record;
  v_party bigint;
begin
  for v in select * from (values
    ('Türkiye', 'Yeni Yol Partisi', '#E53935'),
    ('Türkiye', 'Milli Birlik Partisi', '#1E88E5'),
    ('Türkiye', 'Halkın Sesi Partisi', '#FDD835'),
    ('Türkiye', 'Hür Gelecek Hareketi', '#43A047'),
    ('İran', 'Pars Birlik Partisi', '#8E24AA'),
    ('Yunanistan', 'Ege Demokrat Partisi', '#00ACC1'),
    ('Bulgaristan', 'Balkan Kalkınma Partisi', '#FB8C00'),
    ('Irak', 'Dicle Ulusal Hareketi', '#6D4C41'),
    ('Azerbaycan', 'Hazar Yükseliş Partisi', '#3949AB'),
    ('Gürcistan', 'Kafkas Özgürlük Partisi', '#D81B60')
  ) as t(country, name, color) loop
    continue when exists (select 1 from public.parties where name_lower = lower(v.name));
    -- Lider: o ülkenin partisiz bir botu (siyasetçiler önce)
    select p.id into v_leader from public.players p join private.bots pb on pb.player_id = p.id
      join public.regions g on g.id = p.home_region_id
      where g.country = v.country and not exists (select 1 from public.party_members m where m.player_id = p.id)
      order by (pb.persona = 'politician') desc, p.level desc limit 1;
    continue when v_leader is null;
    if (select gold from public.players where id = v_leader) < private.cfg('party_create_gold') then
      perform private.change_balance(v_leader, 'gold', private.cfg('party_create_gold'), 'bot_party_seed');
    end if;
    perform set_config('request.jwt.claim.sub', v_leader::text, true);
    perform public.create_party(v.name, v.color, null);
  end loop;
  -- Partisiz botların çoğu kendi devletindeki bir partiye katılır
  for b in select p.id from public.players p join private.bots pb on pb.player_id = p.id
           where not exists (select 1 from public.party_members m where m.player_id = p.id) order by random() loop
    continue when random() > 0.75;
    select pa.id into v_party from public.parties pa
      where pa.state_id = private.citizen_state(b.id) order by random() limit 1;
    continue when v_party is null;
    perform set_config('request.jwt.claim.sub', b.id::text, true);
    begin
      perform public.join_party(v_party);
    exception when others then null;
    end;
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
end;
$$;
