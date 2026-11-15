-- Gelişmişlik puanı (1–5): sağlık, eğitim, askeri ve kalkınma endekslerinin ortalaması.
-- Ortalama ≥ 8,5 → 5 · ≥ 6,5 → 4 · ≥ 4,5 → 3 · ≥ 2,5 → 2 · altı → 1
-- Endeksler değiştikçe kendiliğinden güncellenir; haritanın renkleri buna göre çizilir.
alter table public.regions add column dev_score smallint generated always as (
  case
    when health_index + education_index + military_index + development_index >= 34 then 5
    when health_index + education_index + military_index + development_index >= 26 then 4
    when health_index + education_index + military_index + development_index >= 18 then 3
    when health_index + education_index + military_index + development_index >= 10 then 2
    else 1
  end
) stored;
