import AsyncStorage from '@react-native-async-storage/async-storage';
import { useSyncExternalStore } from 'react';

import { en } from '@/i18n/en';

// Oyunun dilleri. Türkçe metinler kaynak metindir; İngilizce sözlükten gelir.
export type Lang = 'tr' | 'en';
const STORAGE_KEY = 'sv.lang';

function deviceLang(): Lang {
  try {
    const locale = Intl.DateTimeFormat().resolvedOptions().locale ?? 'tr';
    return locale.toLowerCase().startsWith('tr') ? 'tr' : 'en';
  } catch {
    return 'tr';
  }
}

let current: Lang = deviceLang();
const listeners = new Set<() => void>();

// Kayıtlı tercih varsa açılışta yüklenir.
// (Web sayfaları sunucuda üretilirken tarayıcı deposu yoktur, o zaman atlanır.)
if (typeof window !== 'undefined') {
  AsyncStorage.getItem(STORAGE_KEY)
    .then((v) => {
      if (v === 'tr' || v === 'en') setLang(v, false);
    })
    .catch(() => {});
}

export function getLang() {
  return current;
}

export function setLang(lang: Lang, persist = true) {
  if (lang === current) return;
  current = lang;
  if (persist) AsyncStorage.setItem(STORAGE_KEY, lang).catch(() => {});
  listeners.forEach((l) => l());
}

// Dil değişince bileşeni yeniden çizer.
export function useLang() {
  return useSyncExternalStore(
    (cb) => {
      listeners.add(cb);
      return () => listeners.delete(cb);
    },
    () => current,
    () => current,
  );
}

type Vars = Record<string, string | number | null | undefined>;

// t('Seri {day}. gün', { day: 3 }) → dile göre metin
export function t(tr: string, vars?: Vars): string {
  let s = current === 'en' ? en[tr] ?? tr : tr;
  if (vars) {
    for (const [k, v] of Object.entries(vars)) s = s.split(`{${k}}`).join(String(v ?? ''));
  }
  return s;
}

// Sunucudan gelen Türkçe hata mesajlarını çevirir (sabit metinler ve değişken içerenler).
const patterns: [RegExp, string][] = [
  [/^enerji (\d+) katı olmalı$/, 'Energy must be a multiple of $1'],
  [/^ikamet en erken (.+) değişebilir$/, 'You can change residence after $1'],
  [/^sohbette susturuldun: (.+) tarihine kadar$/, 'You are muted in chat until $1'],
  [/^biraz yavaş, (\d+) saniyede bir mesaj$/, 'Slow down: one message every $1 seconds'],
  [/^davet kodu yalnızca kayıttan sonraki (\d+) gün içinde girilebilir$/, 'Invite codes can only be entered within $1 days of signing up'],
  [/^yeni makale için (\d+) dakika bekle$/, 'Wait $1 minutes for your next article'],
  [/^makale yazmak için en az (\d+) seviye olmalısın$/, 'You need level $1 to write articles'],
  [/^hesabın askıya alındı \((.+) tarihine kadar\)(.*)$/, 'Your account is suspended until $1$2'],
  [/^devlet bütçesinde yeterli altın yok \((.+) altın gerekli\)$/, 'Not enough gold in the state budget ($1 needed)'],
  [/^aynı anda en fazla (\d+) kanun oylanabilir$/, 'At most $1 laws can be voted at once'],
  [/^oyuncu bulunamadı: (.+)$/, 'Player not found: $1'],
  [/^bütçede yeterli altın yok \((.+) gerekli\)$/, 'Not enough gold in the budget ($1 needed)'],
  [/^bütçede yeterli cevher yok \((.+) gerekli\)$/, 'Not enough ore in the budget ($1 needed)'],
  [/^bütçede yeterli kömür yok \((.+) gerekli\)$/, 'Not enough coal in the budget ($1 needed)'],
  [/^bütçede yeterli doğalgaz yok \((.+) gerekli\)$/, 'Not enough natural gas in the budget ($1 needed)'],
  [/^bütçede yeterli (\w+) yok$/, 'Not enough $1 in the budget'],
];

export function translateError(msg: string): string {
  if (current !== 'en') return msg;
  if (en[msg]) return en[msg];
  for (const [re, rep] of patterns) if (re.test(msg)) return msg.replace(re, rep);
  return msg;
}

// Sunucunun ürettiği adlar (devlet fabrikaları, devrimle kurulan devletler) İngilizcede çevrilir.
const nameSuffixes: [string, string][] = [
  [' Altın Madeni', ' Gold Mine'],
  [' Petrol Sahası', ' Oil Field'],
  [' Cevher Madeni', ' Ore Mine'],
  [' Uranyum Madeni', ' Uranium Mine'],
  [' Elmas Madeni', ' Diamond Mine'],
  [' Altın Tesisi', ' Gold Facility'],
  [' Petrol Tesisi', ' Oil Facility'],
  [' Cevher Tesisi', ' Ore Facility'],
  [' Uranyum Tesisi', ' Uranium Facility'],
  [' Elmas Tesisi', ' Diamond Facility'],
  [' Cumhuriyeti', ' Republic'],
];

export function trName(name: string | null | undefined): string {
  if (!name) return '';
  if (current !== 'en') return name;
  for (const [tr, enName] of nameSuffixes) if (name.endsWith(tr)) return name.slice(0, -tr.length) + enName;
  return name;
}

// Sunucunun ürettiği kanun başlıklarını çevirir (Türkçede olduğu gibi kalır).
const indexWords: Record<string, string> = {
  'hastane (sağlık +1)': 'hospital (health +1)',
  'okul (eğitim +1)': 'school (education +1)',
  'askeri üs (askeri +1)': 'military base (military +1)',
  'altyapı (kalkınma +1)': 'infrastructure (development +1)',
};

export function translateTitle(title: string): string {
  if (current !== 'en') return title;
  let m = title.match(/^Çalışma vergisi %(\d+)$/);
  if (m) return `Work tax ${m[1]}%`;
  m = title.match(/^(.+) iline savaş ilanı$/);
  if (m) return `Declaration of war on ${m[1]}`;
  m = title.match(/^(.+) · (.+) araştırması \(\+1\)$/);
  if (m) return `${m[1]} · ${t(m[2])} exploration (+1)`;
  m = title.match(/^(.+) · (.+)$/);
  if (m && indexWords[m[2]]) return `${m[1]} · ${indexWords[m[2]]}`;
  m = title.match(/^(.+) ile (barış antlaşması|askeri ittifak) önerisi$/);
  if (m) return `${m[2] === 'barış antlaşması' ? 'Peace treaty' : 'Military alliance'} proposal to ${trName(m[1])}`;
  m = title.match(/^(.+) ile (barış antlaşmasını|askeri ittifakı) kabul$/);
  if (m) return `Accept ${m[2] === 'barış antlaşmasını' ? 'peace treaty' : 'military alliance'} with ${trName(m[1])}`;
  m = title.match(/^(.+) ile (barış antlaşmasının|askeri ittifakın) feshi$/);
  if (m) return `End ${m[2] === 'barış antlaşmasının' ? 'peace treaty' : 'military alliance'} with ${trName(m[1])}`;
  m = title.match(/^(.+) · (.+) kaynak yenileme$/);
  if (m) return `${m[1]} · ${t(m[2])} resource renewal`;
  m = title.match(/^(.+) il bütçesine ([\d.]+) (.+) aktarımı$/);
  if (m) return `Transfer ${m[2]} ${t(m[3])} to the ${m[1]} region budget`;
  m = title.match(/^(.+) devletine ([\d.]+) (.+) aktarımı$/);
  if (m) return `Transfer ${m[2]} ${t(m[3])} to ${trName(m[1])}`;
  m = title.match(/^(.+) iline özerklik$/);
  if (m) return `Autonomy for ${m[1]}`;
  m = title.match(/^(.+) özerkliği kaldırılsın$/);
  if (m) return `Abolish the ${m[1]} autonomy`;
  m = title.match(/^(.+) özerklikten çıkarılsın$/);
  if (m) return `Remove ${m[1]} from its autonomy`;
  m = title.match(/^(.+) (.+) özerkliğine katılsın$/);
  if (m) return `${m[1]} joins the ${m[2]} autonomy`;
  m = title.match(/^Devletin yeni adı: (.+)$/);
  if (m) return `New state name: ${m[1]}`;
  m = title.match(/^Başkent (.+) iline taşınsın$/);
  if (m) return `Move the capital to ${m[1]}`;
  m = title.match(/^(.+) iline bağımsızlık$/);
  if (m) return `Independence for ${m[1]}`;
  if (title === 'Erken meclis seçimi') return 'Early parliament election';
  m = title.match(/^Meclis büyüklüğü (\d+) sandalye$/);
  if (m) return `Parliament size: ${m[1]} seats`;
  m = title.match(/^Pazar satış vergisi %(\d+)$/);
  if (m) return `Market sales tax ${m[1]}%`;
  if (title === 'Sınırlar açılsın') return 'Open the borders';
  if (title === 'Sınırlar kapatılsın') return 'Close the borders';
  m = title.match(/^Seyahat ücreti (\d+) para$/);
  if (m) return `Travel fee: ${m[1]} money`;
  m = title.match(/^Başkan (.+) için gensoru$/);
  if (m) return `Impeachment of president ${m[1]}`;
  m = title.match(/^Yönetim biçimi: (.+)$/);
  if (m) return `Form of government: ${t(m[1])}`;
  m = title.match(/^(.+) oyuncusuna ([\d.]+) (.+) aktarımı$/);
  if (m) return `Transfer of ${m[2]} ${t(m[3] === 'para' ? 'Para' : m[3])} to ${m[1]}`;
  return title;
}
