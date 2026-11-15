import { t } from '@/i18n';

// Veritabanındaki private.perk_quote ile aynı formül. Yalnızca ekranda tahmini
// süre ve fiyatı göstermek için; asıl hesap ve kesinti sunucuda yapılır.
export function perkQuote(
  target: number,
  eduIndex: number,
  paidWith: 'money' | 'gold',
  premium: boolean,
  cfg: Record<string, number>,
) {
  let mult = 1;
  if (target <= (cfg.perk_low_threshold_2 ?? 50)) mult = (cfg.perk_low_mult_1 ?? 0.5) * (cfg.perk_low_mult_2 ?? 0.5);
  else if (target <= (cfg.perk_low_threshold_1 ?? 100)) mult = cfg.perk_low_mult_1 ?? 0.5;
  const k = paidWith === 'gold' ? cfg.perk_k_gold ?? 0.8 : cfg.perk_k_money ?? 10;
  const seconds = Math.ceil(k * target ** 2 * (1 - eduIndex / 50) * mult * (premium ? cfg.perk_premium_mult ?? 0.5 : 1));
  return {
    seconds,
    money: Math.round((cfg.perk_money_coef ?? 230) * target ** 2),
    gold: Math.ceil((cfg.perk_gold_coef ?? 0.003) * target ** 2),
  };
}

export function humanDuration(seconds: number) {
  const h = Math.floor(seconds / 3600);
  const m = Math.ceil((seconds % 3600) / 60);
  if (h > 0) return t('{h}s {m}d', { h, m });
  return t('{m} dk', { m: Math.max(1, m) });
}
