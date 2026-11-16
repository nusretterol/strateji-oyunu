"""Türkiye ve komşu ülkelerin bölge sınırlarından oyun haritası verisi üretir.

Kullanım: python3 -I scripts/build_world.py <tr-cities-utf8.json> <ne_10m_admin_1_states_provinces.geojson> <çıktı klasörü>
Kaynaklar:
  Türkiye illeri : github.com/cihadturhan/tr-geojson (© OpenStreetMap katkıcıları, ODbL)
  Komşu ülkeler  : Natural Earth 1:10m Admin-1 (kamu malı), github.com/nvkelso/natural-earth-vector
Çıktılar:
  src/game/mapData.ts              : sadeleştirilmiş SVG yolları, etiket noktaları, ülke, Türkiye kutusu
  supabase/data/regions_world.sql  : komşu ülke devletleri, bölgeleri, komşulukları, kaynakları ve devlet fabrikaları
"""
import json
import math
import sys
import unicodedata
from collections import defaultdict

TR_SRC, NE_SRC, OUT = sys.argv[1], sys.argv[2], sys.argv[3]
K = 60.0  # derece başına piksel
PAD = 8

# Komşu ülkeler: oyundaki adı, rengi, başkent bölgesi, gelişmişlik tabanı (1-5), petrol eğilimi
COUNTRIES = {
    'GRC': ('Yunanistan', '#7FA7FF', 'Attika', 3, 0),
    'BGR': ('Bulgaristan', '#5FD68A', 'Sofya', 3, 0),
    'GEO': ('Gürcistan', '#FF7A90', 'Tiflis', 2, 0),
    'ARM': ('Ermenistan', '#FFB04D', 'Erivan', 2, 0),
    'AZE': ('Azerbaycan', '#3FD0C9', 'Abşeron', 2, 2),
    'IRN': ('İran', '#9BD34D', 'Tahran', 2, 2),
    'IRQ': ('Irak', '#D9A066', 'Bağdat', 2, 3),
    'SYR': ('Suriye', '#C792EA', 'Şam', 1, 1),
    'CYN': ('KKTC', '#FF5A6E', 'Lefkoşa', 3, 0),
    'CYP': ('Güney Kıbrıs', '#A9B8CC', 'Güney Lefkoşa', 3, 0),
}
# Natural Earth'te tek parça olan bölgeler, ilçe merkezlerine göre (Voronoi) bölünür.
# Kıyı ve ülke sınırı aynen korunur; yalnızca ilçeler arası çizgiler yaklaşıktır.
SPLIT = {
    'Northern Cyprus': [
        ('Lefkoşa', 33.36, 35.19), ('Girne', 33.32, 35.34), ('Gazimağusa', 33.94, 35.12),
        ('Güzelyurt', 32.99, 35.20), ('İskele', 33.89, 35.29), ('Lefke', 32.85, 35.11),
    ],
}
# İngiliz üsleri bulundukları Güney Kıbrıs bölgesine katılır
ALIAS_A3 = {'ESB': 'CYP', 'WSB': 'CYP'}

# Natural Earth adı → oyundaki Türkçe ad (birleştirmeler dahil)
NAMES = {
    'Grad Sofiya': 'Sofya', 'Sofia': 'Sofya İli',
    'Ayion Oros': 'Orta Makedonya',
    'UNDOF': 'Kuneytire',
    'Hasaka (Al Haksa)': 'Haseke', 'Idlib': 'İdlib', 'Rif Dimashq': 'Şam Kırsalı', "Dar`a": 'Dera',
    'Ninawa': 'Musul', "At-Ta'mim": 'Kerkük', 'Dhi-Qar': 'Zi Kar',
    'Northern Cyprus': 'Kuzey Kıbrıs', 'Larnaca': 'Larnaka', 'Dhekelia': 'Larnaka', 'Famagusta': 'Ayia Napa',
    'Nicosia': 'Güney Lefkoşa', 'Limassol': 'Limasol', 'Akrotiri': 'Limasol', 'Paphos': 'Baf',
    'Ajaria': 'Acara', 'Anatoliki Makedonia kai Thraki': 'Doğu Makedonya', 'Chahar Mahall and Bakhtiari': 'Çaharmahal',
    'Kohgiluyeh and Buyer Ahmad': 'Kohgiluye', 'Sistan and Baluchestan': 'Belucistan',
    'Racha-Lechkhumi-Kvemo Svaneti': 'Raca-Leçhumi', 'Samegrelo-Zemo Svaneti': 'Samegrelo', 'Shirak': 'Şirak', 'Armavir': 'Armavir', 'Ararat': 'Ararat', 'Syunik': 'Syunik',
}
AZE_GROUPS = {
    'Aran Economic Region': 'Aran', 'Ganja-Gazakh Economic Region': 'Gence-Kazak',
    'Yukhari Garabakh Economic Region': 'Yukarı Karabağ', 'Naxçıvan Autonomous Republic': 'Nahçıvan',
    'Shaki-Zaqatala Economic Region': 'Şeki-Zakatala', 'Lankaran Economic Region': 'Lenkeran',
    'Guba-Khachmaz Economic Region': 'Kuba-Haçmaz', 'Kalbajar-Lachin Economic Region': 'Kelbecer-Laçin',
    'Absheron Economic Region': 'Abşeron', 'Daghlig Shirvan Economic Region': 'Dağlık Şirvan',
}
SUFFIXES = [' Eyaleti', ' İdari Bölgesi', ' Bölgesi', ' kazası', ' İli', ' ili', ' Özerk Cumhuriyeti']
# Natural Earth'teki Türkiye il adları → oyundaki ad (yalnız sınır komşuluğu hesabı için)
TR_FIX = {'K. Maras': 'Kahramanmaraş', 'Kinkkale': 'Kırıkkale', 'Zinguldak': 'Zonguldak', 'Afyonkarahisar': 'Afyonkarahisar'}
# Deniz yolları (kara sınırı yok ama yakın)
SEA = [('Girne', 'Mersin'), ('İskele', 'Hatay'), ('Baf', 'Antalya'), ('Kuzey Ege', 'İzmir'), ('Kuzey Ege', 'Çanakkale'), ('Güney Ege', 'Muğla'), ('Girit', 'Güney Ege'),
       ('Girit', 'Attika'), ('İstanbul', 'Yalova'), ('Çanakkale', 'Tekirdağ')]


def fold(s):
    s = s.replace('ı', 'i').replace('İ', 'I')
    return ''.join(c for c in unicodedata.normalize('NFKD', s) if not unicodedata.combining(c)).lower()


def ne_name(p):
    if p['adm0_a3'] == 'AZE':
        return AZE_GROUPS[p['region']]
    if p['name'] in NAMES:
        return NAMES[p['name']]
    n = p.get('name_tr') or p['name']
    for s in SUFFIXES:
        if n.endswith(s):
            n = n[: -len(s)]
    return n.strip()


def multi(geom):
    return [geom['coordinates']] if geom['type'] == 'Polygon' else geom['coordinates']


# --- Kaynakları oku
tr_feats = json.load(open(TR_SRC, encoding='utf-8'))['features']
tr_names = []
items = []  # (ad, ülke kodu, polygonlar)
for f in tr_feats:
    name = {'Afyon': 'Afyonkarahisar'}.get(f['properties']['name'], f['properties']['name'])
    tr_names.append(name)
    items.append((name, 'TUR', multi(f['geometry'])))

ne = json.load(open(NE_SRC, encoding='utf-8'))['features']


def split_feature(f, seeds):
    # shapely yalnızca bölme gerektiğinde gerekir
    from shapely.geometry import MultiPoint, Point, mapping, shape
    from shapely.ops import voronoi_diagram
    geom = shape(f['geometry'])
    cells = voronoi_diagram(MultiPoint([(lon, lat) for _, lon, lat in seeds]), envelope=geom.envelope.buffer(1))
    out = []
    for name, lon, lat in seeds:
        cell = next(c for c in cells.geoms if c.contains(Point(lon, lat)))
        part = geom.intersection(cell)
        g = mapping(part)
        if g['type'] == 'GeometryCollection':
            polys = [x for x in part.geoms if x.geom_type in ('Polygon', 'MultiPolygon')]
            g = mapping(polys[0]) if len(polys) == 1 else {'type': 'MultiPolygon', 'coordinates': [c for x in polys for c in (mapping(x)['coordinates'] if x.geom_type == 'MultiPolygon' else [mapping(x)['coordinates']])]}
        # Koordinatları 6 haneye yuvarla: ortak kenarlar iki parçada aynı noktayı paylaşsın
        def rnd(c):
            return [rnd(x) for x in c] if isinstance(c[0], (list, tuple)) else [round(c[0], 6), round(c[1], 6)]
        g = {'type': g['type'], 'coordinates': rnd(g['coordinates'])}
        out.append({'type': 'Feature', 'properties': dict(f['properties'], name=name, name_tr=name), 'geometry': g})
    return out


ne = [x for f in ne for x in (split_feature(f, SPLIT[f['properties']['name']]) if f['properties'].get('name') in SPLIT else [f])]
ne_items = []  # komşuluk hesabı için: (ad, ülke, polygonlar)
tr_by_fold = {fold(n): n for n in tr_names}
for f in ne:
    p = f['properties']
    a3 = ALIAS_A3.get(p.get('adm0_a3'), p.get('adm0_a3'))
    p = dict(p, adm0_a3=a3)
    if a3 == 'TUR':
        n = TR_FIX.get(p['name']) or tr_by_fold.get(fold(p['name']))
        assert n, p['name']
        ne_items.append((n, 'TUR', multi(f['geometry'])))
    elif a3 in COUNTRIES:
        n = ne_name(p)
        items.append((n, a3, multi(f['geometry'])))
        ne_items.append((n, a3, multi(f['geometry'])))

# Aynı ada düşen parçaları birleştir
merged = {}
for name, a3, polys in items:
    if name in merged:
        assert merged[name][0] == a3, ('ad çakışması', name)
        merged[name][1].extend(polys)
    else:
        merged[name] = [a3, list(polys)]

# --- İzdüşüm
allpts = [pt for a3, polys in merged.values() for poly in polys for pt in poly[0]]
lon_min = min(p[0] for p in allpts); lon_max = max(p[0] for p in allpts)
lat_min = min(p[1] for p in allpts); lat_max = max(p[1] for p in allpts)
COS = math.cos(math.radians((lat_min + lat_max) / 2))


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
for name, (a3, polys) in merged.items():
    parts, biggest = [], None
    for poly in polys:
        outer = poly[0]
        ring = [proj(lon, lat) for lon, lat in outer]
        a = abs(area(ring))
        if biggest is None or a > biggest[0]:
            biggest = (a, outer, ring)
        if a < 3:
            continue
        mid = len(ring) // 2
        s = dp(ring[:mid + 1], 0.7)[:-1] + dp(ring[mid:], 0.7)
        if len(s) < 4:
            continue
        parts.append('M' + 'L'.join(f'{x:.1f},{y:.1f}' for x, y in s[:-1]) + 'Z')
    if not parts:  # çok küçük bölge: en büyük parçayı sadeleştirmeden çiz
        parts.append('M' + 'L'.join(f'{x:.1f},{y:.1f}' for x, y in biggest[2][:-1]) + 'Z')
    cx, cy = centroid(biggest[2])
    regions.append({'name': name, 'a3': a3, 'd': ''.join(parts), 'cx': round(cx, 1), 'cy': round(cy, 1),
                    'lat': round(sum(p[1] for p in biggest[1]) / len(biggest[1]), 4),
                    'lon': round(sum(p[0] for p in biggest[1]) / len(biggest[1]), 4)})

# --- Komşuluklar: Natural Earth sınır noktaları (Türkiye içi komşuluklar zaten regions_tr.sql'de)
grid = defaultdict(set)
for name, a3, polys in ne_items:
    for poly in polys:
        for lon, lat in poly[0]:
            grid[(round(lon, 3), round(lat, 3))].add((name, a3))
pairs = defaultdict(int)
for ns in grid.values():
    ns = sorted(ns)
    for i in range(len(ns)):
        for j in range(i + 1, len(ns)):
            if ns[i][1] == 'TUR' and ns[j][1] == 'TUR':
                continue
            pairs[(ns[i][0], ns[j][0])] += 1
neighbors = set(tuple(sorted(p)) for p, c in pairs.items() if c >= 2 and p[0] != p[1])
names = {r['name'] for r in regions}
for a, b in SEA:
    if a in names and b in names:
        neighbors.add(tuple(sorted((a, b))))
# Kara komşusu olmayan yabancı bölgeleri (adalar) en yakın iki bölgeye bağla
foreign = [r for r in regions if r['a3'] != 'TUR']
for r in foreign:
    if not any(r['name'] in p for p in neighbors):
        near = sorted((x for x in regions if x['name'] != r['name']),
                      key=lambda x: (x['lat'] - r['lat']) ** 2 + ((x['lon'] - r['lon']) * COS) ** 2)[:2]
        for x in near:
            neighbors.add(tuple(sorted((r['name'], x['name']))))
neighbors = sorted(neighbors)

# --- Türkiye kutusu (harita ilk açıldığında buraya yakınlaşır)
tr = [r for r in regions if r['a3'] == 'TUR']
tr_pts = [(float(x), float(y)) for r in tr for seg in r['d'].replace('M', 'L').replace('Z', '').split('L') if seg for x, y in [seg.split(',')]]
box = [min(p[0] for p in tr_pts), min(p[1] for p in tr_pts), max(p[0] for p in tr_pts), max(p[1] for p in tr_pts)]

regions.sort(key=lambda r: (r['a3'] != 'TUR', r['name']))
with open(f'{OUT}/src/game/mapData.ts', 'w', encoding='utf-8') as fh:
    fh.write('// scripts/build_world.py ile üretildi; elle düzenlemeyin.\n')
    fh.write('// Kaynak: © OpenStreetMap katkıcıları (ODbL), github.com/cihadturhan/tr-geojson; Natural Earth (kamu malı)\n')
    fh.write('export type MapRegion = { name: string; country: string; d: string; cx: number; cy: number };\n')
    fh.write(f'export const MAP_WIDTH = {W};\nexport const MAP_HEIGHT = {H};\n')
    fh.write(f'// Türkiye\'nin harita üzerindeki kutusu: [x1, y1, x2, y2]\nexport const HOME_BOX = [{box[0]:.0f}, {box[1]:.0f}, {box[2]:.0f}, {box[3]:.0f}] as const;\n')
    out = [{'name': r['name'], 'country': 'Türkiye' if r['a3'] == 'TUR' else COUNTRIES[r['a3']][0], 'd': r['d'], 'cx': r['cx'], 'cy': r['cy']} for r in regions]
    fh.write('export const MAP_REGIONS: MapRegion[] = ')
    fh.write(json.dumps(out, ensure_ascii=False))
    fh.write(';\n')


def q(s):
    return "'" + s.replace("'", "''") + "'"


import os
ONLY = set(filter(None, os.environ.get('ONLY', '').split(',')))
sql_foreign = [r for r in foreign if not ONLY or r['a3'] in ONLY]
sql_names = {r['name'] for r in sql_foreign}
sql_neighbors = [p for p in neighbors if not ONLY or p[0] in sql_names or p[1] in sql_names]
sql_countries = {k: v for k, v in COUNTRIES.items() if not ONLY or k in ONLY}
states = ',\n'.join(f"  ({q(v[0])}, {q(v[1])})" for v in sql_countries.values())
vals = ',\n'.join(
    f"  ({q(r['name'])}, {q(COUNTRIES[r['a3']][0])}, {r['lat']}, {r['lon']}, {4 if r['name'] == COUNTRIES[r['a3']][2] else COUNTRIES[r['a3']][3]}, {COUNTRIES[r['a3']][4]})"
    for r in sql_foreign)
kom = ',\n'.join(f'  ({q(a)}, {q(b)})' for a, b in sql_neighbors)
caps = ',\n'.join(f"  ({q(v[0])}, {q(v[2])})" for v in sql_countries.values())
with open(os.environ.get('SQL_OUT') or f'{OUT}/supabase/data/regions_world.sql', 'w', encoding='utf-8') as fh:
    fh.write(f"""-- scripts/build_world.py ile üretildi. regions_tr.sql'den sonra çalıştırılır; tekrar çalıştırmak güvenli.
-- Komşu ülkeler: başkanı olmayan devletler, bölgeleri, Türkiye ile sınır komşulukları, kaynaklar ve devlet fabrikaları.

insert into public.states (name, gov_form, color)
select v.name, 'presidential', v.color
from (values
{states}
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
{vals}
) as v(name, country, lat, lon, base, oil)
join public.states s on s.name = v.country
cross join lateral (select case when v.base = 4 then 4 else least(5, v.base + abs(hashtext(v.name || ':t')) % 2) end as tier) t
on conflict (name) do update set lat = excluded.lat, lon = excluded.lon;

update public.states s set capital_region_id = g.id
from (values
{caps}
) as c(state, region)
join public.regions g on g.name = c.region
where s.name = c.state and s.capital_region_id is null;

insert into public.region_neighbors (a, b)
select least(ra.id, rb.id), greatest(ra.id, rb.id)
from (values
{kom}
) as k(a, b)
join public.regions ra on ra.name = k.a
join public.regions rb on rb.name = k.b
on conflict do nothing;

-- Kaynaklar: Türkiye ile aynı kural; petrol eğilimli ülkelerde petrol endeksi en az eğilim + 1
insert into public.region_resources (region_id, resource, idx, reserve, reserve_max)
select g.id, x.resource, x.idx, x.idx * x.base, x.idx * x.base
from public.regions g
join (values
{','.join(chr(10) + f"  ({q(r['name'])}, {COUNTRIES[r['a3']][4]})" for r in sql_foreign)}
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
""")

print('boyut', W, H, 'bölge', len(regions), 'yabancı', len(foreign), 'komşuluk', len(neighbors))
print('ts KB', round(sum(len(r['d']) for r in regions) / 1024))
cross = [p for p in neighbors if (p[0] in tr_names) != (p[1] in tr_names)]
print('Türkiye sınırı', cross)
print('kutu', box)
