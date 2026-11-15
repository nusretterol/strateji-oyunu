"""Türkiye il sınırları GeoJSON'undan oyun haritası verisi üretir.

Kullanım: python3 -I scripts/build_map.py <tr-cities-utf8.json> <çıktı klasörü>
Kaynak: github.com/cihadturhan/tr-geojson (OpenStreetMap, ODbL) — oyunda atıf gösterilir.
Çıktılar:
  src/game/mapData.ts            : sadeleştirilmiş SVG yolları ve etiket noktaları
  supabase/data/regions_tr.sql   : il merkezleri (enlem/boylam) ve komşuluklar
"""
import json
import math
import sys
from collections import defaultdict

SRC, OUT = sys.argv[1], sys.argv[2]
LAT0 = 39.0
K = 60.0  # derece başına piksel
COS = math.cos(math.radians(LAT0))
RENAME = {'Afyon': 'Afyonkarahisar'}

feats = json.load(open(SRC, encoding='utf-8'))['features']
for f in feats:  # Polygon'ları MultiPolygon biçimine getir
    if f['geometry']['type'] == 'Polygon':
        f['geometry'] = {'type': 'MultiPolygon', 'coordinates': [f['geometry']['coordinates']]}
allpts = [pt for f in feats for poly in f['geometry']['coordinates'] for ring in poly for pt in ring]
lon_min = min(p[0] for p in allpts); lon_max = max(p[0] for p in allpts)
lat_min = min(p[1] for p in allpts); lat_max = max(p[1] for p in allpts)
PAD = 8


def proj(lon, lat):
    return ((lon - lon_min) * COS * K + PAD, (lat_max - lat) * K + PAD)


W = round((lon_max - lon_min) * COS * K + 2 * PAD)
H = round((lat_max - lat_min) * K + 2 * PAD)


def dp(pts, tol):
    if len(pts) < 3:
        return pts
    (x1, y1), (x2, y2) = pts[0], pts[-1]
    dx, dy = x2 - x1, y2 - y1
    norm = math.hypot(dx, dy) or 1e-9
    imax, dmax = 0, -1
    for i in range(1, len(pts) - 1):
        x, y = pts[i]
        d = abs(dy * x - dx * y + x2 * y1 - y2 * x1) / norm
        if d > dmax:
            imax, dmax = i, d
    if dmax > tol:
        return dp(pts[:imax + 1], tol)[:-1] + dp(pts[imax:], tol)
    return [pts[0], pts[-1]]


def area(ring):
    return 0.5 * sum(ring[i][0] * ring[i + 1][1] - ring[i + 1][0] * ring[i][1] for i in range(len(ring) - 1))


def centroid(ring):
    a = area(ring) or 1e-9
    cx = sum((ring[i][0] + ring[i + 1][0]) * (ring[i][0] * ring[i + 1][1] - ring[i + 1][0] * ring[i][1]) for i in range(len(ring) - 1)) / (6 * a)
    cy = sum((ring[i][1] + ring[i + 1][1]) * (ring[i][0] * ring[i + 1][1] - ring[i + 1][0] * ring[i][1]) for i in range(len(ring) - 1)) / (6 * a)
    return cx, cy


regions = []
grid = defaultdict(set)  # komşuluk: aynı sınır noktalarını paylaşan iller
for f in feats:
    name = RENAME.get(f['properties']['name'], f['properties']['name'])
    parts = []
    biggest = None
    for poly in f['geometry']['coordinates']:
        outer = poly[0]
        for lon, lat in outer:
            grid[(round(lon, 2), round(lat, 2))].add(name)
        ring = [proj(lon, lat) for lon, lat in outer]
        a = abs(area(ring))
        if biggest is None or a > biggest[0]:
            biggest = (a, outer, ring)
        if a < 3:  # küçük adacıklar
            continue
        # Kapalı halka: iki yarıya bölüp sadeleştir (uçları aynı noktaysa DP çöker)
        mid = len(ring) // 2
        s = dp(ring[:mid + 1], 0.7)[:-1] + dp(ring[mid:], 0.7)
        if len(s) < 4:
            continue
        parts.append('M' + 'L'.join(f'{x:.1f},{y:.1f}' for x, y in s[:-1]) + 'Z')
    cx, cy = centroid(biggest[2])
    lon_c = sum(p[0] for p in biggest[1]) / len(biggest[1])
    lat_c = sum(p[1] for p in biggest[1]) / len(biggest[1])
    regions.append({'name': name, 'd': ''.join(parts), 'cx': round(cx, 1), 'cy': round(cy, 1),
                    'lat': round(lat_c, 4), 'lon': round(lon_c, 4)})

pairs = defaultdict(int)
for names in grid.values():
    ns = sorted(names)
    for i in range(len(ns)):
        for j in range(i + 1, len(ns)):
            pairs[(ns[i], ns[j])] += 1
neighbors = sorted(p for p, c in pairs.items() if c >= 2)
# Boğaz ve körfez geçişleri (kara sınırı yok ama deniz yolu var)
for a, b in [('İstanbul', 'Yalova'), ('Çanakkale', 'Tekirdağ')]:
    pair = tuple(sorted((a, b)))
    if pair not in neighbors:
        neighbors.append(pair)
neighbors.sort()

regions.sort(key=lambda r: r['name'])
with open(f'{OUT}/src/game/mapData.ts', 'w', encoding='utf-8') as fh:
    fh.write('// scripts/build_map.py ile üretildi; elle düzenlemeyin.\n')
    fh.write('// Kaynak: © OpenStreetMap katkıcıları (ODbL), github.com/cihadturhan/tr-geojson\n')
    fh.write('export type MapRegion = { name: string; d: string; cx: number; cy: number };\n')
    fh.write(f'export const MAP_WIDTH = {W};\nexport const MAP_HEIGHT = {H};\n')
    fh.write('export const MAP_REGIONS: MapRegion[] = ')
    fh.write(json.dumps([{k: r[k] for k in ('name', 'd', 'cx', 'cy')} for r in regions], ensure_ascii=False))
    fh.write(';\n')

def q(s):
    return "'" + s.replace("'", "''") + "'"

with open(f'{OUT}/supabase/data/regions_tr.sql', 'w', encoding='utf-8') as fh:
    vals = ',\n'.join(f"  ({q(r['name'])}, {r['lat']}, {r['lon']})" for r in regions)
    kom = ',\n'.join(f'  ({q(a)}, {q(b)})' for a, b in neighbors)
    fh.write(f"""-- scripts/build_map.py ile üretildi. Seed'den sonra çalıştırılır; tekrar çalıştırmak güvenli.
-- Türkiye'nin 81 ili: merkez koordinatları, komşuluklar, kaynak endeksleri ve devlet fabrikaları.
-- Elle ayarlanmış ilk 10 ilin endeksleri korunur; diğerleri ad üzerinden sabit (deterministik) üretilir.

insert into public.regions (name, country, state_id, health_index, education_index, military_index, development_index, is_starter, lat, lon)
select v.name, 'Türkiye', s.id,
       4 + abs(hashtext(v.name || ':h')) % 5, 4 + abs(hashtext(v.name || ':e')) % 5,
       4 + abs(hashtext(v.name || ':m')) % 5, 4 + abs(hashtext(v.name || ':d')) % 5,
       false, v.lat, v.lon
from (values
{vals}
) as v(name, lat, lon)
cross join (select id from public.states where name = 'Türkiye') s
on conflict (name) do update set lat = excluded.lat, lon = excluded.lon;

insert into public.region_neighbors (a, b)
select least(ra.id, rb.id), greatest(ra.id, rb.id)
from (values
{kom}
) as k(a, b)
join public.regions ra on ra.name = k.a
join public.regions rb on rb.name = k.b
on conflict do nothing;

insert into public.region_resources (region_id, resource, idx, reserve, reserve_max)
select g.id, x.resource, x.idx, x.idx * x.base, x.idx * x.base
from public.regions g
cross join lateral (
  select 'gold' as resource, 1 + abs(hashtext(g.name || ':gold')) % 6 as idx, 400 as base
  union all select 'oil', case when abs(hashtext(g.name || ':oil')) % 10 < 5 then 0 else 1 + abs(hashtext(g.name || ':oil2')) % 6 end, 25000
  union all select 'ore', abs(hashtext(g.name || ':ore')) % 8, 30000
  union all select 'uranium', case when abs(hashtext(g.name || ':ur')) % 10 < 8 then 0 else 1 + abs(hashtext(g.name || ':ur2')) % 4 end, 4000
  union all select 'diamonds', case when abs(hashtext(g.name || ':di')) % 10 < 8 then 0 else 1 + abs(hashtext(g.name || ':di2')) % 3 end, 800
) x
on conflict (region_id, resource) do nothing;

insert into public.factories (owner_id, region_id, resource, name, level, wage_pct)
select null, rr.region_id, rr.resource,
       g.name || ' ' || case rr.resource when 'gold' then 'Altın Madeni' when 'oil' then 'Petrol Sahası'
         when 'ore' then 'Cevher Madeni' when 'uranium' then 'Uranyum Madeni' else 'Elmas Madeni' end,
       1, (select value from public.game_config where key = 'state_factory_wage_pct')::smallint
from public.region_resources rr join public.regions g on g.id = rr.region_id
where rr.idx > 0
  and not exists (select 1 from public.factories f where f.region_id = rr.region_id and f.resource = rr.resource and f.owner_id is null);
""")

print('boyut', W, H, 'il', len(regions), 'komşuluk', len(neighbors))
print('ts KB', round(sum(len(r['d']) for r in regions) / 1024))
lonely = [r['name'] for r in regions if not any(r['name'] in p for p in neighbors)]
print('komşusuz', lonely)
