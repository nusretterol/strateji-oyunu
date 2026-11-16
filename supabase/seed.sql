-- Başlangıç ayarları: Ekonomi_Ayar_Tablosu.xlsx ile aynı değerler (ilk tahmin, betada ayarlanacak).
insert into public.game_config (key, value, note) values
  ('perk_k_money', 10, 'saniye; süre = k × seviye² × (1 − eğitim endeksi/50) × çarpanlar'),
  ('perk_k_gold', 0.8, 'saniye'),
  ('perk_premium_mult', 0.5, 'premium süre çarpanı'),
  ('perk_low_threshold_1', 100, 'bu seviyeye kadar süre × perk_low_mult_1'),
  ('perk_low_mult_1', 0.5, null),
  ('perk_low_threshold_2', 50, 'bu seviyeye kadar ayrıca × perk_low_mult_2'),
  ('perk_low_mult_2', 0.5, null),
  ('perk_money_coef', 30, 'para maliyeti = katsayı × seviye² (31. seviye ≈ 29 B para)'),
  ('perk_gold_coef', 0.003, 'altın maliyeti = yukarı yuvarla(katsayı × seviye²)'),
  ('perk_max', 200, 'perk tavanı'),
  ('perk_rush_gold_per_10min', 1, 'kalan süreyi altınla bitirme: başlayan her 10 dk için'),
  ('energy_max', 200, null),
  ('energy_max_premium', 300, null),
  ('work_energy', 10, 'çalışma başına enerji'),
  ('work_base_value', 12000, '10 enerjilik çalışmanın taban üretim değeri (para cinsinden)'),
  ('work_tax_pct', 10, 'devletin üretimden aldığı vergi %'),
  ('factory_level_bonus', 0.2, 'fabrika seviyesi başına üretim artışı'),
  ('work_endurance_bonus', 0.005, 'dayanıklılık puanı başına üretim artışı'),
  ('work_exp_full', 100000, 'tam tecrübe bonusu için harcanan enerji'),
  ('work_exp_bonus_max', 0.5, 'tecrübe bonusu tavanı'),
  ('factory_build_money', 500000, 'fabrika kurma parası'),
  ('factory_build_gold', 10, 'fabrika kurma altını'),
  ('factory_upgrade_money', 10000, 'yükseltme parası = katsayı × seviye²'),
  ('factory_upgrade_gold', 1, 'yükseltme altını = katsayı × seviye'),
  ('factory_max_level', 100, null),
  ('factory_max_per_player', 10, null),
  ('state_factory_wage_pct', 40, 'devlet fabrikalarında maaş %'),
  ('market_max_offers', 20, 'oyuncu başına açık pazar teklifi'),
  ('market_max_price', 1000000000, 'birim fiyat tavanı'),
  ('work_xp', 20, 'çalışma başına deneyim'),
  ('xp_per_level', 100, 'seviye atlamak için gereken xp = seviye × bu değer'),
  ('start_money', 250000, 'yeni oyuncu başlangıç parası'),
  ('streak_day_1', 5, null), ('streak_day_2', 5, null), ('streak_day_3', 10, null),
  ('streak_day_4', 10, null), ('streak_day_5', 15, null), ('streak_day_6', 20, null),
  ('streak_day_7', 40, null),
  ('daily_quests_gold', 30, 'günlük görevler toplamı (Faz 1 sonunda)'),
  ('exchange_money_per_gold', 1500, 'döviz ofisi taban kuru')
on conflict (key) do update set value = excluded.value, note = excluded.note;

insert into public.energy_regen (health_index, per_10min) values
  (1, 6), (2, 6), (3, 7), (4, 7), (5, 8), (6, 8), (7, 9), (8, 10), (9, 11), (10, 12), (11, 15)
on conflict (health_index) do update set per_10min = excluded.per_10min;

-- Başlangıç devleti ve bölgeleri. Tüm dünya haritası GeoJSON ile ayrı yüklenecek.
insert into public.states (name, gov_form) values ('Türkiye', 'presidential') on conflict (name) do nothing;

insert into public.regions (name, country, state_id, health_index, education_index, military_index, development_index, is_starter)
select v.name, 'Türkiye', s.id, v.h, v.e, v.m, v.d, v.starter
from (values
  ('İstanbul', 9, 9, 10, 10, true),
  ('Ankara', 9, 9, 9, 9, true),
  ('İzmir', 8, 10, 8, 9, true),
  ('Bursa', 7, 8, 7, 8, true),
  ('Antalya', 8, 7, 6, 7, true),
  ('Trabzon', 6, 7, 6, 6, true),
  ('Edirne', 6, 6, 7, 6, false),
  ('Kocaeli', 7, 8, 8, 8, false),
  ('Çanakkale', 6, 7, 6, 6, false),
  ('Bilecik', 5, 6, 5, 5, false)
) as v(name, h, e, m, d, starter)
cross join (select id from public.states where name = 'Türkiye') s
on conflict (name) do nothing;

-- Kaynaklar ve referans değerleri (maaş hesabı için; gerçek fiyatı pazar belirler)
insert into public.resources (key, name, unit_value, sort) values
  ('gold', 'Altın', 10000, 1),
  ('oil', 'Petrol', 200, 2),
  ('ore', 'Cevher', 150, 3),
  ('uranium', 'Uranyum', 1200, 4),
  ('diamonds', 'Elmas', 6000, 5)
on conflict (key) do update set name = excluded.name, unit_value = excluded.unit_value, sort = excluded.sort;

-- Bölge kaynak endeksleri (0 = yok, 10 = en zengin). Günlük rezerv = endeks × kaynak tabanı.
insert into public.region_resources (region_id, resource, idx, reserve, reserve_max)
select g.id, x.resource, x.idx, x.idx * b.base, x.idx * b.base
from (values
  ('İstanbul', 5, 2, 3, 0, 1), ('Ankara', 4, 3, 5, 2, 0), ('İzmir', 6, 1, 4, 0, 2),
  ('Bursa', 4, 0, 7, 1, 0), ('Antalya', 3, 4, 3, 0, 1), ('Trabzon', 5, 1, 6, 0, 0),
  ('Edirne', 3, 5, 2, 0, 0), ('Kocaeli', 2, 6, 4, 1, 0), ('Çanakkale', 6, 2, 3, 0, 1),
  ('Bilecik', 3, 0, 6, 3, 0)
) as v(name, gold, oil, ore, uranium, diamonds)
join public.regions g on g.name = v.name
cross join lateral (values ('gold', v.gold), ('oil', v.oil), ('ore', v.ore), ('uranium', v.uranium), ('diamonds', v.diamonds)) as x(resource, idx)
join (values ('gold', 400), ('oil', 25000), ('ore', 30000), ('uranium', 4000), ('diamonds', 800)) as b(resource, base) on b.resource = x.resource
on conflict (region_id, resource) do update set idx = excluded.idx, reserve_max = excluded.reserve_max;

-- Her bölgede, kaynağı olan her tür için bir devlet fabrikası
insert into public.factories (owner_id, region_id, resource, name, level, wage_pct)
select null, rr.region_id, rr.resource,
       g.name || ' ' || case rr.resource when 'gold' then 'Altın Madeni' when 'oil' then 'Petrol Sahası'
         when 'ore' then 'Cevher Madeni' when 'uranium' then 'Uranyum Madeni' else 'Elmas Madeni' end,
       1, (select value from public.game_config where key = 'state_factory_wage_pct')::smallint
from public.region_resources rr join public.regions g on g.id = rr.region_id
where rr.idx > 0
  and not exists (select 1 from public.factories f where f.region_id = rr.region_id and f.resource = rr.resource and f.owner_id is null);

update public.states set capital_region_id = (select id from public.regions where name = 'Ankara')
where name = 'Türkiye';
