import type { ResourceKey } from '@/game/types';
import { colors } from '@/theme';

// Her kaynağın ekrandaki rengi (nokta, çubuk, seçim).
export const resourceColors: Record<ResourceKey, string> = {
  gold: colors.gold,
  oil: '#7C8BA8',
  ore: '#E0915A',
  uranium: colors.friend,
  diamonds: colors.money,
  tanks: '#9BB070',
  aircraft: colors.xp,
  missiles: colors.enemy,
};
