import Ionicons from '@expo/vector-icons/Ionicons';
import { Fragment, type ReactNode } from 'react';

import { MONEY } from '@/game/format';
import { colors } from '@/theme';

// Metindeki para işaretlerini (¤) satır içi para simgesine çevirir. Text içinde kullanılır.
export function withMoney(node: ReactNode, size = 14): ReactNode {
  if (typeof node !== 'string' || !node.includes(MONEY)) return node;
  const parts = node.split(MONEY);
  return parts.map((p, i) => (
    <Fragment key={i}>
      {i > 0 ? <Ionicons name="cash" size={size} color={colors.money} accessibilityLabel="" /> : null}
      {i > 0 ? ' ' : null}
      {p}
    </Fragment>
  ));
}
