-- KKTC'nin altı ilçeye bölünmesi (canlı veritabanı için tek seferlik; tekrar çalıştırmak güvenli).
-- Eski tek bölge "Kuzey Kıbrıs" Lefkoşa olur: kimliği, sakinleri, fabrikaları ve savaşları korunur.
update public.regions set name = 'Lefkoşa' where name = 'Kuzey Kıbrıs';
update public.factories set name = replace(name, 'Kuzey Kıbrıs', 'Lefkoşa') where owner_id is null and name like 'Kuzey Kıbrıs %';
-- KKTC bölgelerinin eski komşulukları yeni sınırlara göre baştan kurulur
delete from public.region_neighbors n using public.regions g where g.country = 'KKTC' and g.id in (n.a, n.b);

insert into public.states (name, gov_form, color)
select v.name, 'presidential', v.color
from (values
  ('KKTC', '#FF5A6E')
) as v(name, color)
on conflict (name) do nothing;

-- Gelişmişlik: başkent 4, diğerleri ülke tabanı (+0/+1); endeksler = kademe × 2 − 1 (+0/+1)
insert into public.regions (name, country, state_id, health_index, education_index, military_index, development_index, is_starter, lat, lon)
select v.name, v.country, s.id,
       least(11, greatest(1, t.tier * 2 - 1 + abs(hashtext(v.name || ':h')) % 2)),
       least(11, greatest(1, t.tier * 2 - 1 + abs(hashtext(v.name || ':e')) % 2)),
       least(11, greatest(1, t.tier * 2 - 1 + abs(hashtext(v.name || ':m')) % 2)),
       least(11, greatest(1, t.tier * 2 - 1 + abs(hashtext(v.name || ':d')) % 2)),
       false, v.lat, v.lon
from (values
  ('Lefkoşa', 'KKTC', 35.104, 33.4558, 4, 0),
  ('Girne', 'KKTC', 35.3351, 33.3064, 3, 0),
  ('Gazimağusa', 'KKTC', 35.0728, 33.8313, 3, 0),
  ('Güzelyurt', 'KKTC', 35.2318, 33.0301, 3, 0),
  ('İskele', 'KKTC', 35.4677, 34.1497, 3, 0),
  ('Lefke', 'KKTC', 35.1297, 32.8326, 3, 0)
) as v(name, country, lat, lon, base, oil)
join public.states s on s.name = v.country
cross join lateral (select case when v.base = 4 then 4 else least(5, v.base + abs(hashtext(v.name || ':t')) % 2) end as tier) t
on conflict (name) do update set lat = excluded.lat, lon = excluded.lon;

update public.states s set capital_region_id = g.id
from (values
  ('KKTC', 'Lefkoşa')
) as c(state, region)
join public.regions g on g.name = c.region
where s.name = c.state and s.capital_region_id is null;

insert into public.region_neighbors (a, b)
select least(ra.id, rb.id), greatest(ra.id, rb.id)
from (values
  ('Ayia Napa', 'Gazimağusa'),
  ('Gazimağusa', 'Larnaka'),
  ('Gazimağusa', 'Lefkoşa'),
  ('Gazimağusa', 'İskele'),
  ('Girne', 'Güzelyurt'),
  ('Girne', 'Lefkoşa'),
  ('Girne', 'Mersin'),
  ('Girne', 'İskele'),
  ('Güney Lefkoşa', 'Güzelyurt'),
  ('Güney Lefkoşa', 'Lefke'),
  ('Güney Lefkoşa', 'Lefkoşa'),
  ('Güzelyurt', 'Lefke'),
  ('Güzelyurt', 'Lefkoşa'),
  ('Hatay', 'İskele'),
  ('Larnaka', 'Lefkoşa'),
  ('Lefkoşa', 'İskele')
) as k(a, b)
join public.regions ra on ra.name = k.a
join public.regions rb on rb.name = k.b
on conflict do nothing;

-- Kaynaklar: Türkiye ile aynı kural; petrol eğilimli ülkelerde petrol endeksi en az eğilim + 1
insert into public.region_resources (region_id, resource, idx, reserve, reserve_max)
select g.id, x.resource, x.idx, x.idx * x.base, x.idx * x.base
from public.regions g
join (values

  ('Lefkoşa', 0),
  ('Girne', 0),
  ('Gazimağusa', 0),
  ('Güzelyurt', 0),
  ('İskele', 0),
  ('Lefke', 0)
) as o(name, oil) on o.name = g.name
cross join lateral (
  select 'gold' as resource, 1 + abs(hashtext(g.name || ':gold')) % 6 as idx, 400 as base
  union all select 'oil', case when o.oil > 0 then least(10, o.oil + 1 + abs(hashtext(g.name || ':oil2')) % 5)
                               when abs(hashtext(g.name || ':oil')) % 10 < 5 then 0 else 1 + abs(hashtext(g.name || ':oil2')) % 6 end, 25000
  union all select 'ore', abs(hashtext(g.name || ':ore')) % 8, 30000
  union all select 'uranium', case when abs(hashtext(g.name || ':ur')) % 10 < 8 then 0 else 1 + abs(hashtext(g.name || ':ur2')) % 4 end, 4000
  union all select 'diamonds', case when abs(hashtext(g.name || ':di')) % 10 < 8 then 0 else 1 + abs(hashtext(g.name || ':di2')) % 3 end, 800
) x
on conflict (region_id, resource) do nothing;

insert into public.factories (owner_id, region_id, resource, name, level, wage_pct)
select null, rr.region_id, rr.resource,
       left(g.name, 15) || ' ' || case rr.resource when 'gold' then 'Altın Madeni' when 'oil' then 'Petrol Sahası'
         when 'ore' then 'Cevher Madeni' when 'uranium' then 'Uranyum Madeni' else 'Elmas Madeni' end,
       1, (select value from public.game_config where key = 'state_factory_wage_pct')::smallint
from public.region_resources rr join public.regions g on g.id = rr.region_id
where rr.idx > 0 and g.country <> 'Türkiye'
  and not exists (select 1 from public.factories f where f.region_id = rr.region_id and f.resource = rr.resource and f.owner_id is null);
