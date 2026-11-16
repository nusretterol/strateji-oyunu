#!/usr/bin/env bash
# Yük testi: N sanal oyuncu aynı anda savaşta vurur, çalışır, ana sayfayı açar, mesaj yazar.
# Kullanım: DB=t2 CLIENTS=50 SECS=30 bash supabase/tests/load_test.sh  (game_functions_test.sql çalıştırılmış veritabanında)
# Sonunda: işlem/sn, ortalama gecikme, hata sayısı ve defter (ledger) tutarlılığı kontrol edilir.
set -euo pipefail
DB=${DB:-t2}
CLIENTS=${CLIENTS:-50}
SECS=${SECS:-30}
NPLAYERS=${NPLAYERS:-500}
P="psql -h /tmp/pgt -p 54329 -U postgres -d $DB -v ON_ERROR_STOP=1 -qAt"
W=$(mktemp -d)

# Sanal oyuncular: id 00000000-0000-0000-0001-xxxxxxxxxxxx, bol enerjili
$P <<SQL
insert into auth.users (id)
  select ('00000000-0000-0000-0001-' || lpad(g::text, 12, '0'))::uuid from generate_series(1, $NPLAYERS) g
  on conflict do nothing;
insert into public.players (id, nickname, home_region_id, region_id)
  select ('00000000-0000-0000-0001-' || lpad(g::text, 12, '0'))::uuid, 'Yuk' || g, p.home_region_id, p.region_id
  from generate_series(1, $NPLAYERS) g, (select home_region_id, region_id from public.players where nickname = 'Nusret') p
  on conflict do nothing;
update public.players set energy = 1000000, energy_updated_at = now(), muted_until = null where nickname like 'Yuk%';
update public.players set factory_id = (select id from public.factories order by id limit 1) where nickname like 'Yuk%';
update public.game_config set value = 0 where key = 'chat_cooldown_sec';
update public.game_config set value = 100000 where key = 'dm_new_per_day';
-- İş kuralı hataları (yetersiz enerji vb.) sayılır ama istemciyi durdurmaz
create table if not exists public.load_errors (msg text);
create or replace function public.load_try(p_sql text) returns void language plpgsql as \$f\$
begin
  execute p_sql;
exception when sqlstate 'P0001' then
  insert into public.load_errors values (sqlerrm);
end \$f\$;
grant execute on function public.load_try(text) to authenticated;
grant insert on public.load_errors to authenticated;
truncate public.load_errors;
SQL
TRAIN=$($P -c "select id from public.wars where kind = 'training' and finished_at is null limit 1")
BEFORE=$($P -c "select coalesce(sum(money), 0) from public.players where nickname like 'Yuk%'")
GBEFORE=$($P -c "select coalesce(sum(gold), 0) from public.players where nickname like 'Yuk%'")

cat > "$W/hit.sql" <<SQL
\set n random(1, $NPLAYERS)
begin;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0001-' || lpad(:n::text, 12, '0'), true);
set local role authenticated;
select public.load_try('select public.hit_war($TRAIN, ''attacker'', 10)');
commit;
SQL
cat > "$W/work.sql" <<SQL
\set n random(1, $NPLAYERS)
begin;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0001-' || lpad(:n::text, 12, '0'), true);
set local role authenticated;
select public.load_try('select public.work(10)');
commit;
SQL
cat > "$W/home.sql" <<SQL
\set n random(1, $NPLAYERS)
begin;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0001-' || lpad(:n::text, 12, '0'), true);
set local role authenticated;
select public.home_overview();
select public.unread_notifications();
select public.dm_unread();
commit;
SQL
cat > "$W/dm.sql" <<SQL
\set a random(1, $NPLAYERS)
\set b random(1, $NPLAYERS)
begin;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0001-' || lpad(:a::text, 12, '0'), true);
set local role authenticated;
select public.load_try(format('select public.send_dm(%L, %L)', 'Yuk' || :b, 'yük testi')) where :a <> :b;
commit;
SQL

# Beklenen iş kuralı hataları (ör. bugün çok fazla yeni kişi) istemciyi durdurmasın diye --max-tries ve
# hata bayrağı kullanılır; sonuçta hata oranı raporlanır.
pgbench -h /tmp/pgt -p 54329 -U postgres -n -c "$CLIENTS" -j 4 -T "$SECS" -P 10 \
  --failures-detailed --max-tries=1 --verbose-errors \
  -f "$W/hit.sql@4" -f "$W/work.sql@4" -f "$W/home.sql@3" -f "$W/dm.sql@1" "$DB" > "$W/out.txt" 2> "$W/err.txt" || true

grep -E "number of transactions actually processed|number of failed|latency average|tps =|serialization|deadlock" "$W/out.txt" || true
echo "iş kuralı hataları:"
$P -c "select count(*) || ' × ' || msg from public.load_errors group by msg order by count(*) desc limit 8"
echo "veritabanı hataları:"
grep -oE 'ERROR: +[^"]+' "$W/err.txt" | sed 's/CONTEXT.*//' | sort | uniq -c | sort -rn | head -8 || true

# Tutarlılık: sanal oyuncular sıfırdan başlar, bakiyeleri defter toplamına eşit olmalı
AFTER=$($P -c "select coalesce(sum(money), 0) from public.players where nickname like 'Yuk%'")
LEDGER=$($P -c "select coalesce(sum(l.amount), 0) from public.ledger l join public.players p on p.id = l.player_id where p.nickname like 'Yuk%' and l.currency = 'money'")
echo "para: önce $BEFORE, sonra $AFTER, defter toplamı $LEDGER"
$P -c "select $AFTER = $LEDGER" | grep -q t || { echo "HATA: bakiye ile defter uyuşmuyor"; exit 1; }
GAFTER=$($P -c "select coalesce(sum(gold), 0) from public.players where nickname like 'Yuk%'")
GLEDGER=$($P -c "select coalesce(sum(l.amount), 0) from public.ledger l join public.players p on p.id = l.player_id where p.nickname like 'Yuk%' and l.currency = 'gold'")
echo "altın: önce $GBEFORE, sonra $GAFTER, defter toplamı $GLEDGER"
$P -c "select $GAFTER = $GLEDGER" | grep -q t || { echo "HATA: altın bakiyesi ile defter uyuşmuyor"; exit 1; }
# Savaş: oyuncuların kayıtlı hasarlarının toplamı savaşın toplam hasarına eşit (kayıp güncelleme yok)
OK=$($P -c "select (select attacker_damage from public.wars where id = $TRAIN) = (select coalesce(sum(damage), 0) from public.war_damage where war_id = $TRAIN and side = 'attacker')")
[ "$OK" = "t" ] || { echo "HATA: savaş hasarı kayboldu"; exit 1; }
echo "savaş hasarı tutarlı"
NEG=$($P -c "select count(*) from public.players where money < 0 or energy < 0")
[ "$NEG" = "0" ] || { echo "HATA: eksi bakiye/enerji var"; exit 1; }
echo "YÜK TESTİ TAMAM"
$P -c "drop function public.load_try(text); drop table public.load_errors"
rm -rf "$W"
