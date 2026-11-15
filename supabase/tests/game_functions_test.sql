-- Yerel test: oyun fonksiyonlarının kuralları. Supabase'de değil, yerel PostgreSQL'de çalışır.
\set ON_ERROR_STOP on
insert into auth.users values ('00000000-0000-0000-0000-000000000001'), ('00000000-0000-0000-0000-000000000002');
revoke insert, update, delete on all tables in schema public from anon, authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);

-- 1) Karakter oluşturma: başlangıç bölgesi şartı
do $$ begin
  perform public.create_player('Kenar', (select id from public.regions where name = 'Edirne'));
  raise exception 'HATA: başlangıç olmayan bölgede karakter oluştu';
exception when others then
  if sqlerrm like 'HATA:%' then raise; end if;
end $$;
select nickname, energy, money from public.create_player('Nusret', (select id from public.regions where name = 'İstanbul'));

-- 2) Doğrudan yazma engelli
do $$ begin
  update public.players set gold = 999999;
  raise exception 'HATA: istemci bakiyeyi doğrudan değiştirebildi';
exception when insufficient_privilege then null;
end $$;

-- 3) Çalışma: enerji düşer, para ve altın gelir, deftere yazılır
select public.do_work() as is1;
select energy, money, gold, xp from public.get_me();
select currency, amount, balance_after, reason from public.ledger order by id;

-- 4) Enerji bitince çalışılamaz
do $$ declare i int; begin
  for i in 1..30 loop perform public.do_work(); end loop;
  raise exception 'HATA: enerji bitince de çalışılabildi';
exception when others then
  if sqlerrm <> 'yetersiz enerji' then raise; end if;
end $$;
select energy, money, gold, level, xp from public.get_me();

-- 5) Günlük ödül: bir kez alınır
select public.claim_daily_reward();
do $$ begin
  perform public.claim_daily_reward();
  raise exception 'HATA: günlük ödül iki kez alındı';
exception when others then
  if sqlerrm <> 'bugünün ödülü alındı' then raise; end if;
end $$;

-- 6) Perk: altınla başlat, ikinci eğitim engellenir, altınla bitir
select perk, target_level, paid_with, round(extract(epoch from ends_at - started_at)) as seconds from public.start_perk('strength', 'gold');
do $$ begin
  perform public.start_perk('education', 'money');
  raise exception 'HATA: aynı anda iki perk eğitildi';
exception when others then
  if sqlerrm <> 'zaten bir perk eğitiliyor' then raise; end if;
end $$;
select public.rush_perk() as rush_cost;
select strength, gold from public.get_me();

-- 7) Defter tutarlılığı: bakiye = defter toplamı + başlangıç parası
reset role;
select p.money = (select coalesce(sum(amount),0) from public.ledger l where l.player_id = p.id and currency='money') + 50000 as para_tutarli,
       p.gold = (select coalesce(sum(amount),0) from public.ledger l where l.player_id = p.id and currency='gold') as altin_tutarli
from public.players p;
set role authenticated;

-- 8) Yetersiz altınla perk başlatılamaz ve hiçbir şey değişmez
reset role;
update public.players set gold = 0;
set role authenticated;
do $$ begin
  perform public.start_perk('strength', 'gold');
  raise exception 'HATA: altın yokken perk başladı';
exception when others then
  if sqlerrm <> 'yetersiz bakiye' then raise; end if;
end $$;
select count(*) as acik_egitim from public.perk_training;

-- 9) Başka oyuncunun herkese açık bilgisi görünür, bakiyesi görünmez
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select nickname, level from public.players;
do $$ begin
  perform money from public.players;
  raise exception 'HATA: başka oyuncunun parası okunabildi';
exception when insufficient_privilege then null;
end $$;
reset role;
\echo 'TESTLER TAMAM'
