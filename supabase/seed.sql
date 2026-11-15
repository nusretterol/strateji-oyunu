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
  ('work_money', 4200, 'çalışma başına para'),
  ('work_gold', 0.25, 'altın madeninde çalışma başına altın (rezerv varsa)'),
  ('work_xp', 20, 'çalışma başına deneyim'),
  ('xp_per_level', 100, 'seviye atlamak için gereken xp = seviye × bu değer'),
  ('start_money', 50000, 'yeni oyuncu başlangıç parası'),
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

insert into public.regions (name, country, state_id, health_index, education_index, military_index, development_index, gold_reserve, gold_reserve_max, oil_reserve, ore_reserve, is_starter)
select v.name, 'Türkiye', s.id, v.h, v.e, v.m, v.d, v.g, v.g, v.o, v.r, v.starter
from (values
  ('İstanbul', 9, 9, 10, 10, 670, 280, 210, true),
  ('Ankara', 9, 9, 9, 9, 520, 240, 260, true),
  ('İzmir', 8, 10, 8, 9, 480, 220, 230, true),
  ('Bursa', 7, 8, 7, 8, 430, 200, 320, true),
  ('Antalya', 8, 7, 6, 7, 410, 180, 190, true),
  ('Trabzon', 6, 7, 6, 6, 390, 160, 240, true),
  ('Edirne', 6, 6, 7, 6, 360, 170, 200, false),
  ('Kocaeli', 7, 8, 8, 8, 400, 300, 280, false),
  ('Çanakkale', 6, 7, 6, 6, 350, 150, 210, false),
  ('Bilecik', 5, 6, 5, 5, 330, 140, 260, false)
) as v(name, h, e, m, d, g, o, r, starter)
cross join (select id from public.states where name = 'Türkiye') s
on conflict (name) do nothing;

update public.states set capital_region_id = (select id from public.regions where name = 'Ankara')
where name = 'Türkiye';
