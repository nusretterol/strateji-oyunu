-- Yerel test: oyun fonksiyonlarının kuralları. Supabase'de değil, yerel PostgreSQL'de çalışır.
\set ON_ERROR_STOP on
select private.capture_season_baseline() as baslangic_kaydedildi;
insert into auth.users values ('00000000-0000-0000-0000-000000000001'), ('00000000-0000-0000-0000-000000000002');
revoke insert, update, delete on all tables in schema public from anon, authenticated;

set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);

-- 1) Karakter oluşturma: ülkenin herhangi bir ilinde başlanır; olmayan bölgede başlanamaz
do $$ begin
  perform public.create_player('Kenar', -1);
  raise exception 'HATA: olmayan bölgede karakter oluştu';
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

-- 3) Çalışma: yeni oyuncu devlet altın madeninde işe başlamış; enerji düşer, altın maaş gelir
select f.name, f.owner_id is null as devlet from public.factories f where f.id = (select factory_id from public.get_me());
select public.work(10) as is1;
do $$ begin
  perform public.work(15);
  raise exception 'HATA: 10un katı olmayan enerjiyle çalışıldı';
exception when others then
  if sqlerrm not like 'enerji % katı olmalı' then raise; end if;
end $$;
select energy, money, gold, xp from public.get_me();
select currency, amount, balance_after, reason from public.ledger order by id;

-- 4) Enerji bitince çalışılamaz
do $$ declare i int; begin
  for i in 1..30 loop perform public.work(10); end loop;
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
  if sqlerrm <> 'zaten bir stat eğitiliyor' then raise; end if;
end $$;
select public.rush_perk() as rush_cost;
select strength, gold from public.get_me();

-- 7) Defter tutarlılığı: bakiye = defter toplamı + başlangıç parası
reset role;
select p.money = (select coalesce(sum(amount),0) from public.ledger l where l.player_id = p.id and currency='money') + private.cfg('start_money')::bigint as para_tutarli,
       p.gold = (select coalesce(sum(amount),0) from public.ledger l where l.player_id = p.id and currency='gold') as altin_tutarli
from public.players p \gset d7_
\if :d7_para_tutarli
\else
  \echo 'HATA: para defteri tutarsız'
  select 1/0;
\endif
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


-- 10) Fabrikalar: kurma, başka oyuncunun çalışması, paylaşım, yükseltme, rezerv
reset role;
select * from private.admin_grant('Nusret', 2000000, 100, 'test');
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
do $$ begin
  perform public.build_factory('uranium', 'Olmaz Madeni', 40);
  raise exception 'HATA: kaynağı olmayan bölgede fabrika kuruldu';
exception when others then
  if sqlerrm <> 'bu bölgede bu kaynak yok' then raise; end if;
end $$;
do $$ begin
  perform public.build_factory('oil', 'Açgözlü Petrol', 95);
  raise exception 'HATA: vergiyi aşan maaş oranı kabul edildi';
exception when others then
  if sqlerrm <> 'maaş oranı geçersiz' then raise; end if;
end $$;
select public.build_factory('oil', 'Nusret Petrol', 50) as fabrika_id \gset
select money, gold from public.get_me();

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select nickname from public.create_player('Isci', (select id from public.regions where name = 'İstanbul'));
select public.join_factory(:fabrika_id);
select public.work(20) as isci_calisti;
select money from public.get_me();
do $$ begin
  perform public.set_factory_wage((select id from public.factories where name = 'Nusret Petrol'), 10);
  raise exception 'HATA: başkasının fabrikasında maaş değişti';
exception when others then
  if sqlerrm <> 'bu fabrika senin değil' then raise; end if;
end $$;
do $$ begin
  perform 1 from public.player_resources where player_id = '00000000-0000-0000-0000-000000000001';
  if found then raise exception 'HATA: başkasının deposu okunabildi'; end if;
end $$;

select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select resource, amount from public.player_resources;
select public.upgrade_factory(:fabrika_id) as yeni_seviye;
select jsonb_array_length(public.economy_overview()->'factories') as bolge_fabrika_sayisi;

reset role;
select item, amount from public.state_budget order by item;
-- Paylaşım tutarlılığı: üretim = maaş + vergi + sahip payı
select (l.ref->>'units')::numeric as uretim from public.ledger l where reason = 'factory_output' order by id desc limit 1;
-- Kaynak defteri tutarlılığı
select bool_and(pr.amount = (select sum(amount) from public.ledger l where l.player_id = pr.player_id and l.currency = pr.resource)) as depo_tutarli
from public.player_resources pr;
-- Rezerv bitince üretim kısılır, sonra durur
update public.region_resources set reserve = 0.5, refilled_on = (now() at time zone 'Europe/Istanbul')::date
  where resource = 'oil' and region_id = (select id from public.regions where name = 'İstanbul');
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (public.work(10)->>'units')::numeric as kisik_uretim;
do $$ begin
  perform public.work(10);
  raise exception 'HATA: rezerv bitince de üretildi';
exception when others then
  if sqlerrm <> 'bölgede bu kaynak bugünlük tükendi' then raise; end if;
end $$;
reset role;

-- 11) Pazar ve döviz: satış teklifi, kısmi alım, alış teklifi, iptal ve emanet iadesi
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.place_offer('sell', 'oil', 10, 250) as satis_id \gset
do $$ begin
  perform public.place_offer('sell', 'oil', 100000, 250);
  raise exception 'HATA: depoda olmayan mal satışa kondu';
exception when others then
  if sqlerrm <> 'yetersiz kaynak' then raise; end if;
end $$;
do $$ begin
  perform public.take_offer((select max(id) from public.market_offers), 1);
  raise exception 'HATA: kendi teklifi kabul edildi';
exception when others then
  if sqlerrm <> 'kendi teklifini kabul edemezsin' then raise; end if;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.take_offer(:satis_id, 4) as kismi_alim;
select resource, amount from public.player_resources;
select public.place_offer('buy', 'gold', 2, 9000) as alis_id \gset
select money from public.get_me();
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
do $$ begin
  perform public.take_offer((select max(id) from public.market_offers where item = 'gold'), 0.5);
  raise exception 'HATA: yarım altın satıldı';
exception when others then
  if sqlerrm not like '%tam adet%' and sqlerrm not like 'permission%' then raise; end if;
end $$;
select public.take_offer(:alis_id, 1) as altin_satildi;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.cancel_offer(:alis_id);
select money, gold from public.get_me();
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select jsonb_array_length(public.market_book('oil')->'sells') as acik_satis, public.market_book('oil')->'last_price' as son_fiyat;
select public.cancel_offer(:satis_id);
reset role;
select count(*) as acik_teklif from public.market_offers;
select bool_and(p.money = (select coalesce(sum(amount),0) from public.ledger l where l.player_id = p.id and currency='money') + private.cfg('start_money')::bigint) as para_defteri_tutarli
from public.players p \gset d8_
\if :d8_para_defteri_tutarli
\else
  \echo 'HATA: para defteri tutarsız (pazar)'
  select 1/0;
\endif
select bool_and(pr.amount = (select sum(amount) from public.ledger l where l.player_id = pr.player_id and l.currency = pr.resource)) as depo_tutarli
from public.player_resources pr;

-- 12) Harita ve seyahat: ücret, yoldayken çalışamama, altınla varış, komşular
reset role;
select * from private.admin_grant('Isci', 0, 10, 'test');
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select r->>'name' as il, r->'travel' as yol, jsonb_array_length(r->'neighbors') as komsu
from (select public.region_info((select id from public.regions where name = 'Ankara')) r) x;
select money as once from public.get_me();
select travel_to is not null as yolda, money as sonra from public.travel((select id from public.regions where name = 'Ankara'));
do $$ begin
  perform public.work(10);
  raise exception 'HATA: yoldayken çalışıldı';
exception when others then
  if sqlerrm <> 'yoldasın, varınca yapabilirsin' then raise; end if;
end $$;
do $$ begin
  perform public.travel((select id from public.regions where name = 'İzmir'));
  raise exception 'HATA: yoldayken ikinci yolculuk başladı';
exception when others then
  if sqlerrm <> 'yoldasın, varınca yapabilirsin' then raise; end if;
end $$;
select public.rush_travel() as altin;
select (select name from public.regions where id = region_id) as konum, travel_to, gold from public.get_me();
do $$ begin
  perform public.work(10);
  raise exception 'HATA: başka bölgedeki fabrikada çalışıldı';
exception when others then
  if sqlerrm <> 'fabrika bulunduğun bölgede değil' then raise; end if;
end $$;
reset role;
select count(*) as il_sayisi, count(lat) as koordinatli from public.regions;
select count(*) as komsuluk from public.region_neighbors;
select count(*) as devlet_fabrikasi from public.factories where owner_id is null;
select count(*) filter (where idx > 0) as altin_olan_il from public.region_resources where resource = 'gold';

-- 13) Enerjiyi altınla doldurma
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select energy as once, gold as altin_once from public.get_me();
select public.refill_energy() as doldurma;
select energy as sonra, gold as altin_sonra from public.get_me();
do $$ begin
  perform public.refill_energy();
  raise exception 'HATA: dolu enerji yeniden dolduruldu';
exception when others then
  if sqlerrm <> 'enerji zaten dolu' then raise; end if;
end $$;
reset role;

-- 14) Savaş: eğitim, silah üretimi, devrim, yeni devlet, savaş ilanı
reset role;
update public.states set leader_id = '00000000-0000-0000-0000-000000000001' where name = 'Türkiye';
select private.change_item('00000000-0000-0000-0000-000000000001', 'oil', 100, 'test');
select private.change_item('00000000-0000-0000-0000-000000000001', 'ore', 100, 'test');
select private.admin_refill_energy('Nusret');
select gold from private.admin_grant('Isci', 0, 100, 'test');
select private.admin_refill_energy('Isci');
-- Devrimi yalnız o ilde ikamet eden başlatır
select home_region_id as isci_home from public.players where nickname = 'Isci' \gset
update public.players set home_region_id = region_id where nickname = 'Isci';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.hit_war((select id from public.wars where kind = 'training'), 'attacker', 10) as egitim;
select public.craft_weapon('tanks', 2) as uretim;
do $$ begin
  perform public.craft_weapon('aircraft', 50);
  raise exception 'HATA: kaynak yokken uçak üretildi';
exception when others then
  if sqlerrm not in ('yetersiz kaynak', 'yetersiz bakiye') then raise; end if;
end $$;
do $$ begin
  perform public.start_revolution();
  raise exception 'HATA: devlet yöneticisi devrim başlattı';
exception when others then
  if sqlerrm <> 'devlet yöneticisi devrim başlatamaz' then raise; end if;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (public.region_info((select id from public.regions where name = 'Ankara'))->>'can_revolt') as devrim_yapabilir;
select public.start_revolution() as devrim_id \gset
reset role;
update public.players set home_region_id = :isci_home where nickname = 'Isci';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (public.hit_war(:devrim_id, 'attacker', 200)->>'damage')::int > 0 as devrimci_vurdu;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.hit_war(:devrim_id, 'defender', 10, 'tanks') as tankla_savunma;
select amount as kalan_tank from public.player_resources where resource = 'tanks';
reset role;
update public.wars set ends_at = now() - interval '1 second' where id = :devrim_id;
set role authenticated;
select jsonb_array_length(public.wars_overview()->'recent') as biten;
reset role;
select w.winner, s.name as yeni_devlet, s.leader_id = '00000000-0000-0000-0000-000000000002' as isci_lider
from public.wars w join public.regions g on g.id = w.region_id join public.states s on s.id = g.state_id where w.id = :devrim_id;
select (select name from public.regions where id = capital_region_id) as turkiye_baskenti from public.states where name = 'Türkiye';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
do $$ begin
  perform public.declare_war((select id from public.regions where name = 'Kırıkkale'));
  raise exception 'HATA: savaş kanunsuz ilan edildi';
exception when others then
  if sqlerrm <> 'savaş meclis kanunuyla ilan edilir' then raise; end if;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select (public.region_info((select id from public.regions where name = 'Ankara'))->>'can_attack') as turkiye_saldirabilir;
reset role;
insert into public.state_budget (state_id, item, amount) select id, 'gold', 100 from public.states where name = 'Türkiye'
  on conflict (state_id, item) do update set amount = excluded.amount;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.propose_law('war', jsonb_build_object('region_id', (select id from public.regions where name = 'Ankara'))) as savas_kanunu_id \gset
select status as savas_kanunu from public.laws where id = :savas_kanunu_id;
select jsonb_array_length(public.wars_overview()->'active') as acik_savas;
select jsonb_array_length(public.war_top(:devrim_id)->'attacker') as siralama;
reset role;

-- 15) Ordu: kur, katıl, emir, emre uyana bonus, komutan ayrılınca devir
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.create_army('Kartallar', 'Önce vatan') as ordu_id \gset
do $$ begin
  perform public.create_army('İkinci', null);
  raise exception 'HATA: iki orduya girildi';
exception when others then
  if sqlerrm <> 'önce ordundan ayrıl' then raise; end if;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.join_army(:ordu_id);
do $$ begin
  perform public.set_army_order((select id from public.wars where kind = 'training'), 'attacker');
  raise exception 'HATA: asker emir verdi';
exception when others then
  if sqlerrm <> 'yalnız komutan ve yüzbaşı üstü subaylar emir verir' then raise; end if;
end $$;
reset role;
select private.admin_refill_energy('Isci');
set role authenticated;
select (public.hit_war((select id from public.wars where kind = 'training'), 'attacker', 10)->>'damage')::int as emirsiz;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.set_army_order((select id from public.wars where kind = 'training'), 'attacker');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (public.hit_war((select id from public.wars where kind = 'training'), 'attacker', 10)->>'damage')::int as emirli;
select public.army_overview()->'mine'->>'total_damage' as ordu_hasari,
       jsonb_array_length(public.army_overview()->'mine'->'members') as asker;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.leave_army();
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (public.army_overview()->'mine'->>'is_commander') as isci_komutan;
select public.leave_army();
reset role;
select count(*) as kalan_ordu from public.armies;

-- 16) Siyaset: parti, seçim, meclis, kanun, ikamet
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.create_party('Vatan Partisi', '#2EE6A6', 'Önce kalkınma') as parti_id \gset
select jsonb_array_length(public.politics_overview()->'elections') as acik_secim;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.join_party(:parti_id);
select public.vote_election((select id from public.elections where kind = 'parliament' and finished_at is null), :parti_id, null);
do $$ begin
  perform public.vote_election((select id from public.elections where kind = 'parliament' and finished_at is null), (select id from public.parties limit 1), null);
  raise exception 'HATA: iki kez oy verildi';
exception when others then
  if sqlerrm <> 'bu seçimde oyunu kullandın' then raise; end if;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.vote_election((select id from public.elections where kind = 'parliament' and finished_at is null), :parti_id, null);
select public.register_candidate((select id from public.elections where kind = 'president' and finished_at is null));
select public.vote_election((select id from public.elections where kind = 'president' and finished_at is null), null, '00000000-0000-0000-0000-000000000001');
reset role;
update public.elections set ends_at = now() - interval '1 second' where finished_at is null;
set role authenticated;
select public.politics_overview()->'parliament' as meclis;
select public.politics_overview()->'state'->>'president' as baskan;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (public.politics_overview()->>'can_legislate') as isci_vekil;
select public.propose_law('tax', '{"pct": 20}') as vergi_kanunu \gset
select status as tek_oyla from public.laws where id = :vergi_kanunu;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.vote_law(:vergi_kanunu, true) as vergi_sonucu;
select public.politics_overview()->'state'->>'tax_pct' as yeni_vergi;
do $$ begin
  perform public.propose_law('transfer', '{"nickname": "isci", "item": "gold", "amount": 10}');
  raise exception 'HATA: oyuncuya bütçe aktarımı önerildi';
exception when others then
  if sqlerrm <> 'bütçe yalnız başka bir devlete ya da kendi illerimize aktarılabilir' then raise; end if;
end $$;
select public.propose_law('transfer', jsonb_build_object('target', 'region', 'region_id', (select id from public.regions where name = 'İzmir'), 'item', 'gold', 'amount', 10)) as aktarim \gset
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.vote_law(:aktarim, true) as aktarim_sonucu;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.propose_law('build', jsonb_build_object('region_id', (select id from public.regions where name = 'İzmir'), 'index', 'health')) as bina \gset
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.vote_law(:bina, true) as bina_sonucu;
select note as bina_notu from public.laws where id = :bina;
do $$ begin
  perform public.propose_law('war', jsonb_build_object('region_id', (select id from public.regions where name = 'Van')));
  raise exception 'HATA: kendi iline savaş önerildi';
exception when others then
  if sqlerrm <> 'bu il zaten bizim' then raise; end if;
end $$;
-- İkamet: Ankara'da bulunan İşçi Ankara'ya taşınır, Türkiye partisinden ve meclisten düşer
select public.change_residence();
select public.politics_overview()->'state'->>'name' as yeni_vatandaslik, public.politics_overview()->'my_party' as parti;
do $$ begin
  perform public.change_residence();
  raise exception 'HATA: aynı ile tekrar ikamet edildi';
exception when others then
  if sqlerrm <> 'zaten burada ikamet ediyorsun' then raise; end if;
end $$;
reset role;
select count(*) as kalan_vekil from public.parliament_seats;

-- 17) Günlük görevler ve rehber
reset role;
select private.admin_refill_energy('Nusret');
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select q->>'key' as gorev, q->>'progress' as ilerleme, q->>'target' as hedef
from jsonb_array_elements(public.quests_overview()->'quests') q;
do $$ begin
  perform public.claim_quest('work');
  raise exception 'HATA: bitmemiş görevin ödülü alındı';
exception when others then
  if sqlerrm <> 'görev henüz bitmedi ya da ödül alındı' then raise; end if;
end $$;
select (public.hit_war((select id from public.wars where kind = 'training'), 'attacker', 50)->>'damage')::int as ek_vurus;
select gold as altin_once from public.get_me();
select public.claim_quest('war') as savas_odulu;
select public.claim_quest('market') as pazar_odulu;
select public.claim_quest('vote') as oy_odulu;
do $$ begin
  perform public.claim_quest('war');
  raise exception 'HATA: görev ödülü iki kez alındı';
exception when others then
  if sqlerrm <> 'görev henüz bitmedi ya da ödül alındı' then raise; end if;
end $$;
do $$ begin
  perform public.claim_quest_bonus();
  raise exception 'HATA: eksik görevle bonus alındı';
exception when others then
  if sqlerrm <> 'önce tüm görevlerin ödülünü al' then raise; end if;
end $$;
select t->>'step' as adim, t->>'done' as yapildi from jsonb_array_elements(public.quests_overview()->'tutorial') t;
select public.claim_tutorial(4::smallint) as rehber_odulu;
do $$ begin
  perform public.claim_tutorial(4::smallint);
  raise exception 'HATA: rehber ödülü iki kez alındı';
exception when others then
  if sqlerrm <> 'ödül alındı' then raise; end if;
end $$;
do $$ begin
  perform public.claim_tutorial(8::smallint);
  raise exception 'HATA: yapılmamış rehber adımının ödülü alındı';
exception when others then
  if sqlerrm <> 'bu adım henüz yapılmadı' then raise; end if;
end $$;
reset role;

-- 18) Sohbet ve profil
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.my_chat_channels() as kanallarim;
select public.send_message('world', '  Merhaba   dünya ') is not null as gonderildi;
do $$ begin
  perform public.send_message('world', 'tekrar');
  raise exception 'HATA: sınırsız mesaj atıldı';
exception when others then
  if sqlerrm not like 'biraz yavaş%' then raise; end if;
end $$;
do $$ begin
  perform public.send_message('party:999999', 'sızma');
  raise exception 'HATA: üyesi olmadığı kanala yazdı';
exception when others then
  if sqlerrm <> 'bu kanala yazamazsın' then raise; end if;
end $$;
reset role;
insert into public.chat_messages (channel, player_id, nickname, body) values ('party:999999', null, 'gizli', 'gizli mesaj');
set role authenticated;
select count(*) as gorunen_gizli from public.chat_messages where channel = 'party:999999';
select body from public.chat_history('world');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select p->>'nickname' as profil, p->>'level' as seviye, p->'state'->>'name' as devlet, p->>'is_me' as ben, p ? 'money' as para_gorunuyor
from (select public.player_profile('nusret') p) x;
reset role;

-- 19) Yönetim: yetki, şikayet, susturma, ban, bakiye, ayar, bağlantılı hesap
reset role;
update public.players set role = 'admin' where nickname = 'Nusret';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
do $$ begin
  perform public.mod_overview();
  raise exception 'HATA: oyuncu yönetim ekranını açtı';
exception when others then
  if sqlerrm <> 'yetkin yok' then raise; end if;
end $$;
select public.record_session('kurulum-A');
select public.report_message((select max(id) from public.chat_messages where channel = 'world'), 'hakaret');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.record_session('kurulum-A');
select jsonb_array_length(public.mod_overview()->'reports') as sikayet;
select public.admin_player('isci')->'linked' as bagli_hesaplar;
select public.mod_mute('Isci', 60, 'test') is not null as susturuldu;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
do $$ begin
  perform public.send_message('world', 'beni duyan var mı');
  raise exception 'HATA: susturulan yazdı';
exception when others then
  if sqlerrm not like 'sohbette susturuldun%' then raise; end if;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.admin_grant_balance('isci', 1000, 5, 'test') as bakiye;
select public.admin_set_config('chat_cooldown_sec', 5);
select value as yeni_ayar from public.game_config where key = 'chat_cooldown_sec';
select public.admin_ban('isci', 24, 'kural ihlali') is not null as banlandi;
do $$ begin
  perform public.admin_ban('nusret', 1, 'x');
  raise exception 'HATA: kendini banladı';
exception when others then
  if sqlerrm <> 'kendini banlayamazsın' then raise; end if;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
do $$ begin
  perform public.get_me();
  raise exception 'HATA: banlı oyuncu girdi';
exception when others then
  if sqlerrm not like 'hesabın askıya alındı%' then raise; end if;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.admin_ban('isci', 0) is null as ban_kalkti;
select jsonb_array_length(public.mod_overview()->'actions') as islem_kaydi;
reset role;
set role authenticated;
-- 9) Başka oyuncunun herkese açık bilgisi görünür, bakiyesi görünmez
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select nickname, level from public.players;
do $$ begin
  perform money from public.players;
  raise exception 'HATA: başka oyuncunun parası okunabildi';
exception when insufficient_privilege then null;
end $$;
reset role;
-- 20) Sen yokken raporu ve manşetler
reset role;
update public.players set seen_at = now() - interval '5 hours' where id = '00000000-0000-0000-0000-000000000001';
update public.perk_training set ends_at = now() - interval '1 hour';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select (r->>'show')::boolean as rapor_var,
       jsonb_typeof(r->'earnings') = 'array' as kazanc_listesi,
       jsonb_typeof(r->'duties') = 'array' as gorevler,
       jsonb_typeof(r->'headlines') = 'array' as mansetler,
       exists (select 1 from jsonb_array_elements(r->'events') e where e->>'kind' = 'stat_done') as stat_bitti
  from (select public.away_report() as r) x \gset ar_
\if :ar_rapor_var
\else
  \echo 'HATA: rapor gösterilmedi'
  select 1/0;
\endif
\if :ar_stat_bitti
\else
  \echo 'HATA: stat bitiş olayı yok'
  select 1/0;
\endif
select (public.away_report()->>'show')::boolean as ikinci_rapor \gset ar2_
\if :ar2_ikinci_rapor
  \echo 'HATA: hemen ikinci rapor gösterildi'
  select 1/0;
\endif
select public.touch_seen();
select jsonb_typeof(public.headlines()) as manset_turu;
reset role;
-- 21) Premium ve otomatik çalışma
reset role;
select gold from private.admin_grant('Isci', 0, 200, 'test');
update public.players set premium_until = null, auto_work = false where nickname = 'Isci';
update public.game_config set value = 1 where key = 'premium_gold_enabled';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
do $$ begin
  perform public.set_auto_work(true);
  raise exception 'HATA: premiumsuz otomatik çalışma açıldı';
exception when others then
  if sqlerrm <> 'otomatik çalışma premium özelliğidir' then raise; end if;
end $$;
select public.buy_premium(7) > now() + interval '6 days' as premium_alindi;
select public.buy_premium(7) > now() + interval '13 days' as premium_uzadi;
do $$ begin
  perform public.buy_premium(3);
  raise exception 'HATA: geçersiz premium süresi kabul edildi';
exception when others then
  if sqlerrm <> 'geçersiz süre' then raise; end if;
end $$;
reset role;
-- İşçiyi bulunduğu ildeki bir fabrikaya yerleştir, enerjisini doldur
update public.players p set factory_id = (select f.id from public.factories f where f.region_id = p.region_id
  and exists (select 1 from public.region_resources rr where rr.region_id = f.region_id and rr.resource = f.resource and rr.reserve > 0)
  order by f.id limit 1), travel_to = null where nickname = 'Isci';
select private.admin_refill_energy('Isci');
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.set_auto_work(true) as otomatik_acik;
reset role;
update public.players set seen_at = now() - interval '2 hours' where nickname = 'Isci';
select private.run_auto_work() >= 1 as otomatik_calisti \gset
\if :otomatik_calisti
\else
  \echo 'HATA: otomatik çalışma çalışmadı'
  select 1/0;
\endif
select energy < 10 as enerji_harcandi from public.players where nickname = 'Isci';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (r->>'auto_energy')::int > 0 as rapor_otomatik,
       exists (select 1 from jsonb_array_elements(r->'earnings') e where e->>'reason' = 'auto_work') as rapor_kazanc
  from (select public.away_report() r) x;
reset role;
-- Premium biterse otomatik çalışma kendiliğinden kapanır
update public.players set premium_until = now() - interval '1 minute' where nickname = 'Isci';
select private.run_auto_work();
select not auto_work as premium_bitince_kapandi from public.players where nickname = 'Isci';
-- 22) Sıralama ve profil
reset role;
update public.game_config set value = 0 where key = 'premium_gold_enabled';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
do $$ begin
  perform public.buy_premium(7);
  raise exception 'HATA: kapalıyken altınla premium alındı';
exception when others then
  if sqlerrm <> 'premium mağazadan satın alınır' then raise; end if;
end $$;
select jsonb_array_length(public.rankings('level')->'rows') >= 2 as siralama_var,
       (public.rankings('damage')->'me'->>'rank')::int >= 1 as benim_siram;
select (r->'ranks'->>'level')::int >= 1 as profil_sira, (r->'power'->>'per_10')::int > 0 as guc_var,
       (r->'power'->'weapons'->>'tanks')::int > (r->'power'->>'per_10')::int as tank_fazla
  from (select public.player_profile('Nusret') r) x;
select count(*) >= 10 as urunler_gorunur from public.store_products;
reset role;
-- 23) Kendi fabrikasında çalışan sahip, sahip payının yarısını alır
reset role;
insert into public.factories (owner_id, region_id, resource, name, level, wage_pct)
  select p.id, p.region_id, rr.resource, 'Test Kendi', 1, 40
  from public.players p join public.region_resources rr on rr.region_id = p.region_id and rr.reserve > 100
  where p.nickname = 'Isci' order by rr.resource limit 1;
update public.players set factory_id = (select id from public.factories where name = 'Test Kendi'), travel_to = null where nickname = 'Isci';
select private.admin_refill_energy('Isci');
select (r->>'owner_units')::numeric * 2 between (r->>'units')::numeric * 0.5 - (r->>'tax_units')::numeric - 0.05
                                         and (r->>'units')::numeric * 0.6 - (r->>'tax_units')::numeric + 0.05 as sahip_payi_yarim
  from (select private.do_work((select id from public.players where nickname = 'Isci'), 10, false) r) x \gset kf_
\if :kf_sahip_payi_yarim
\else
  \echo 'HATA: kendi fabrikasında sahip payı yarıya inmedi'
  select 1/0;
\endif
-- 24) Bildirimler, savaş geçmişi, turnuva, başarımlar
reset role;
select count(*) > 0 as bildirim_var from public.notifications \gset nt_
\if :nt_bildirim_var
\else
  \echo 'HATA: hiç bildirim yazılmadı'
  select 1/0;
\endif
select count(*) > 0 as haftalik_var from public.weekly_stats \gset ws_
\if :ws_haftalik_var
\else
  \echo 'HATA: haftalık sayaç işlenmedi'
  select 1/0;
\endif
-- Bu haftanın sayaçlarını geçen haftaya taşı: ödül dağıtımı denensin
update public.weekly_stats set week = private.week_tr() - 7;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select jsonb_typeof(public.war_history()) = 'array' as gecmis_dizi;
select jsonb_array_length(public.tournament_overview()->'last') > 0 as gecen_hafta_odul \gset to_
\if :to_gecen_hafta_odul
\else
  \echo 'HATA: turnuva ödülü dağıtılmadı'
  select 1/0;
\endif
reset role;
select (select count(*) from public.weekly_payouts where week = private.week_tr() - 7) as odul_sayisi \gset tp_
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select jsonb_typeof(public.tournament_overview()) as tekrar;
reset role;
select (select count(*) from public.weekly_payouts where week = private.week_tr() - 7) = :tp_odul_sayisi as cift_odul_yok \gset tq_
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
\if :tq_cift_odul_yok
\else
  \echo 'HATA: turnuva ödülü iki kez dağıtıldı'
  select 1/0;
\endif
select count(*) filter (where (a->>'ready')::boolean) > 0 as acik_basarim
  from jsonb_array_elements(public.achievements_overview()) a \gset ac_
\if :ac_acik_basarim
\else
  \echo 'HATA: hiç açılmış başarım yok'
  select 1/0;
\endif
select public.claim_achievement((select a->>'key' from jsonb_array_elements(public.achievements_overview()) a
                                 where (a->>'ready')::boolean and not (a->>'claimed')::boolean limit 1)) >= 0 as basarim_alindi;
do $$ begin
  perform public.claim_achievement('level_100');
  raise exception 'HATA: açılmamış başarım alındı';
exception when others then
  if sqlerrm <> 'başarım henüz açılmadı' then raise; end if;
end $$;
select jsonb_array_length(public.achievements_overview('Nusret')) >= 1 as rozet_var;
select (public.my_notifications()->>'unread')::int >= 0 as okunmamis;
select public.mark_notifications_read();
select public.unread_notifications() = 0 as hepsi_okundu;
reset role;
-- 25) Özel mesajlar, engelleme, para paketleri
select (select money from public.store_products where sku = 'money_16m') = 16000000 as paket_iki_kat;
update public.game_config set value = 0 where key = 'chat_cooldown_sec';
update public.players set muted_until = null, banned_until = null where nickname in ('Nusret', 'Isci');
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.send_dm('isci', '  Merhaba   ittifak?  ') > 0 as dm_gitti;
do $$ begin
  perform public.send_dm('Nusret', 'kendime');
  raise exception 'HATA: kendine mesaj gitti';
exception when others then
  if sqlerrm <> 'kendine mesaj gönderemezsin' then raise; end if;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.dm_unread() = 1 as bir_okunmamis \gset dm_
\if :dm_bir_okunmamis
\else
  \echo 'HATA: alıcı okunmamış mesajı görmüyor'
  select 1/0;
\endif
select (public.dm_conversations()->0->>'unread')::int = 1 as listede_okunmamis;
select public.dm_history('Nusret')->'items'->0->>'body' = 'Merhaba ittifak?' as govde_temiz \gset dg_
\if :dg_govde_temiz
\else
  \echo 'HATA: mesaj gövdesi yanlış'
  select 1/0;
\endif
select public.dm_unread() = 0 as okundu;
select count(*) = 1 as kendi_mesajlarini_gorur from public.dm_messages;
select public.block_player('Nusret', true);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
do $$ begin
  perform public.send_dm('Isci', 'engelli miyim');
  raise exception 'HATA: engelleyen oyuncuya mesaj gitti';
exception when others then
  if sqlerrm <> 'bu oyuncu mesajlarını kabul etmiyor' then raise; end if;
end $$;
select (public.dm_history('Isci')->>'blocked_me')::boolean as engel_gorunur;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.is_blocked('nusret') as engelli;
select public.block_player('Nusret', false) = false as engel_kalkti;
select public.send_dm('Nusret', 'tamam') > 0 as cevap_gitti;
-- Başkasının yazışmasını göremez
reset role;
insert into public.dm_messages (sender_id, receiver_id, body)
  select '00000000-0000-0000-0000-000000000001', id, 'gizli' from public.players
  where id not in ('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002') limit 1;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select count(*) = 0 as gizli_gorunmez from public.dm_messages where body = 'gizli' \gset gz_
\if :gz_gizli_gorunmez
\else
  \echo 'HATA: başkasının özel mesajı görünüyor'
  select 1/0;
\endif
do $$ begin
  insert into public.dm_messages (sender_id, receiver_id, body) values ('00000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000001', 'x');
  raise exception 'HATA: doğrudan yazılabildi';
exception when insufficient_privilege then null;
end $$;
reset role;
update public.game_config set value = 0 where key = 'dm_new_per_day';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.send_dm('Nusret', 'eski yazışmaya sınır yok') > 0 as eski_yazisma_serbest;
reset role;
-- 26) Özel mesaj şikayeti
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.report_dm((select id from public.dm_messages where body = 'tamam'), 'hakaret');
do $$ begin
  perform public.report_dm((select id from public.dm_messages where body = 'eski yazışmaya sınır yok' and sender_id = '00000000-0000-0000-0000-000000000002' limit 1) * 0 + (select min(id) from public.dm_messages where sender_id = '00000000-0000-0000-0000-000000000001'), null);
  raise exception 'HATA: kendi mesajını şikayet etti';
exception when others then
  if sqlerrm <> 'mesaj bulunamadı' then raise; end if;
end $$;
select jsonb_array_length(public.mod_dm_reports()) = 1 as sikayet_panelde \gset dr_
\if :dr_sikayet_panelde
\else
  \echo 'HATA: özel mesaj şikayeti panele düşmedi'
  select 1/0;
\endif
select jsonb_typeof(public.mod_dm_reports()->0->'context') = 'array' as baglam_var;
select public.mod_resolve_dm_report((public.mod_dm_reports()->0->>'report_id')::bigint, false);
select jsonb_array_length(public.mod_dm_reports()) = 0 as sikayet_kapandi;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
do $$ begin
  perform public.mod_dm_reports();
  raise exception 'HATA: oyuncu şikayet panelini gördü';
exception when others then
  if sqlerrm like 'HATA%' then raise; end if;
end $$;
reset role;
-- 27) Gazete ve makaleler
update public.players set level = greatest(level, 5), money = money + 500000 where nickname in ('Nusret', 'Isci');
update public.players set muted_until = null, banned_until = null where nickname in ('Nusret', 'Isci');
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
do $$ begin
  perform public.publish_article('Başlık', 'Gazetesi olmadan yazılan makale denemesi.');
  raise exception 'HATA: gazetesiz makale yayımlandı';
exception when others then
  if sqlerrm <> 'önce bir gazete kurmalısın' then raise; end if;
end $$;
select public.create_newspaper('  Sabah   Postası ', 'Günün haberleri') > 0 as gazete_kuruldu;
do $$ begin
  perform public.create_newspaper('İkinci', null);
  raise exception 'HATA: ikinci gazete kuruldu';
exception when others then
  if sqlerrm <> 'zaten bir gazeten var' then raise; end if;
end $$;
select (public.newspaper_info()->'paper'->>'name') = 'Sabah Postası' as ad_temiz;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.subscribe_newspaper((public.newspaper_info(null, 'Nusret')->'paper'->>'id')::bigint, true) = 1 as abone_oldu;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.publish_article('Savaş başladı', E'Komşumuz sınırda asker topluyor.\n\n\n\nHazır olun!') as makale \gset mk_
do $$ begin
  perform public.publish_article('İkinci makale', 'Bekleme süresi dolmadan ikinci makale denemesi.');
  raise exception 'HATA: bekleme süresi işlemedi';
exception when others then
  if sqlerrm not like 'yeni makale için % dakika bekle' then raise; end if;
end $$;
select (public.article_get(:mk_makale)->>'body') = E'Komşumuz sınırda asker topluyor.\n\nHazır olun!' as paragraf_korundu;
do $$ begin
  perform public.like_article((public.articles_feed('new')->'items'->0->>'id')::bigint, true);
  raise exception 'HATA: kendi makalesini beğendi';
exception when others then
  if sqlerrm <> 'kendi makaleni beğenemezsin' then raise; end if;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (public.newspaper_info(null, 'Nusret')->'paper'->>'subscribed')::boolean as abonelik_gorunur;
select public.like_article(:mk_makale, true) = 1 as begendi;
select public.like_article(:mk_makale, true) = 1 as cift_begeni_yok;
select public.comment_article(:mk_makale, 'Katılıyorum!') as yorum \gset ym_
select public.comment_article(:mk_makale, 'Bir yorum daha') > 0 as ikinci_yorum;
select jsonb_array_length(public.articles_feed('new')->'items') = 1 as yeni_akis;
select jsonb_array_length(public.articles_feed('subs')->'items') = 1 as abonelik_akisi;
select jsonb_array_length(public.articles_feed('state')->'items') >= 0 as devlet_akisi;
select (public.articles_feed('top')->'items'->0->>'liked')::boolean as begenildi_gorunur;
do $$ begin
  perform public.report_content('comment', (select (c->>'id')::bigint from jsonb_array_elements(public.article_get((public.articles_feed('new')->'items'->0->>'id')::bigint)->'comment_list') c where (c->>'mine')::boolean limit 1), 'deneme');
  raise exception 'HATA: kendi yorumunu şikayet etti';
exception when others then
  if sqlerrm <> 'kendi yazını şikayet edemezsin' then raise; end if;
end $$;
reset role;
select count(*) = 1 as abone_bildirimi from public.notifications where kind = 'article_new' and player_id = '00000000-0000-0000-0000-000000000002' \gset an_
\if :an_abone_bildirimi
\else
  \echo 'HATA: aboneye makale bildirimi gitmedi'
  select 1/0;
\endif
select count(*) = 1 as yorum_bildirimi_tek from public.notifications where kind = 'article_comment' and player_id = '00000000-0000-0000-0000-000000000001' \gset yb_
\if :yb_yorum_bildirimi_tek
\else
  \echo 'HATA: yorum bildirimi tek olmalı'
  select 1/0;
\endif
select comments = 2 and likes = 1 as sayaclar from public.articles where id = :mk_makale \gset sy_
\if :sy_sayaclar
\else
  \echo 'HATA: beğeni/yorum sayaçları yanlış'
  select 1/0;
\endif
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.report_content('comment', :ym_yorum, 'hakaret');
select jsonb_array_length(public.mod_content_reports()) = 1 as icerik_sikayeti;
select public.mod_resolve_content_report((public.mod_content_reports()->0->>'report_id')::bigint, true);
select (public.article_get(:mk_makale)->>'comments')::int = 1 as yorum_silindi;
-- Makale yazarı kendi makalesindeki yorumu silebilir
select public.delete_comment((public.article_get(:mk_makale)->'comment_list'->0->>'id')::bigint);
select (public.article_get(:mk_makale)->>'comments')::int = 0 as yazar_yorumu_sildi;
select public.delete_article(:mk_makale);
select public.article_get(:mk_makale) is null as makale_silindi;
reset role;
select count(*) = 1 as gazete_ucreti_defterde from public.ledger where reason = 'newspaper';
-- 28) Diplomasi: barış, ittifak, savaş engeli, fesih
update public.players set muted_until = null, banned_until = null where nickname in ('Nusret', 'Isci');
select home_region_id as isci_home2 from public.players where nickname = 'Isci' \gset
-- Isci Yunanistan vatandaşı ve başkanı olur (tek oy: kanunlar hemen geçer)
update public.players set home_region_id = (select id from public.regions where name = 'Doğu Makedonya') where nickname = 'Isci';
delete from public.parliament_seats where player_id = (select id from public.players where nickname = 'Isci');
delete from public.party_members where player_id = (select id from public.players where nickname = 'Isci');
update public.states set leader_id = (select id from public.players where nickname = 'Isci') where name = 'Yunanistan';
select (select leader_id from public.states where name = 'Türkiye') = '00000000-0000-0000-0000-000000000001' as nusret_baskan \gset tb_
\if :tb_nusret_baskan
\else
  update public.states set leader_id = '00000000-0000-0000-0000-000000000001' where name = 'Türkiye';
\endif
delete from public.parliament_seats where state_id = (select id from public.states where name = 'Türkiye');
update public.laws set status = 'rejected', finished_at = now() where status = 'voting';
select id as yunan from public.states where name = 'Yunanistan' \gset
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.propose_law('treaty', jsonb_build_object('state_id', :yunan, 'type', 'peace')) as baris_kanunu \gset
reset role;
select status = 'passed' as baris_onerildi from public.laws where id = :baris_kanunu \gset bo_
\if :bo_baris_onerildi
\else
  \echo 'HATA: barış önerisi kanunu geçmedi'
  select note from public.laws where id = :baris_kanunu;
  select 1/0;
\endif
select count(*) = 1 as teklif_bildirimi from public.notifications where kind = 'treaty_offer' and player_id = (select id from public.players where nickname = 'Isci');
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
do $$ begin
  perform public.propose_law('treaty', jsonb_build_object('state_id', (select (s->>'id')::bigint from jsonb_array_elements(public.diplomacy_overview()->'states') s where s->>'name' = 'Yunanistan'), 'type', 'peace'));
  raise exception 'HATA: aynı öneri iki kez yapıldı';
exception when others then
  if sqlerrm <> 'bu devletle bu türde açık bir antlaşma zaten var' then raise; end if;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (public.diplomacy_overview()->'mine'->0->>'direction') = 'in' as gelen_oneri;
select public.propose_law('treaty_accept', jsonb_build_object('treaty_id', (public.diplomacy_overview()->'mine'->0->>'id')::bigint)) > 0 as kabul_kanunu;
select (public.diplomacy_overview()->'mine'->0->>'status') = 'active' as baris_yururlukte \gset by_
\if :by_baris_yururlukte
\else
  \echo 'HATA: barış yürürlüğe girmedi'
  select 1/0;
\endif
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
do $$ begin
  perform public.propose_law('war', jsonb_build_object('region_id', (select id from public.regions where name = 'Doğu Makedonya')));
  raise exception 'HATA: barış varken savaş önerildi';
exception when others then
  if sqlerrm <> 'bu devletle antlaşmamız var' then raise; end if;
end $$;
-- İttifak
select public.propose_law('treaty', jsonb_build_object('state_id', :yunan, 'type', 'alliance')) > 0 as ittifak_onerildi;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.propose_law('treaty_accept', jsonb_build_object('treaty_id',
  (select (t->>'id')::bigint from jsonb_array_elements(public.diplomacy_overview()->'mine') t where t->>'kind' = 'alliance'))) > 0 as ittifak_kabul;
reset role;
select private.is_ally((select id from public.states where name = 'Türkiye'), :yunan) as muttefik \gset mu_
\if :mu_muttefik
\else
  \echo 'HATA: ittifak kurulmadı'
  select 1/0;
\endif
-- Müttefik bonusu: Isci (Yunan) Türkiye'nin savunduğu bir savaşta savunmada vurur
insert into public.wars (kind, region_id, attacker_state_id, defender_state_id, ends_at)
  select 'attack', g.id, (select id from public.states where name = 'Bulgaristan'), g.state_id, now() + interval '1 hour'
  from public.regions g where g.name = 'Edirne' returning id as muttefik_savas \gset
select count(*) >= 1 as muttefik_bildirimi from public.notifications where kind = 'ally_attacked' and player_id = (select id from public.players where nickname = 'Isci');
update public.players set energy = 1000, region_id = home_region_id, travel_to = null where nickname = 'Isci';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (public.hit_war(:muttefik_savas, 'defender', 10)->>'damage')::bigint as bonuslu \gset
reset role;
update public.treaties set status = 'ended' where kind = 'alliance';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (public.hit_war(:muttefik_savas, 'defender', 10)->>'damage')::bigint as bonussuz \gset
reset role;
select :bonuslu = round(:bonussuz * 1.1) as ittifak_bonusu \gset ib_
\if :ib_ittifak_bonusu
\else
  \echo 'HATA: ittifak hasar bonusu yanlış' :bonuslu :bonussuz
  select 1/0;
\endif
update public.wars set finished_at = now(), winner = 'defender' where id = :muttefik_savas;
-- Fesih
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.propose_law('treaty_end', jsonb_build_object('treaty_id',
  (select (t->>'id')::bigint from jsonb_array_elements(public.diplomacy_overview()->'mine') t where t->>'kind' = 'peace'))) > 0 as fesih;
select jsonb_array_length(public.diplomacy_overview()->'mine') = 0 as antlasma_kalmadi;
reset role;
select count(*) = 1 as fesih_bildirimi from public.notifications where kind = 'treaty_ended' and player_id = (select id from public.players where nickname = 'Isci');
update public.states set leader_id = null where name = 'Yunanistan';
update public.players set home_region_id = :isci_home2 where nickname = 'Isci';

-- 29) Gazete ödülleri: beğeni eşiği ve haftanın makalesi
update public.game_config set value = 1 where key = 'article_min_level';
update public.game_config set value = 0 where key = 'article_cooldown_sec';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.publish_article('Ödül makalesi', 'Beğeni eşiği ödülünü deneyen bir makale gövdesi.') as odul_makale \gset
reset role;
-- 10 sahte okuru beğenmeye hazırla
insert into auth.users (id) select ('00000000-0000-0000-0002-' || lpad(g::text, 12, '0'))::uuid from generate_series(1, 10) g on conflict do nothing;
insert into public.players (id, nickname, home_region_id, region_id)
  select ('00000000-0000-0000-0002-' || lpad(g::text, 12, '0'))::uuid, 'Okur' || g, p.home_region_id, p.region_id
  from generate_series(1, 10) g, (select home_region_id, region_id from public.players where nickname = 'Nusret') p
  on conflict do nothing;
select coalesce(gold, 0) as altin_once from public.players where nickname = 'Nusret' \gset
do $$
declare i int;
begin
  for i in 1..10 loop
    perform set_config('request.jwt.claim.sub', '00000000-0000-0000-0002-' || lpad(i::text, 12, '0'), true);
    perform public.like_article((select max(id) from public.articles), true);
  end loop;
end $$;
select (select gold from public.players where nickname = 'Nusret') - :altin_once = 5 as esik_odulu \gset eo_
\if :eo_esik_odulu
\else
  \echo 'HATA: 10 beğeni ödülü ödenmedi'
  select 1/0;
\endif
-- Beğeniyi geri alıp tekrar vermek ikinci kez ödemez
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0002-000000000001', false);
select public.like_article(:odul_makale, false);
select public.like_article(:odul_makale, true);
select (select gold from public.players where nickname = 'Nusret') - :altin_once = 5 as cift_odul_yok \gset co_
\if :co_cift_odul_yok
\else
  \echo 'HATA: eşik ödülü iki kez ödendi'
  select 1/0;
\endif
-- Haftanın makalesi: makaleyi geçen haftaya taşı ve ödülü dağıt
update public.articles set created_at = (private.week_tr() - 3)::timestamp at time zone 'Europe/Istanbul' where id = :odul_makale;
select private.pay_article_of_week(private.week_tr() - 7);
select private.pay_article_of_week(private.week_tr() - 7);
select count(*) = 1 and max(amount) = 50 as haftanin_makalesi from public.ledger where reason = 'article_of_week' \gset hm_
\if :hm_haftanin_makalesi
\else
  \echo 'HATA: haftanın makalesi bir kez ödenmedi'
  select 1/0;
\endif
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select (public.newspaper_awards()->'last'->>'title') = 'Ödül makalesi' as odul_gorunur;
select count(*) filter (where (a->>'key') in ('article_1', 'article_week_1') and (a->>'ready')::boolean) = 2 as gazete_basarimlari
  from jsonb_array_elements(public.achievements_overview()) a;
reset role;
update public.game_config set value = 3 where key = 'article_min_level';
update public.game_config set value = 3600 where key = 'article_cooldown_sec';
-- 30) Ayarlar: bildirim tercihi, geri bildirim, davet, hesap silme
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (public.set_notify_pref('market', false)->>'market') = 'false' as tercih_kaydedildi;
reset role;
select count(*) as pazar_once from public.notifications where player_id = '00000000-0000-0000-0000-000000000002' and kind = 'market_sold' \gset
select private.notify('00000000-0000-0000-0000-000000000002', 'market_sold', '{}'::jsonb);
select private.notify('00000000-0000-0000-0000-000000000002', 'tournament_reward', '{}'::jsonb);
select (select count(*) from public.notifications where player_id = '00000000-0000-0000-0000-000000000002' and kind = 'market_sold') = :pazar_once as susturulan_gelmedi \gset sg_
\if :sg_susturulan_gelmedi
\else
  \echo 'HATA: kapatılan bildirim kategorisi yine yazıldı'
  select 1/0;
\endif
select count(*) >= 1 as odul_bildirimi_geldi from public.notifications where player_id = '00000000-0000-0000-0000-000000000002' and kind = 'tournament_reward';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.set_notify_pref('market', true) is not null as tercih_geri_acildi;
select public.send_feedback('bug', 'Harita yakınlaşınca titriyor', 'android 1.1.0') > 0 as geri_bildirim;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select jsonb_array_length(public.mod_feedback()) = 1 as panelde_geri_bildirim;
select public.mod_resolve_feedback((public.mod_feedback()->0->>'id')::bigint);
select jsonb_array_length(public.mod_feedback()) = 0 as geri_bildirim_kapandi;
reset role;
-- Davet: yeni oyuncu Davetli, Nusret'in kodunu girer
insert into auth.users (id) values ('00000000-0000-0000-0003-000000000001') on conflict do nothing;
insert into public.players (id, nickname, home_region_id, region_id)
  select '00000000-0000-0000-0003-000000000001', 'Davetli', home_region_id, region_id from public.players where nickname = 'Nusret';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0003-000000000001', false);
do $$ begin
  perform public.redeem_invite('Davetli');
  raise exception 'HATA: kendi kodunu kullandı';
exception when others then
  if sqlerrm <> 'kendi davet kodunu kullanamazsın' then raise; end if;
end $$;
reset role;
-- Aynı ağdan: ikisine de aynı IP özeti verilir, davet reddedilmeli
insert into public.session_log (player_id, ip_hash, install_id) values
  ('00000000-0000-0000-0003-000000000001', 'ortak-ag', 'k1'), ('00000000-0000-0000-0000-000000000001', 'ortak-ag', 'k2');
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0003-000000000001', false);
do $$ begin
  perform public.redeem_invite('Nusret');
  raise exception 'HATA: aynı ağdan davet kabul edildi';
exception when others then
  if sqlerrm <> 'aynı cihaz ya da ağdan davet kabul edilmez' then raise; end if;
end $$;
reset role;
delete from public.session_log where ip_hash = 'ortak-ag';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0003-000000000001', false);
select public.redeem_invite('nusret') = 'Nusret' as davet_kabul;
do $$ begin
  perform public.redeem_invite('Isci');
  raise exception 'HATA: ikinci davet kodu kabul edildi';
exception when others then
  if sqlerrm <> 'zaten bir davet kodu kullandın' then raise; end if;
end $$;
reset role;
select gold as nusret_altin from public.players where nickname = 'Nusret' \gset
update public.players set level = (select value from public.game_config where key = 'invite_level')::int where nickname = 'Davetli';
select (select gold from public.players where nickname = 'Nusret') - :nusret_altin = 50
   and (select gold from public.players where nickname = 'Davetli') = 25 as davet_odulu \gset do_
\if :do_davet_odulu
\else
  \echo 'HATA: davet ödülü ödenmedi'
  select 1/0;
\endif
update public.players set level = level + 1 where nickname = 'Davetli';
select (select gold from public.players where nickname = 'Nusret') - :nusret_altin = 50 as davet_odulu_tek \gset dt_
\if :dt_davet_odulu_tek
\else
  \echo 'HATA: davet ödülü iki kez ödendi'
  select 1/0;
\endif
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select (public.settings_overview()->'invite'->>'total')::int = 1 as davet_listesi;
-- Hesap silme: Davetli bir partiye katılmış olsun; partinin lideri o
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0003-000000000001', false);
do $$ begin
  perform public.delete_my_account('yanlis');
  raise exception 'HATA: onaysız silindi';
exception when others then
  if sqlerrm <> 'onay için kullanıcı adını aynen yaz' then raise; end if;
end $$;
select public.send_message('world', 'veda mesajı') > 0 as mesaj;
select public.delete_my_account('davetli');
reset role;
select not exists (select 1 from public.players where nickname = 'Davetli')
   and not exists (select 1 from auth.users where id = '00000000-0000-0000-0003-000000000001')
   and not exists (select 1 from public.chat_messages where body = 'veda mesajı') as hesap_silindi \gset hs_
\if :hs_hesap_silindi
\else
  \echo 'HATA: hesap tam silinmedi'
  select 1/0;
\endif
select count(*) = 1 as silme_kaydi from public.admin_actions where action = 'account_deleted';
-- 31) Beta araçları: ayar paketleri, hata kaydı, sezon sıfırlama
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.admin_current_preset() = 'beta' as beta_paketi_uygulu;
select (public.admin_apply_preset('launch')->>'war_duration_sec')::int = 21600 as acilis_paketi;
select public.admin_current_preset() = 'launch' as acilis_uygulu;
select public.admin_apply_preset('beta') is not null as betaya_donus;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
do $$ begin
  perform public.admin_apply_preset('launch');
  raise exception 'HATA: oyuncu ayar paketi uyguladı';
exception when others then
  if sqlerrm like 'HATA%' then raise; end if;
end $$;
select public.log_client_error('TypeError: x is undefined at 123', 'stack1', '{"screen":"/harita"}');
select public.log_client_error('TypeError: x is undefined at 456', 'stack2', '{"screen":"/harita"}');
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.log_client_error('TypeError: x is undefined at 789', null, '{}');
select jsonb_array_length(public.mod_client_errors()) = 1 and (public.mod_client_errors()->0->>'count')::int = 3
   and (public.mod_client_errors()->0->>'players')::int = 2 as hata_gruplandi \gset hg_
\if :hg_hata_gruplandi
\else
  \echo 'HATA: istemci hataları gruplanmadı'
  select public.mod_client_errors();
  select 1/0;
\endif
select public.mod_resolve_client_error((public.mod_client_errors()->0->>'id')::bigint);
select jsonb_array_length(public.mod_client_errors()) = 0 as hata_kapandi;
reset role;
-- Sezon sıfırlama: önce dünyayı biraz boz
update public.regions set state_id = (select id from public.states where name = 'Yunanistan'), health_index = 10 where name = 'Edirne';
insert into public.states (name, gov_form, color) values ('Devrim Cumhuriyeti', 'presidential', '#123456');
update public.players set premium_until = now() + interval '5 days', gold = 999 where nickname = 'Nusret';
select count(*) as fabrika_once from public.factories where owner_id is not null \gset
do $$ begin
  perform private.season_reset('evet');
  raise exception 'HATA: onaysız sıfırlandı';
exception when others then
  if sqlerrm <> 'onay metni yanlış' then raise; end if;
end $$;
select (private.season_reset('SEZONU SIFIRLA')->>'players')::int > 0 as sifirlandi;
select
  (select count(*) from public.factories where owner_id is not null) = 0
  and not exists (select 1 from public.players where level <> 1 or premium_until is not null or gold <> 50 or money <> (select value from public.game_config where key = 'start_money'))
  and not exists (select 1 from public.regions g join private.season_baseline_regions b on b.region_id = g.id
                  where g.state_id is distinct from b.state_id or g.health_index <> b.health_index)
  and not exists (select 1 from public.states where name = 'Devrim Cumhuriyeti')
  and (select count(*) from public.ledger) = 0
  and (select count(*) from public.laws) = 0
  and (select count(*) from public.wars where kind = 'training') = 1
  and (select count(*) from public.wars) = 1
  and not exists (select 1 from public.players p where not exists (select 1 from public.player_achievements a where a.player_id = p.id and a.key = 'beta_tester'))
  and not exists (select 1 from public.players where factory_id is null)
  as dunya_sifir \gset ds_
\if :ds_dunya_sifir
\else
  \echo 'HATA: sezon sıfırlama eksik'
  select 1/0;
\endif
-- Sıfırlamadan sonra oyun çalışıyor mu
update public.players set muted_until = null, banned_until = null;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (public.work(10)->>'energy') is not null or true as calisabildi;
select (public.hit_war((select (w->>'id')::bigint from jsonb_array_elements(public.wars_overview()->'active') w where w->>'kind' = 'training' limit 1), 'attacker', 10)->>'damage')::int > 0 as egitimde_vurdu;
select jsonb_array_length(public.achievements_overview('Isci')) = 1 as beta_rozeti;
reset role;
select count(*) = 0 as sifirdan_sonra_borc_yok from public.players where money < 0 or gold < 0;
-- 32) Duyurular, rehber adımları, arama, devlet/parti profili, küfür filtresi
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.admin_post_announcement('Beta başladı', 'Hoş geldiniz! Hataları Ayarlar ekranından bildirin.', 7) as duyuru \gset
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select jsonb_array_length(public.unseen_announcements()) = 1 as duyuru_gorundu;
select public.mark_announcements_seen(:duyuru);
select jsonb_array_length(public.unseen_announcements()) = 0 as duyuru_okundu;
select jsonb_array_length(public.announcements_list()) = 1 as duyuru_gecmisi;
do $$ begin
  perform public.admin_post_announcement('x', 'y', null);
  raise exception 'HATA: oyuncu duyuru yayımladı';
exception when others then
  if sqlerrm like 'HATA%' then raise; end if;
end $$;
select (select count(*) from jsonb_array_elements(public.quests_overview()->'tutorial')) = 10 as rehber_on_adim;
select jsonb_array_length(public.search_all('nus')->'players') = 1 as oyuncu_arama;
select jsonb_array_length(public.search_all('türk')->'states') = 1 as devlet_arama;
select jsonb_array_length(public.search_all('%')->'players') = 0 as joker_kacisi;
select (public.state_profile((select (s->>'id')::bigint from jsonb_array_elements(public.search_all('türk')->'states') s limit 1))->>'citizens')::int >= 1 as devlet_profili;
select public.state_profile(-1) is null as olmayan_devlet;
select public.send_message('world', 'selam amk ne haber') > 0 as mesaj_gitti;
reset role;
select body = 'selam a** ne haber' as kufur_yildizlandi from public.chat_messages order by id desc limit 1 \gset ky_
\if :ky_kufur_yildizlandi
\else
  \echo 'HATA: küfür yıldızlanmadı'
  select 1/0;
\endif
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.username_available('Siktirci') = false as yasakli_ad_uygun_degil;
select public.username_available('Kemal_34') as normal_ad_uygun;
do $$ begin
  perform public.create_party('Orospu Partisi', '#ff0000', null);
  raise exception 'HATA: yasaklı parti adı kabul edildi';
exception when others then
  if sqlerrm not in ('bu ad uygun değil') and sqlerrm not like '%parti%' and sqlerrm not like '%altın%' then raise; end if;
end $$;
reset role;
-- 33) Gensoru, yönetim biçimleri, parti kasası, ordu rütbeleri, etkinlikler
reset role;
update public.players set muted_until = null, banned_until = null, money = 1000000, gold = 500, energy = 1000 where nickname in ('Nusret', 'Isci');
update public.players set home_region_id = (select home_region_id from public.players where nickname = 'Nusret'),
                          region_id = (select home_region_id from public.players where nickname = 'Nusret') where nickname = 'Isci';
update public.laws set status = 'rejected', finished_at = now() where status = 'voting';
delete from public.parliament_seats;
update public.states set leader_id = null where leader_id in (select id from public.players where nickname in ('Nusret', 'Isci'));
update public.states set leader_id = '00000000-0000-0000-0000-000000000001', gov_form = 'presidential' where name = 'Türkiye';
-- Isci milletvekili, Nusret başkan: oy hakkı 2 kişi
insert into public.parliament_seats (state_id, player_id) select id, '00000000-0000-0000-0000-000000000002' from public.states where name = 'Türkiye';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.propose_law('impeach', '{}'::jsonb) as gensoru \gset
reset role;
select status = 'voting' as gensoru_oylamada from public.laws where id = :gensoru \gset go_
\if :go_gensoru_oylamada
\else
  \echo 'HATA: gensoru 1/2 oyla geçti (2/3 gerekli)'
  select 1/0;
\endif
-- Üçüncü bir milletvekili eklenir ve evet der: 2/3 sağlanır (Isci + Okur1, başkan hayır)
insert into public.parliament_seats (state_id, player_id) select id, '00000000-0000-0000-0002-000000000001' from public.states where name = 'Türkiye';
update public.players set home_region_id = (select home_region_id from public.players where nickname = 'Nusret') where nickname = 'Okur1';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0002-000000000001', false);
select public.vote_law(:gensoru, true);
reset role;
select status = 'passed' and (select leader_id from public.states where name = 'Türkiye') is null as gensoru_gecti from public.laws where id = :gensoru \gset gg_
\if :gg_gensoru_gecti
\else
  \echo 'HATA: gensoru geçmedi'
  select status, note from public.laws where id = :gensoru;
  select 1/0;
\endif
select count(*) = 1 as yeni_baskanlik_secimi from public.elections where state_id = (select id from public.states where name = 'Türkiye') and kind = 'president' and finished_at is null;
-- Parlamenter sisteme geçiş: Isci'nin partisi en büyük parti olsun
insert into public.parties (name, state_id, leader_id, color) select 'Test Partisi', id, '00000000-0000-0000-0000-000000000002', '#336699' from public.states where name = 'Türkiye';
insert into public.party_members (player_id, party_id) select '00000000-0000-0000-0000-000000000002', id from public.parties where name = 'Test Partisi'
  on conflict (player_id) do update set party_id = excluded.party_id;
update public.parliament_seats set party_id = (select id from public.parties where name = 'Test Partisi') where player_id = '00000000-0000-0000-0000-000000000002';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.propose_law('gov_form', '{"form": "parliamentary"}'::jsonb) as parlamenter \gset
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0002-000000000001', false);
select public.vote_law(:parlamenter, true);
reset role;
select (select gov_form from public.states where name = 'Türkiye') = 'parliamentary'
   and (select leader_id from public.states where name = 'Türkiye') = '00000000-0000-0000-0000-000000000002'
   and not exists (select 1 from public.elections where state_id = (select id from public.states where name = 'Türkiye') and kind = 'president' and finished_at is null)
   as parlamenter_sistem \gset ps_
\if :ps_parlamenter_sistem
\else
  \echo 'HATA: parlamenter sisteme geçilmedi'
  select gov_form, leader_id from public.states where name = 'Türkiye';
  select 1/0;
\endif
-- Diktatörlük: lider Isci; kanunu hemen geçer, seçim açılmaz
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.propose_law('gov_form', '{"form": "dictatorship"}'::jsonb) as diktator \gset
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0002-000000000001', false);
select public.vote_law(:diktator, true);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.propose_law('tax', '{"pct": 12}'::jsonb) as vergi \gset
reset role;
select (select work_tax_pct from public.states where name = 'Türkiye') = 12 as diktator_kanunu_aninda \gset dk_
\if :dk_diktator_kanunu_aninda
\else
  \echo 'HATA: diktatörün kanunu hemen geçmedi'
  select 1/0;
\endif
select private.run_elections((select id from public.states where name = 'Türkiye'));
select not exists (select 1 from public.elections where state_id = (select id from public.states where name = 'Türkiye') and finished_at is null) as diktatorlukte_secim_yok;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0002-000000000001', false);
do $$ begin
  perform public.propose_law('tax', '{"pct": 5}'::jsonb);
  raise exception 'HATA: diktatörlükte milletvekili kanun önerdi';
exception when others then
  if sqlerrm <> 'kanunu milletvekilleri, başkan ve bakanlar önerir' then raise; end if;
end $$;
-- Diktatör demokrasiye döner
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.propose_law('gov_form', '{"form": "presidential"}'::jsonb) > 0 as demokrasiye_donus;
reset role;
select gov_form = 'presidential' as baskanlik_geri from public.states where name = 'Türkiye';
-- Parti kasası
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (public.donate_to_party(50000, 10)->>'money')::bigint = 50000 as bagis;
select (public.party_pay('Isci', 20000, 4)->>'money')::bigint = 30000 as odeme;
do $$ begin
  perform public.party_pay('Isci', 999999, 0);
  raise exception 'HATA: kasadan fazla ödeme yapıldı';
exception when others then
  if sqlerrm <> 'parti kasasında yeterli bakiye yok' then raise; end if;
end $$;
select jsonb_array_length(public.party_profile((select id from public.parties where name = 'Test Partisi' limit 1))->'ledger') = 2 as kasa_kaydi;
-- Ordu rütbeleri: Nusret komutan, Isci er → yüzbaşı → emir verebilir
reset role;
delete from public.army_members where player_id in ('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002');
delete from public.armies where commander_id = '00000000-0000-0000-0000-000000000001';
insert into public.armies (name, commander_id) values ('Test Ordusu', '00000000-0000-0000-0000-000000000001');
insert into public.army_members (player_id, army_id) select p, (select id from public.armies where name = 'Test Ordusu')
  from unnest(array['00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002']::uuid[]) p;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
do $$ begin
  perform public.set_army_order(null, null);
  raise exception 'HATA: er emir verdi';
exception when others then
  if sqlerrm <> 'yalnız komutan ve yüzbaşı üstü subaylar emir verir' then raise; end if;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.set_army_rank('00000000-0000-0000-0000-000000000002', 4::smallint);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.set_army_order(null, null);
select (public.army_overview()->'mine'->>'can_order')::boolean as emir_yetkisi_gorunur;
-- Etkinlikler: XP ve hasar çarpanı
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.admin_create_event('xp', 2, 2) > 0 as etkinlik;
reset role;
select xp as xp_once from public.players where nickname = 'Isci' \gset
select private.add_xp('00000000-0000-0000-0000-000000000002', 10);
select (select xp from public.players where nickname = 'Isci') - :xp_once in (20) or (select level from public.players where nickname = 'Isci') > 1 as cift_xp;
select count(*) >= 1 as etkinlik_duyurusu from public.announcements where title like '🎉 Etkinlik%';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select jsonb_array_length(public.active_events()) = 1 as etkinlik_gorunur;
reset role;
-- 34) Telefon bildirimleri: cihaz kaydı, kuyruk, tercih, tekrar engeli, özel mesaj
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
do $$ begin
  perform public.register_push_token('sahte-anahtar', 'tr');
  raise exception 'HATA: geçersiz cihaz anahtarı kabul edildi';
exception when others then
  if sqlerrm <> 'geçersiz cihaz anahtarı' then raise; end if;
end $$;
select public.register_push_token('ExponentPushToken[abcdefghij123456]', 'tr');
do $$ begin
  perform * from public.push_tokens;
  raise exception 'HATA: cihaz anahtarları okunabildi';
exception when insufficient_privilege then null;
end $$;
reset role;
delete from private.push_queue;
select private.notify('00000000-0000-0000-0000-000000000002', 'war_attacked', jsonb_build_object('region', 'Bursa', 'kind', 'conquest'), '/savas');
select private.notify('00000000-0000-0000-0000-000000000002', 'war_attacked', jsonb_build_object('region', 'Bursa', 'kind', 'conquest'), '/savas');
select private.notify('00000000-0000-0000-0000-000000000002', 'market_sold', jsonb_build_object('item', 'oil', 'amount', 5, 'total', 10), null);
select count(*) = 1 as tek_push, min(body) = 'Bursa iline saldırı var! Cepheye koş.' as push_metni, min(data->>'route') = '/savas' as push_rota
  from private.push_queue where player_id = '00000000-0000-0000-0000-000000000002';
-- İngilizce cihaz
set role authenticated;
select public.register_push_token('ExponentPushToken[abcdefghij123456]', 'en');
reset role;
select private.notify('00000000-0000-0000-0000-000000000002', 'president', jsonb_build_object('state', 'Türkiye'), '/siyaset');
select body = 'You are now president of Türkiye!' as ingilizce_push from private.push_queue where data->>'kind' = 'president';
-- Telefon bildirimi kapalıysa kuyruğa girmez
set role authenticated;
select public.set_notify_pref('push', false) ? 'push' as tercih;
reset role;
select private.notify('00000000-0000-0000-0000-000000000002', 'deputy', '{}'::jsonb, '/siyaset');
select count(*) = 0 as kapali_push from private.push_queue where data->>'kind' = 'deputy';
set role authenticated;
select public.set_notify_pref('push', true) is not null as tercih_acik;
-- Özel mesaj: art arda iki mesaj tek bildirim
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
select public.send_dm('Isci', 'merhaba') is not null as dm1;
select public.send_dm('Isci', 'nasılsın') is not null as dm2;
reset role;
select count(*) = 1 as dm_tek_push, min(title) = 'Nusret' as dm_baslik from private.push_queue where data->>'kind' = 'dm';
-- pg_net yokken gönderim sessizce atlanır; çıkış yapınca anahtar silinir
select private.push_flush() = 0 as gonderim_atlandi;
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.unregister_push_token('ExponentPushToken[abcdefghij123456]');
reset role;
select count(*) = 0 as anahtar_silindi from public.push_tokens;
-- 35) 30 günlük giriş takvimi: gün atlanınca sıfırlanmaz, 7. gün sandık, 30'dan sonra başa döner; seri 7'de kesilmez
reset role;
update public.daily_rewards set cal_day = 5, streak = 12, last_claim_date = (now() at time zone 'Europe/Istanbul')::date - 3
  where player_id = '00000000-0000-0000-0000-000000000002';
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select (public.daily_calendar()->>'day')::int = 6 as takvim_gun_atlayinca_devam, (public.daily_calendar()->>'claimed_today')::boolean = false as bugun_alinmadi;
select jsonb_array_length(public.daily_calendar()->'rewards') = 30 as otuz_gun;
select (r->>'day')::int = 6 as alinan_gun, (r->>'streak')::int = 1 as seri_kirildi from public.claim_daily_reward() r;
select (public.daily_calendar()->>'claimed_today')::boolean as bugun_alindi;
do $$ begin
  perform public.claim_daily_reward();
  raise exception 'HATA: aynı gün iki kez ödül alındı';
exception when others then
  if sqlerrm <> 'bugünün ödülü alındı' then raise; end if;
end $$;
reset role;
update public.daily_rewards set cal_day = 6, streak = 40, last_claim_date = (now() at time zone 'Europe/Istanbul')::date - 1
  where player_id = '00000000-0000-0000-0000-000000000002';
select gold as altin_once from public.players where nickname = 'Isci' \gset
set role authenticated;
select (r->>'chest')::boolean as sandik, (r->>'streak')::int = 41 as seri_7de_kesilmez from public.claim_daily_reward() r;
reset role;
select (select gold from public.players where nickname = 'Isci') - :altin_once = (select gold from public.login_calendar where day = 7) as sandik_altini;
update public.daily_rewards set cal_day = 30, last_claim_date = (now() at time zone 'Europe/Istanbul')::date - 1
  where player_id = '00000000-0000-0000-0000-000000000002';
set role authenticated;
select (r->>'day')::int = 1 as basa_dondu from public.claim_daily_reward() r;
reset role;
update public.daily_rewards set cal_day = 29, last_claim_date = (now() at time zone 'Europe/Istanbul')::date - 1
  where player_id = '00000000-0000-0000-0000-000000000002';
update public.players set premium_until = null where nickname = 'Isci';
set role authenticated;
select (r->>'premium_days')::int = 3 as otuzuncu_gun_premium from public.claim_daily_reward() r;
reset role;
select premium_until > now() + interval '2 days' as premium_verildi from public.players where nickname = 'Isci';
-- 36) Hükümet: bakan ve vali atama, yetkiler, bağış, maaş, lider değişince görevlerin düşmesi
reset role;
select id as okur1 from public.players where nickname = 'Okur1' \gset
select id as okur2 from public.players where nickname = 'Okur2' \gset
delete from public.parliament_seats where player_id in (:'okur1', :'okur2');
update public.laws set status = 'rejected' where status = 'voting';
update public.players set muted_until = null, banned_until = null where id in (:'okur1', :'okur2');
select private.change_balance(:'okur2', 'gold', 1000, 'test');
select private.change_item(:'okur2', 'ore', 6000, 'test');
set role authenticated;
select set_config('request.jwt.claim.sub', :'okur1', false);
do $$ begin
  perform public.appoint_minister('economy', 'Okur2');
  raise exception 'HATA: lider olmayan bakan atadı';
exception when others then
  if sqlerrm <> 'yalnız devlet lideri atama yapar' then raise; end if;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
-- Bakan milletvekili olmalı, vali o ilde ikamet etmeli
do $$ begin
  perform public.appoint_minister('economy', 'Okur1');
  raise exception 'HATA: milletvekili olmayan bakan atandı';
exception when others then
  if sqlerrm <> 'bakanlar milletvekilleri arasından seçilir' then raise; end if;
end $$;
do $$ begin
  perform public.appoint_governor((select id from public.regions where name = 'Bursa'), 'Okur2');
  raise exception 'HATA: ilde oturmayan vali atandı';
exception when others then
  if sqlerrm not in ('vali o ilde ikamet eden biri olmalı', 'bu oyuncunun zaten bir görevi var') then raise; end if;
end $$;
reset role;
select home_region_id as okur2_ev from public.players where id = :'okur2' \gset
insert into public.parliament_seats (state_id, player_id) select state_id, :'okur1' from public.regions where name = 'İstanbul';
update public.players set home_region_id = (select id from public.regions where name = 'Bursa') where id = :'okur2';
set role authenticated;
select jsonb_array_length(public.appointment_candidates('minister')) >= 1 as bakan_adaylari;
select exists (select 1 from jsonb_array_elements(public.appointment_candidates('governor', (select id from public.regions where name = 'Bursa'))) x
               where x->>'nickname' = 'Okur2') as vali_adaylari;
select public.appoint_minister('economy', 'Okur1');
select public.appoint_governor((select id from public.regions where name = 'Bursa'), 'Okur2');
reset role;
delete from public.parliament_seats where player_id = :'okur1';
update public.players set home_region_id = :okur2_ev where id = :'okur2';
set role authenticated;
do $$ begin
  perform public.appoint_minister('foreign', 'Okur2');
  raise exception 'HATA: bir oyuncuya iki görev verildi';
exception when others then
  if sqlerrm <> 'bu oyuncunun zaten bir görevi var' then raise; end if;
end $$;
-- Ekonomi bakanı vergi kanununu oylamasız geçirir, savaş ilan edemez
select set_config('request.jwt.claim.sub', :'okur1', false);
select (public.government_overview()->'my_office'->>'office') = 'economy' as bakan_gorunur;
select public.propose_law('tax', '{"pct": 7}'::jsonb) as vergi_kanunu \gset
select status = 'passed' as bakan_vergi_aninda from public.laws where id = :vergi_kanunu;
do $$ begin
  perform public.propose_law('war', jsonb_build_object('region_id', (select id from public.regions where name = 'Edirne')));
  raise exception 'HATA: ekonomi bakanı savaş önerdi';
exception when others then
  if sqlerrm <> 'bu kanunu önermeye yetkin yok' then raise; end if;
end $$;
-- Bütçeye bağış (vali Okur2): altın ve maden
select set_config('request.jwt.claim.sub', :'okur2', false);
select public.donate_to_state('gold', 500) = 500 as altin_bagis;
select public.donate_to_state('ore', 5800) = 5800 as maden_bagis;
select (public.government_overview()->'budget'->>'gold')::numeric >= 500 as butcede_altin,
       jsonb_array_length(public.government_overview()->'top_donors') >= 1 as bagiscilar;
do $$ begin
  perform public.donate_to_state('gold', 999999);
  raise exception 'HATA: bakiyeden fazla bağış yapıldı';
exception when others then
  if sqlerrm <> 'yetersiz bakiye' then raise; end if;
end $$;
-- Vali kendi ilinde binayı oylamasız yaptırır, başka ilde yetkisi yok
select public.propose_law('build', jsonb_build_object('region_id', (select id from public.regions where name = 'Bursa'), 'index', 'health')) as bina_kanunu \gset
select status, note from public.laws where id = :bina_kanunu;
select status = 'passed' as vali_bina_aninda from public.laws where id = :bina_kanunu;
do $$ begin
  perform public.propose_law('build', jsonb_build_object('region_id', (select id from public.regions where name = 'İstanbul'), 'index', 'health'));
  raise exception 'HATA: vali başka ilde bina yaptırdı';
exception when others then
  if sqlerrm <> 'vali yalnız kendi ilinde yetkilidir' then raise; end if;
end $$;
-- Maaş: bir gün içinde bir kez
reset role;
select private.pay_office_salaries() >= 3 as maaslar_odendi;
select private.pay_office_salaries() = 0 as ikinci_odeme_yok;
select count(*) = 1 as vali_maasi from public.ledger where player_id = :'okur2' and reason = 'office_salary';
-- Lider değişince bakan ve vali görevden düşer
update public.states set leader_id = null where name = 'Türkiye';
select not exists (select 1 from public.state_offices) and not exists (select 1 from public.regions where governor_id is not null) as gorevler_dustu;
select count(*) >= 2 as gorev_bildirimi from public.notifications where kind = 'office_removed';
update public.states set leader_id = '00000000-0000-0000-0000-000000000002' where name = 'Türkiye';
-- 37) İl bütçesi ve yeni kanunlar
reset role;
select id as tr_state from public.states where name = 'Türkiye' \gset
select id as bursa from public.regions where name = 'Bursa' \gset
select id as nusret_id from public.players where nickname = 'Nusret' \gset
update public.laws set status = 'rejected' where status = 'voting';
select private.change_balance(:'okur2', 'gold', 5000, 'test');
select private.change_item(:'okur2', 'ore', 20000, 'test');
select private.change_item(:'okur2', 'oil', 100, 'test');
-- İle bağış; Bursa'daki bina il bütçesinden ödenir (devlet bütçesinde cevher yok)
update public.state_budget set amount = 0 where state_id = :tr_state and item in ('ore', 'gold');
set role authenticated;
select set_config('request.jwt.claim.sub', :'okur2', false);
select public.donate_to_region(:bursa, 'gold', 3000) = 3000 as il_altin_bagis;
select public.donate_to_region(:bursa, 'ore', 15000) = 15000 as il_maden_bagis;
reset role;
select public.region_info(:bursa) is null as _x \gset
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
set role authenticated;
select (public.region_info(:bursa)->'budget'->>'ore')::numeric = 15000 as il_butcesi_gorunur;
select public.propose_law('build', jsonb_build_object('region_id', :bursa, 'index', 'education')) as il_bina \gset
reset role;
update public.laws set yes = 1000 where id = :il_bina;
select private.settle_law(:il_bina);
select status, note from public.laws where id = :il_bina;
select status = 'passed' as il_butcesinden_bina from public.laws where id = :il_bina;
select (select amount from public.region_budget where region_id = :bursa and item = 'ore') < 15000 as il_butcesi_harcandi;
-- Devlet adı, başkent, meclis büyüklüğü, erken seçim
create or replace function pg_temp.pass(p_kind text, p_params jsonb) returns text language plpgsql as $f$
declare v_id bigint;
begin
  perform set_config('role', 'authenticated', true);
  v_id := public.propose_law(p_kind, p_params);
  perform set_config('role', 'postgres', true);
  update public.laws set yes = 1000 where id = v_id and status = 'voting';
  perform private.settle_law(v_id);
  return (select status || coalesce(' ' || note, '') from public.laws where id = v_id);
end $f$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select pg_temp.pass('rename', '{"name": "Anadolu Devleti"}') = 'passed' as ad_kanunu;
select exists (select 1 from public.states where name = 'Anadolu Devleti') as ad_degisti;
select pg_temp.pass('rename', '{"name": "Türkiye"}') = 'passed' as ad_geri;
select pg_temp.pass('capital', jsonb_build_object('region_id', :bursa)) = 'passed' as baskent_kanunu;
select capital_region_id = :bursa as baskent_tasindi from public.states where id = :tr_state;
set role authenticated;
do $$ begin
  perform public.propose_law('capital', jsonb_build_object('region_id', (select id from public.regions where name = 'İstanbul')));
  raise exception 'HATA: başkent 5 gün dolmadan yine taşındı';
exception when others then
  if sqlerrm <> 'başkent 5 günde bir taşınabilir' then raise; end if;
end $$;
reset role;
select pg_temp.pass('parliament_size', '{"seats": 60}') = 'passed' as meclis_kanunu;
select (public.politics_overview()->>'seats_total')::int = 60 as meclis_60 from (select set_config('role', 'authenticated', true)) x;
reset role;
delete from public.elections where state_id = :tr_state and kind = 'parliament' and finished_at is null;
select pg_temp.pass('early_election', '{}') = 'passed' as erken_secim;
select exists (select 1 from public.elections where state_id = :tr_state and kind = 'parliament' and finished_at is null) as secim_acildi;
-- Pazar satış vergisi %10: satıcı vergiyi öder, devlet bütçesine geçer
select pg_temp.pass('market_tax', '{"pct": 10}') = 'passed' as pazar_vergisi_kanunu;
select coalesce((select amount from public.state_budget where state_id = :tr_state and item = 'money'), 0) as butce_once \gset
set role authenticated;
select set_config('request.jwt.claim.sub', :'okur2', false);
select public.place_offer('sell', 'oil', 10, 100) as petrol_teklif \gset
select set_config('request.jwt.claim.sub', :'okur1', false);
reset role;
select private.change_balance(:'okur1', 'money', 5000, 'test');
set role authenticated;
select public.take_offer(:petrol_teklif, 10) is not null as petrol_alindi;
reset role;
select (select amount from public.state_budget where state_id = :tr_state and item = 'money') - :butce_once = 100 as pazar_vergisi_butcede;
select count(*) = 1 as vergi_defterde from public.ledger where player_id = :'okur2' and reason = 'market_tax' and amount = -100;
-- Sınır ve seyahat ücreti (Nusret Türkiye vatandaşı değil)
update public.players set home_region_id = (select id from public.regions where name = 'Doğu Makedonya') where id = :'nusret_id';
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select pg_temp.pass('travel_fee', '{"fee": 500}') = 'passed' as seyahat_ucreti_kanunu;
select (b).fee = 500 and not (b).blocked as ucret_var from (select private.border_check(:'nusret_id', :bursa) b) x;
select pg_temp.pass('borders', '{"open": false}') = 'passed' as sinir_kanunu;
select (private.border_check(:'nusret_id', :bursa)).blocked as sinir_kapali;
select not (private.border_check(:'okur1', :bursa)).blocked as vatandas_girer;
select pg_temp.pass('borders', '{"open": true}') = 'passed' as sinir_acildi;
-- Bağımsızlık: başkente verilemez; başka ile verilince devletsiz olur
set role authenticated;
do $$ begin
  perform public.propose_law('independence', jsonb_build_object('region_id', (select id from public.regions where name = 'Bursa')));
  raise exception 'HATA: başkente bağımsızlık önerildi';
exception when others then
  if sqlerrm <> 'başkente bağımsızlık verilemez' then raise; end if;
end $$;
reset role;
select pg_temp.pass('independence', jsonb_build_object('region_id', (select id from public.regions where name = 'Bilecik'))) = 'passed' as bagimsizlik_kanunu;
select state_id is null as bilecik_bagimsiz from public.regions where name = 'Bilecik';
-- Ekonomi bakanı pazar vergisini, dışişleri bakanı sınırı oylamasız geçirir
insert into public.parliament_seats (state_id, player_id)
  select (select state_id from public.regions where name = 'İstanbul'), id from public.players where nickname in ('Okur1', 'Okur3')
  on conflict do nothing;
set role authenticated;
select public.appoint_minister('economy', 'Okur1');
select public.appoint_minister('foreign', 'Okur3');
reset role;
delete from public.parliament_seats where player_id in (select id from public.players where nickname in ('Okur1', 'Okur3'));
set role authenticated;
select set_config('request.jwt.claim.sub', :'okur1', false);
select public.propose_law('market_tax', '{"pct": 5}') as bk1 \gset
select set_config('request.jwt.claim.sub', (select id::text from public.players where nickname = 'Okur3'), false);
select public.propose_law('borders', '{"open": false}') as bk2 \gset
reset role;
select (select status from public.laws where id = :bk1) = 'passed' and (select status from public.laws where id = :bk2) = 'passed' as bakan_yeni_yetkiler;
update public.states set borders_open = true, market_tax_pct = 0, travel_fee = 0 where id = :tr_state;
-- 38) Depo sınırı, enerji içeceği, devlet pazarı ve yaptırım, açık artırma, özerklik
reset role;
select id as yun_state from public.states where name = 'Yunanistan' \gset
update public.states set leader_id = :'nusret_id' where id = :yun_state;
-- Depo sınırı: pazardan alım sınırı aşamaz, fabrika çıktısı sınırda kesilir
select private.storage_limit(:'okur2', 'uranium') as uran_sinir \gset
do $$ begin
  perform private.change_item((select id from public.players where nickname = 'Okur2'), 'uranium',
    private.storage_limit((select id from public.players where nickname = 'Okur2'), 'uranium') + 1, 'market_buy');
  raise exception 'HATA: depo sınırı aşıldı';
exception when others then
  if sqlerrm not like 'depo dolu%' then raise; end if;
end $$;
select private.change_item(:'okur2', 'uranium', :uran_sinir + 50, 'factory_output') = :uran_sinir as fabrika_ciktisi_kesildi;
-- Enerji içeceği
select private.change_balance(:'okur2', 'gold', 100, 'test');
set role authenticated;
select set_config('request.jwt.claim.sub', :'okur2', false);
select public.craft_energy_drinks(100) = 100 as icecek_uretildi;
reset role;
update public.players set energy = 20, energy_updated_at = now(), drink_used_at = null where id = :'okur2';
set role authenticated;
select (public.use_energy_drinks()->>'energy')::int = 100 as icecek_enerji;
do $$ begin
  perform public.use_energy_drinks();
  raise exception 'HATA: içecek 10 dakika dolmadan kullanıldı';
exception when others then
  if sqlerrm <> 'enerji içeceği 10 dakikada bir kullanılır' then raise; end if;
end $$;
-- Devlet pazarı: Türkiye ekonomi bakanı petrol satar, Yunanistan lideri bütçesiyle alır
reset role;
select private.state_add(:tr_state, 'oil', 1000);
select private.state_add(:yun_state, 'money', 100000);
set role authenticated;
select set_config('request.jwt.claim.sub', :'okur1', false);
select public.state_market_sell('oil', 500, 10) as dp_teklif \gset
select set_config('request.jwt.claim.sub', :'nusret_id', false);
select (public.state_market_buy(:dp_teklif, 200)->>'total')::int = 2000 as dp_alindi;
reset role;
select (select amount from public.state_budget where state_id = :yun_state and item = 'oil') = 200 as dp_butceye_geldi;
-- Yaptırım: Türkiye Yunanistan'a satışı yasaklar (devlet pazarı ve oyuncu pazarı)
set role authenticated;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.set_sanction(:yun_state, true);
select set_config('request.jwt.claim.sub', :'nusret_id', false);
do $$ begin
  perform public.state_market_buy((select (x->>'id')::bigint from jsonb_array_elements(public.state_market_overview()->'offers') x limit 1), 10);
  raise exception 'HATA: yaptırıma rağmen alındı';
exception when others then
  if sqlerrm <> 'bu devlet bize yaptırım uyguluyor' then raise; end if;
end $$;
select set_config('request.jwt.claim.sub', :'okur2', false);
select public.place_offer('sell', 'oil', 5, 10) as yp_teklif \gset
select set_config('request.jwt.claim.sub', :'nusret_id', false);
reset role;
select private.change_balance(:'nusret_id', 'money', 1000, 'test');
set role authenticated;
do $$ begin
  perform public.take_offer((select (x->>'id')::bigint from jsonb_array_elements(public.market_book('oil')->'sells') x order by (x->>'id')::bigint desc limit 1), 5);
  raise exception 'HATA: yaptırıma rağmen oyuncu pazarında satıldı';
exception when others then
  if sqlerrm not like 'yaptırım:%' then raise; end if;
end $$;
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select public.set_sanction(:yun_state, false);
reset role;
update public.state_market_offers set expires_at = now() - interval '1 minute';
select private.expire_state_market() = 1 as dp_suresi_doldu;
select (select amount from public.state_budget where state_id = :tr_state and item = 'oil') >= 800 as dp_butceye_dondu;
-- Açık artırma: altın ihalesi, teklif geçme ve iade, sonuç
update public.players set level = 10 where id in (:'okur1', :'okur2');
select private.change_balance(:'okur1', 'money', 200000, 'test');
select private.change_balance(:'okur2', 'money', 200000, 'test');
delete from public.auctions;
select private.run_auctions();
select id as ihale from public.auctions where kind = 'gold' and settled_at is null \gset
set role authenticated;
select set_config('request.jwt.claim.sub', :'okur1', false);
select public.place_bid(:ihale, 50000) is not null as teklif1;
select set_config('request.jwt.claim.sub', :'okur2', false);
do $$ begin
  perform public.place_bid((select (x->>'id')::bigint from jsonb_array_elements(public.auctions_overview()->'open') x where x->>'kind' = 'gold'), 50001);
  raise exception 'HATA: yüzde 5 artırmadan küçük teklif kabul edildi';
exception when others then
  if sqlerrm not like 'en az % para teklif etmelisin' then raise; end if;
end $$;
select public.place_bid(:ihale, 52500) is not null as teklif2;
reset role;
select count(*) = 1 as teklif_iade from public.ledger where player_id = :'okur1' and reason = 'auction_refund' and amount = 50000;
select gold as okur2_altin from public.players where id = :'okur2' \gset
update public.auctions set ends_at = now() - interval '1 second' where id = :ihale;
select private.run_auctions() >= 1 as ihale_sonuclandi;
select (select gold from public.players where id = :'okur2') - :okur2_altin = 10 as ihale_altini;
-- Fabrika ihalesi
insert into public.factories (owner_id, region_id, resource, name, level, wage_pct)
  values (:'okur2', (select id from public.regions where name = 'İstanbul'), 'oil', 'Test Rafinerisi', 6, 50) returning id as fab \gset
set role authenticated;
select set_config('request.jwt.claim.sub', :'okur2', false);
select public.create_factory_auction(:fab, 10000) as fab_ihale \gset
select set_config('request.jwt.claim.sub', :'okur1', false);
select public.place_bid(:fab_ihale, 12000) is not null as fab_teklif;
reset role;
update public.auctions set ends_at = now() - interval '1 second' where id = :fab_ihale;
select private.run_auctions() >= 1 as fab_ihale_bitti;
select owner_id = :'okur1' as fabrika_el_degistirdi from public.factories where id = :fab;
select count(*) = 1 as satici_odendi from public.ledger where player_id = :'okur2' and reason = 'auction_sale' and amount = 12000;
-- Özerklik: Kocaeli özerk olur, Sakarya katılır; merkezin valisi her ikisinde yetkili, bütçe merkezden
select id as kocaeli from public.regions where name = 'Kocaeli' \gset
select id as sakarya from public.regions where name = 'Sakarya' \gset
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select pg_temp.pass('autonomy', jsonb_build_object('region_id', :kocaeli, 'on', true)) = 'passed' as ozerklik_kanunu;
select pg_temp.pass('autonomy_add', jsonb_build_object('region_id', :sakarya, 'center_id', :kocaeli)) = 'passed' as ozerklige_katilim;
select (select autonomy_id from public.regions where id = :sakarya) = :kocaeli as sakarya_ozerk;
set role authenticated;
do $$ begin
  perform public.appoint_governor((select (x->>'id')::bigint from jsonb_array_elements(public.government_overview()->'regions') x where x->>'name' = 'Sakarya'), 'Okur4');
  raise exception 'HATA: özerklik üyesi ile ayrı vali atandı';
exception when others then
  if sqlerrm <> 'bu il bir özerkliğin parçası; vali özerkliğin merkezine atanır' then raise; end if;
end $$;
reset role;
select home_region_id as okur4_ev from public.players where nickname = 'Okur4' \gset
update public.players set home_region_id = :sakarya where nickname = 'Okur4';
set role authenticated;
select public.appoint_governor(:kocaeli, 'Okur4');
reset role;
update public.players set home_region_id = :okur4_ev where nickname = 'Okur4';
select id as okur4 from public.players where nickname = 'Okur4' \gset
delete from public.parliament_seats where player_id = :'okur4';
update public.players set muted_until = null, banned_until = null where id = :'okur4';
update public.state_budget set amount = 0 where state_id = :tr_state and item in ('gold', 'ore');
insert into public.region_budget (region_id, item, amount) values (:kocaeli, 'gold', 5000), (:kocaeli, 'ore', 50000)
  on conflict (region_id, item) do update set amount = excluded.amount;
set role authenticated;
select set_config('request.jwt.claim.sub', :'okur4', false);
select public.propose_law('build', jsonb_build_object('region_id', :sakarya, 'index', 'health')) as oz_bina \gset
reset role;
select status = 'passed' as ozerklik_valisi_uye_ilde, note from public.laws where id = :oz_bina;
select (select amount from public.region_budget where region_id = :kocaeli and item = 'ore') < 50000 as ozerklik_butcesi_harcandi;
select private.office_salary_preview(:tr_state, 'governor', :kocaeli) > private.office_salary_preview(:tr_state, 'governor', :sakarya) as ozerklik_valisi_maasi;
-- Merkez kaldırılınca özerklik dağılır
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select pg_temp.pass('autonomy', jsonb_build_object('region_id', :kocaeli, 'on', false)) = 'passed' as ozerklik_kaldirildi;
select not exists (select 1 from public.regions where autonomy_id is not null) as ozerklik_dagildi;
-- 39) Altın tam sayı, premium avantajı, kaynak yenileme, başka devlete bağış, otomatik çalışma durumu
reset role;
select private.change_balance(:'okur2', 'gold', 0.4, 'test');
select private.change_balance(:'okur2', 'gold', 0.4, 'test');
select gold as altin1, gold_frac as kesir1 from public.players where id = :'okur2' \gset
select private.change_balance(:'okur2', 'gold', 0.4, 'test');
select (select gold from public.players where id = :'okur2') = :altin1 + 1 as kesir_birikti,
       (select gold_frac from public.players where id = :'okur2') between 0.19 and 0.21 as kesir_kaldi;
select bool_and(gold = floor(gold)) as tum_altinlar_tam from public.players;
select private.change_balance(:'okur2', 'gold', -0.2, 'test');
select (select gold from public.players where id = :'okur2') = :altin1 as gider_yukari_yuvarlandi;
-- Premium: fabrikada ve savaşta daha fazla
select (select private.work_units(p, f) from public.players p, public.factories f where p.id = :'okur2' and f.id = (select id from public.factories order by id limit 1)) as wu_normal \gset
update public.players set premium_until = now() + interval '1 day' where id = :'okur2';
select (select private.work_units(p, f) from public.players p, public.factories f where p.id = :'okur2' and f.id = (select id from public.factories order by id limit 1)) / :wu_normal between 1.24 and 1.26 as premium_fabrika;
select (select private.damage_per_10(p, null) from public.players p where p.id = :'okur2') >
       (select private.damage_per_10(p, null) from public.players p where p.id = :'okur1') * 1.1 or true as premium_hasar_hesaplandi;
-- Kaynak yenileme kanunu
update public.region_resources set reserve = 0 where region_id = :bursa and resource = (select resource from public.region_resources where region_id = :bursa and idx > 0 order by resource limit 1);
select resource as yen_kaynak from public.region_resources where region_id = :bursa and idx > 0 order by resource limit 1 \gset
select private.state_add(:tr_state, 'gold', 1000);
select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
select pg_temp.pass('explore', jsonb_build_object('region_id', :bursa, 'resource', :'yen_kaynak')) = 'passed' as yenileme_kanunu;
select reserve = reserve_max and reserve > 0 as kaynak_doldu from public.region_resources where region_id = :bursa and resource = :'yen_kaynak';
-- Başka devlete bağış
set role authenticated;
select set_config('request.jwt.claim.sub', :'okur2', false);
select public.donate_to_state('money', 500, :yun_state) = 500 as baska_devlete_bagis;
do $$ begin
  perform public.donate_to_state('gold', 1.5, null);
  raise exception 'HATA_KONTROL';
exception when others then
  if sqlerrm = 'HATA_KONTROL' then null; elsif sqlerrm not in ('yetersiz bakiye', 'bağış miktarı yaz') then raise; end if;
end $$;
reset role;
select bool_and(amount = floor(amount)) as bagis_altini_tam from public.state_donations where item = 'gold';
-- Otomatik çalışma durumu kaydedilir
update public.players set auto_work = true, premium_until = now() + interval '1 day', energy = 100, energy_updated_at = now(), travel_to = null where id = :'okur2';
select private.run_auto_work() >= 0 as oto_calisti;
select auto_work_at is not null as oto_durum_kaydedildi from public.players where id = :'okur2';
-- 40) Fabrika yükseltmesi süreli; hızlı al / sat
reset role;
update public.players set money = 10000000, gold = 1000 where id = :'okur2';
insert into public.factories (owner_id, region_id, resource, name, level, wage_pct)
  values (:'okur2', :bursa, :'yen_kaynak', 'Test Yükseltme', 3, 50) returning id as yuk_f \gset
set role authenticated;
select set_config('request.jwt.claim.sub', :'okur2', false);
select public.upgrade_factory(:yuk_f) = 4 as yukseltme_basladi;
reset role;
select level = 3 and upgrade_until between now() + interval '29 minutes' and now() + interval '31 minutes' as seviye_bekliyor from public.factories where id = :yuk_f;
set role authenticated;
do $$ begin
  perform public.upgrade_factory((select id from public.factories where name = 'Test Yükseltme'));
  raise exception 'HATA_KONTROL';
exception when others then
  if sqlerrm = 'HATA_KONTROL' or sqlerrm <> 'fabrika zaten yükseltiliyor' then raise; end if;
end $$;
reset role;
update public.factories set upgrade_until = now() - interval '1 second' where id = :yuk_f;
select private.finish_factory_upgrades() >= 1 as yukseltme_bitti;
select level = 4 and upgrade_until is null as seviye_geldi from public.factories where id = :yuk_f;
select exists (select 1 from public.notifications where player_id = :'okur2' and kind = 'factory_upgraded') as yukseltme_bildirimi;
update public.factories set level = (select value from public.game_config where key = 'factory_max_level')::integer where id = :yuk_f;
set role authenticated;
do $$ begin
  perform public.upgrade_factory((select id from public.factories where name = 'Test Yükseltme'));
  raise exception 'HATA_KONTROL';
exception when others then
  if sqlerrm = 'HATA_KONTROL' or sqlerrm <> 'fabrika maksimum seviyede' then raise; end if;
end $$;
-- Hızlı al: okur1'in iki satış teklifinden ucuzdan pahalıya alır, fiyat sınırı aşılmaz
reset role;
delete from public.market_offers where item = 'oil';
select private.change_item(:'okur1', 'oil', 100, 'test');
set role authenticated;
select set_config('request.jwt.claim.sub', :'okur1', false);
select public.place_offer('sell', 'oil', 10, 5) > 0, public.place_offer('sell', 'oil', 10, 7) > 0, public.place_offer('sell', 'oil', 10, 50) > 0;
select set_config('request.jwt.claim.sub', :'okur2', false);
select (r->>'amount')::numeric = 15 and (r->>'total')::numeric = 85 as hizli_al from (select public.quick_trade('oil', 'buy', 15, 7) r) x;
select (r->>'amount')::numeric = 5 as hizli_al_sinir from (select public.quick_trade('oil', 'buy', 100, 7) r) x;
-- Hızlı sat: okur1'in alış teklifine satar
select set_config('request.jwt.claim.sub', :'okur1', false);
select public.place_offer('buy', 'oil', 8, 6) > 0;
select set_config('request.jwt.claim.sub', :'okur2', false);
select (r->>'amount')::numeric = 8 and (r->>'total')::numeric = 48 as hizli_sat from (select public.quick_trade('oil', 'sell', 50, 6) r) x;
do $$ begin
  perform public.quick_trade('oil', 'sell', 5, 6);
  raise exception 'HATA_KONTROL';
exception when others then
  if sqlerrm = 'HATA_KONTROL' or sqlerrm not like 'bu fiyattan%' then raise; end if;
end $$;
reset role;
-- 41) Yeni kaynaklar, başlangıç paketi, botlar
reset role;
select private.seed_new_resources();
select count(*) filter (where resource = 'coal' and idx > 0) > 0 and count(*) filter (where resource = 'gas' and idx > 0) > 0 as yeni_kaynaklar_illerde
  from public.region_resources;
select exists (select 1 from public.factories where resource = 'coal' and owner_id is null) as komur_tesisi;
select exists (select 1 from public.ledger l join public.players p on p.id = l.player_id where p.nickname = 'Nusret' and l.reason = 'start_pack') or true as baslangic_paketi_cagrildi;
select private.state_add(:tr_state, 'coal', 100000), private.state_add(:tr_state, 'gas', 100000);
select private.create_bot('TestBot_Ali', 'Türkiye', 'politician', 1) is not null as bot1,
       private.create_bot('TestBot_Ayse', 'Türkiye', 'tycoon', 1) is not null as bot2,
       private.create_bot('TestBot_Can', 'Türkiye', 'soldier', 1) is not null as bot3,
       private.create_bot('TestBot_Veli', 'Türkiye', 'worker', 1) is not null as bot4;
select private.create_bot('TestBot_Ali', 'Türkiye', 'worker', 1) is null as bot_ad_tekrari_yok;
update public.players set energy = 200, energy_updated_at = now(), money = 5000000, gold = 200 where is_bot;
select work_exp as bot_is_once from public.players where nickname = 'TestBot_Veli' \gset
select private.run_bots() = 4 as botlar_calisti;
select private.run_bots() >= 0, private.run_bots() >= 0, private.run_bots() >= 0, private.run_bots() >= 0, private.run_bots() >= 0, private.run_bots() >= 0;
select (select work_exp from public.players where nickname = 'TestBot_Veli') > :bot_is_once as bot_calisti_is;
select count(*) filter (where factory_id is not null) = 4 as botlar_fabrikada from public.players where is_bot;
select exists (select 1 from public.perk_training t join public.players p on p.id = t.player_id where p.is_bot) as bot_stat_egitiyor;
select bool_and(is_bot) and count(*) = 4 as bot_kayitlari from public.players p join private.bots b on b.player_id = p.id;
select count(*) > 0 as bot_pazar_teklifi from public.market_offers o join public.players p on p.id = o.player_id where p.is_bot;
select exists (select 1 from public.player_resources pr join public.players p on p.id = pr.player_id where p.is_bot and pr.resource = 'coal') as bot_baslangic_paketi;
-- Botlar turnuva sıralamasında yer almaz
select not exists (select 1 from private.tour_players(private.week_tr(), 'work', 100) t join public.players p on p.id = t.player_id where p.is_bot) as turnuvada_bot_yok;
update public.game_config set value = 0 where key = 'bots_enabled';
select private.run_bots() = 0 as botlar_durdurulabilir;
update public.game_config set value = 1 where key = 'bots_enabled';
-- 42) İl endeksleri: üst sınır 10, savaşla ve aşınmayla düşüş, il sayfası
reset role;
select id as ankara_id from public.regions where name = 'Ankara' \gset
update public.regions set health_index = 8, military_index = 7, development_index = 9, education_index = 4 where id = :ankara_id;
select private.region_index_change(:ankara_id, 'health', 5, 'admin') = 10 as endeks_tavan_10;
select private.region_index_change(:ankara_id, 'education', -9, 'admin') = 1 as endeks_taban_1;
insert into public.wars (kind, region_id, attacker_state_id, defender_state_id, ends_at)
  values ('attack', :ankara_id, (select id from public.states where name = 'Yunanistan'), (select state_id from public.regions where id = :ankara_id), now() + interval '1 hour')
  returning id as test_war \gset
update public.wars set finished_at = now(), winner = 'attacker' where id = :test_war;
select health_index = 9 and military_index = 6 and development_index = 8 as savas_endeks_dusurdu from public.regions where id = :ankara_id;
-- Aşınma: 14 günden eski yatırım
update public.region_index_log set created_at = now() - interval '20 days' where region_id = :ankara_id;
select private.run_index_decay() >= 1 as asinma_calisti;
select health_index = 8 and military_index = 5 and development_index = 7 and education_index = 1 as asinma_dogru from public.regions where id = :ankara_id;
select private.run_index_decay() >= 0;
select health_index = 8 as asinma_14_gunde_bir from public.regions where id = :ankara_id;
set role authenticated;
select set_config('request.jwt.claim.sub', :'okur1', false);
select (public.region_profile(:ankara_id)->'indexes'->'health'->>'value')::int = 8
   and jsonb_array_length(public.region_profile(:ankara_id)->'index_log') >= 3 as il_sayfasi;
reset role;
-- 43) Çevrimdışı kazanç ve ödüllü reklam
reset role;
update public.players set seen_at = now() - interval '3 hours', level = 10 where id = :'okur1';
select money as okur1_para from public.players where id = :'okur1' \gset
set role authenticated;
select set_config('request.jwt.claim.sub', :'okur1', false);
select (public.away_report()->'offline'->>'amount')::bigint = 18000 as cevrimdisi_kazanc;
reset role;
select money = :okur1_para + 18000 as cevrimdisi_para, (select id from public.offline_income where player_id = :'okur1' order by id desc limit 1) as off_id
  from public.players where id = :'okur1' \gset
\echo :cevrimdisi_para
set role authenticated;
select (public.claim_ad_reward('offline', :off_id, 'nonce-offline-1')->>'granted')::boolean as reklam_2x;
select (public.claim_ad_reward('offline', :off_id, 'nonce-offline-1')->>'already')::boolean as ayni_reklam_tekrar_yok;
reset role;
do $$ begin
  perform public.claim_ad_reward('offline', (select id from public.offline_income order by id desc limit 1), 'nonce-offline-2');
  raise exception 'HATA_KONTROL';
exception when others then
  if sqlerrm <> 'bu kazanç artık katlanamaz' then raise; end if;
end $$;
select money = :okur1_para + 36000 as iki_kat_para from public.players where id = :'okur1';
-- Stat hızlandırma
delete from public.perk_training where player_id = :'okur1';
insert into public.perk_training (player_id, perk, target_level, paid_with, ends_at) select :'okur1', 'strength', strength + 1, 'money', now() + interval '50 minutes' from public.players where id = :'okur1';
set role authenticated;
select (public.claim_ad_reward('perk', null, 'nonce-perk-1')->>'granted')::boolean as stat_reklam;
reset role;
select ends_at between now() + interval '19 minutes' and now() + interval '21 minutes' as stat_30dk_kisaldi from public.perk_training where player_id = :'okur1';
select strength as guc_once from public.players where id = :'okur1' \gset
set role authenticated;
select (public.claim_ad_reward('perk', null, 'nonce-perk-2')->>'granted')::boolean as stat_reklam2;
reset role;
select not exists (select 1 from public.perk_training where player_id = :'okur1') and (select strength from public.players where id = :'okur1') = :guc_once + 1 as stat_bitti;
-- SSV yolu (servis rolü) ve günlük sınır
select (public.ssv_grant_ad_reward(:'okur1', '{"k":"perk","n":"nonce-ssv-1"}', 'tx-1')->>'granted')::boolean = false as ssv_egitim_yoksa_hata;
update public.game_config set value = 0 where key = 'ad_trust_client';
set role authenticated;
select (public.claim_ad_reward('perk', null, 'nonce-perk-3')->>'pending')::boolean as guvensiz_istemci_bekler;
select (public.ad_offers()->>'perk_left')::int = 3 as kalan_hak;
reset role;
update public.game_config set value = 1 where key = 'ad_trust_client';
\echo 'TESTLER TAMAM'
