#!/usr/bin/env bash
# Eşzamanlılık testleri: iki oturum aynı anda aynı işi yapmaya çalışır.
# Kullanım: DB=t2 bash supabase/tests/concurrency_test.sh  (game_functions_test.sql çalıştırılmış veritabanında)
set -euo pipefail
DB=${DB:-t2}
P="psql -h /tmp/pgt -p 54329 -U postgres -d $DB -v ON_ERROR_STOP=1 -qAt"
U1=00000000-0000-0000-0000-000000000001
U2=00000000-0000-0000-0000-000000000002
fail() { echo "HATA: $*"; exit 1; }

# 1) Süresi dolmuş aktarım kanunu iki oturumda aynı anda sonuçlanırsa yalnız bir kez ödenmeli
STATE=$($P -c "select g.state_id from public.players p join public.regions g on g.id = p.home_region_id where p.id = '$U1'")
$P -c "insert into public.state_budget (state_id, item, amount) values ($STATE, 'gold', 1000) on conflict (state_id, item) do update set amount = public.state_budget.amount + 1000"
HOME_R=$($P -c "select home_region_id from public.players where id = '$U1'")
RB0=$($P -c "select coalesce((select amount from public.region_budget where region_id = $HOME_R and item = 'gold'), 0)")
LAW=$($P -c "insert into public.laws (state_id, kind, params, title, proposed_by, ends_at, yes) values ($STATE, 'transfer', jsonb_build_object('target', 'region', 'region_id', $HOME_R, 'item', 'gold', 'amount', 7), 'test aktarım', '$U1', now() - interval '1 minute', 1) returning id" | head -1)
($P -c "begin; select private.settle_law($LAW); select pg_sleep(1.5); commit;" >/dev/null) &
sleep 0.4
$P -c "select private.settle_law($LAW)" >/dev/null
wait
N=$($P -c "select (coalesce((select amount from public.region_budget where region_id = $HOME_R and item = 'gold'), 0) - $RB0)::int")
[ "$N" = "7" ] || fail "kanun yanlış uygulandı (il bütçesine $N altın)"
echo "ok: kanun bir kez uygulandı"

# 2) Aynı satış teklifini iki oyuncu aynı anda tamamen almaya çalışırsa mal bir kez satılmalı
$P -c "select private.change_item('$U1', 'oil', 50, 'test')" >/dev/null
$P -c "update public.players set money = money + 100000 where id = '$U2'"
U3=00000000-0000-0000-0000-000000000003
$P -c "insert into auth.users (id) values ('$U3') on conflict do nothing"
$P -c "insert into public.players (id, nickname, home_region_id, region_id) select '$U3', 'Ucuncu', home_region_id, region_id from public.players where id = '$U2' on conflict do nothing"
$P -c "update public.players set money = money + 100000 where id = '$U3'"
OFFER=$($P -c "set role authenticated; select set_config('request.jwt.claim.sub', '$U1', false); select public.place_offer('sell', 'oil', 10, 5)" | tail -1)
($P -c "set role authenticated; select set_config('request.jwt.claim.sub', '$U2', false); begin; select public.take_offer($OFFER, 10); select pg_sleep(1.5); commit;" >/dev/null 2>&1 || true) &
sleep 0.4
$P -c "set role authenticated; select set_config('request.jwt.claim.sub', '$U3', false); select public.take_offer($OFFER, 10);" >/dev/null 2>&1 && fail "teklif iki kez satıldı" || true
wait
N=$($P -c "select count(*) from public.market_trades where seller_id = '$U1' and buyer_id in ('$U2', '$U3') and item = 'oil' and amount = 10 and created_at > now() - interval '1 minute'")
[ "$N" = "1" ] || fail "teklif $N kez satıldı"
echo "ok: teklif bir kez satıldı"

# 3) Alım teklifinde parça parça satışta emanetin tamamı ödenir, kimse 0 almaz
$P -c "select private.change_item('$U2', 'oil', 20, 'test')" >/dev/null
BUY=$($P -c "set role authenticated; select set_config('request.jwt.claim.sub', '$U1', false); select public.place_offer('buy', 'oil', 10, 0.33)" | tail -1)
ESC=$($P -c "select escrow_money from public.market_offers where id = $BUY")
GOT=0
for q in 4 4 2; do
  T=$($P -c "set role authenticated; select set_config('request.jwt.claim.sub', '$U2', false); select (public.take_offer($BUY, $q))->>'total'" | tail -1)
  [ "$T" -ge 1 ] || fail "satıcı $T para aldı"
  GOT=$((GOT + T))
done
[ "$GOT" = "$ESC" ] || fail "emanet $ESC, ödenen $GOT"
echo "ok: emanetin tamamı ödendi ($GOT)"
if $P -c "set role authenticated; select set_config('request.jwt.claim.sub', '$U1', false); select public.place_offer('sell', 'tanks', 0.5, 100)" >/dev/null 2>&1; then fail "yarım tank satışa çıktı"; fi
echo "ok: silahlar tam adet"

# 4) Eşzamanlı günlük ödül: yalnız bir kez
$P -c "insert into public.daily_rewards (player_id) values ('$U3') on conflict (player_id) do update set last_claim_date = null"
($P -c "set role authenticated; select set_config('request.jwt.claim.sub', '$U3', false); begin; select public.claim_daily_reward(); select pg_sleep(1.5); commit;" >/dev/null 2>&1 || true) &
sleep 0.4
$P -c "set role authenticated; select set_config('request.jwt.claim.sub', '$U3', false); select public.claim_daily_reward();" >/dev/null 2>&1 && fail "günlük ödül iki kez alındı" || true
wait
N=$($P -c "select count(*) from public.ledger where player_id = '$U3' and reason = 'daily_reward' and currency = 'gold'")
[ "$N" = "1" ] || fail "günlük ödül $N kez"
echo "ok: günlük ödül bir kez"

echo 'EŞZAMANLILIK TESTLERİ TAMAM'
