// Büyük sayıları kısaltır: 1.250 · 12,5 B (bin) · 3,4 M (milyon) · 7,1 Mr (milyar) · 2,3 T (trilyon).
// 10.000'in altı tam yazılır; üstü bir ondalıkla kısaltılır. Türkçe ondalık virgülü kullanılır.
const units: [number, string][] = [
  [1e12, 'T'],
  [1e9, 'Mr'],
  [1e6, 'M'],
  [1e3, 'B'],
];

export function formatAmount(value: number | string, opts: { decimals?: number } = {}): string {
  const n = Number(value);
  if (!Number.isFinite(n)) return '0';
  const abs = Math.abs(n);
  if (abs < 10_000) {
    return n.toLocaleString('tr-TR', { maximumFractionDigits: opts.decimals ?? 2 });
  }
  // Küçükten büyüğe dene; yuvarlanınca 1000'e ulaşan değer bir üst birime geçer (999.999 -> 1 M).
  for (const [size, suffix] of [...units].reverse()) {
    const short = n / size;
    const digits = Math.abs(short) >= 100 ? 0 : 1;
    const rounded = Number(short.toFixed(digits));
    if (Math.abs(rounded) < 1000 || suffix === 'T') {
      return `${rounded.toLocaleString('tr-TR', { maximumFractionDigits: digits })} ${suffix}`;
    }
  }
  return n.toLocaleString('tr-TR');
}

// Altın oyunun değerli para birimi: kısaltılmaz, tam yazılır (95.957 ya da 12,5).
export function formatGold(value: number | string): string {
  const n = Number(value);
  if (!Number.isFinite(n)) return '0';
  return n.toLocaleString('tr-TR', { maximumFractionDigits: 2 });
}

// Altın her zaman tam sayıdır (sunucu küsuratı ayrı biriktirir); altın miktarları tam gösterilir.
export function formatGoldInt(value: number | string): string {
  const n = Number(value);
  if (!Number.isFinite(n)) return '0';
  return Math.floor(n + 1e-9).toLocaleString('tr-TR', { maximumFractionDigits: 0 });
}

// Para işareti: metinde bu karakter, ekranda para simgesine (banknot) çevrilir (bkz. components/Money.tsx).
// Çevrilmeyen yerde genel para işareti "¤" olarak görünür.
export const MONEY = '¤';

// Para tutarı: simge + kısaltılmış sayı (ör. "¤ 12,5 B")
export function formatMoney(value: number | string): string {
  return `${MONEY}${formatAmount(value)}`;
}

// Para tutarı kısaltmadan (birim fiyatlar ve küçük tutarlar için)
export function formatMoneyFull(value: number | string): string {
  return `${MONEY}${formatGold(value)}`;
}
