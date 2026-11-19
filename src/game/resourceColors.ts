import type { ResourceKey } from '@/game/types';
import { colors } from '@/theme';

// Her kaynağın ekrandaki rengi (nokta, çubuk, seçim).
export const resourceColors: Record<ResourceKey, string> = {
  gold: colors.gold,
  oil: '#7C8BA8',
  ore: '#E0915A',
  uranium: colors.friend,
  diamonds: colors.money,
  coal: '#8A8AA0',
  gas: '#5FD3C6',
  tanks: '#9BB070',
  aircraft: colors.xp,
  missiles: colors.enemy,
};
