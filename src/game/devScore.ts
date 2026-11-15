import { t } from '@/i18n';
import { colors } from '@/theme';

// İl gelişmişlik puanı (1–5) ve haritadaki rengi. Puan sunucuda endekslerden hesaplanır (regions.dev_score).
export const devLevels: { score: number; label: string; color: string }[] = [
  { score: 5, label: 'Çok gelişmiş', color: colors.friend },
  { score: 4, label: 'Gelişmiş', color: colors.gold },
  { score: 3, label: 'Orta', color: colors.money },
  { score: 2, label: 'Az gelişmiş', color: colors.enemy },
  { score: 1, label: 'Geri kalmış', color: '#F4F2FF' },
];

export function devColor(score: number | undefined) {
  return devLevels.find((l) => l.score === score)?.color ?? colors.panelAlt;
}

export function devLabel(score: number | undefined) {
  return t(devLevels.find((l) => l.score === score)?.label ?? '');
}
