# Strateji Oyunu (çalışma adı)

Yatay ekranda oynanan, çok oyunculu siyaset-ekonomi-savaş oyunu. Android → iOS → web.

- Tasarım dokümanı: Claude Docs'taki "Strateji Oyunu – Oyun Tasarım Dokümanı"
- Ekran tasarımları: Claude Design tuvali "Strateji Oyunu – Ana Ekranlar"
- Ekonomi ayarları: `Ekonomi_Ayar_Tablosu.xlsx` (değerler `supabase/seed.sql` ile aynı)

## Yapı

| Klasör | İçerik |
| --- | --- |
| `src/app/` | Ekranlar (Expo Router). Her dosya bir ekran. |
| `src/components/` | Sol menü, üst çubuk, panel, buton, ilerleme çubuğu |
| `src/theme.ts` | Renkler ve bölüm renkleri |
| `src/lib/supabase.ts` | Supabase istemcisi |
| `supabase/migrations/` | Veritabanı şeması ve oyun fonksiyonları |
| `supabase/seed.sql` | Ekonomi ayarları, enerji tablosu, başlangıç bölgeleri |
| `supabase/tests/` | Oyun kurallarının yerel testleri |

## Temel kural

İstemci hiçbir tabloya doğrudan yazamaz. Çalışma, perk, ödül gibi her işlem
`public.do_work()`, `public.start_perk()` gibi veritabanı fonksiyonlarından geçer.
Para ve altının her hareketi `ledger` tablosuna yazılır.

## Kurulum

1. `npm install`
2. `.env.example` dosyasını `.env` olarak kopyala, Supabase proje adresini ve
   herkese açık (anon / publishable) anahtarı yaz. `service_role` anahtarı asla buraya yazılmaz.
3. `npx expo start` ve telefonda Expo Go ile aç.

## Testler

`supabase/tests/game_functions_test.sql` yerel bir PostgreSQL'de, Supabase'in `auth`
şeması taklit edilerek çalıştırılır: karakter oluşturma, doğrudan yazma engeli, enerji,
günlük ödül, perk, yetersiz bakiye, defter tutarlılığı ve başka oyuncunun verisini görememe.
