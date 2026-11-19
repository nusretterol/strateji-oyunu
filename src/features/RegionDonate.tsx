import { withMoney } from '@/components/Money';
import { useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { DonateBox } from '@/features/DonateBox';
import { formatAmount, formatGoldInt, formatMoney } from '@/game/format';
import { resourceNames } from '@/game/types';
import { t } from '@/i18n';
import { colors, radius } from '@/theme';

type Run = (fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) => unknown;
const itemName = (k: string) => (k === 'money' ? t('Para') : (resourceNames as Record<string, string>)[k] ?? k);

// Harita › il paneli: il bütçesi, valisi ve ile bağış. İldeki bina ve araştırmalar önce bu bütçeden ödenir.
export function RegionDonate({
  regionId,
  governor,
  autonomy,
  budget,
  busy,
  run,
}: {
  regionId: number;
  governor: string | null | undefined;
  autonomy?: string | null;
  budget: Record<string, number> | undefined;
  busy: boolean;
  run: Run;
}) {
  const [open, setOpen] = useState(false);
  const entries = Object.entries(budget ?? {}).filter(([, v]) => Number(v) > 0);
  return (
    <View style={styles.box}>
      <Text style={styles.small}>
        {autonomy ? `${t('Özerklik: {a}', { a: autonomy })} · ` : ''}
        {t('Vali: {n}', { n: governor ?? t('yok') })} · {autonomy ? t('Özerklik bütçesi') : t('İl bütçesi')}:{' '}
        {entries.length ? withMoney(entries.map(([k, v]) => (k === 'money' ? formatMoney(Number(v)) : `${k === 'gold' ? formatGoldInt(Number(v)) : formatAmount(Number(v))} ${itemName(k)}`)).join(' · ')) : t('boş')}
      </Text>
      {open ? (
        <>
          <DonateBox target="region" id={regionId} busy={busy} run={run} />
          <Text style={styles.small}>{t('İldeki bina ve kaynak araştırmaları önce il bütçesinden ödenir.')}</Text>
        </>
      ) : (
        <Pressable accessibilityRole="button" onPress={() => setOpen(true)} style={styles.link}>
          <Text style={{ color: colors.gold, fontWeight: '800', fontSize: 12 }}>{t('Bu ile bağış yap ›')}</Text>
        </Pressable>
      )}
    </View>
  );
}

const styles = StyleSheet.create({
  box: { gap: 6, backgroundColor: colors.panelAlt, borderRadius: radius.sm, padding: 8 },
  small: { color: colors.faint, fontSize: 11 },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  chip: { minHeight: 36, paddingHorizontal: 8, borderRadius: 10, borderWidth: 2, borderColor: colors.line, justifyContent: 'center' },
  chipText: { fontSize: 12, fontWeight: '800' },
  input: { minHeight: 44, borderRadius: 10, backgroundColor: colors.bg, borderWidth: 1, borderColor: colors.line, color: colors.text, paddingHorizontal: 12, fontSize: 14 },
  link: { minHeight: 44, justifyContent: 'center' },
});
