import { useState } from 'react';
import { Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { GameButton } from '@/components/ui';
import { formatAmount, formatGold } from '@/game/format';
import { resourceNames } from '@/game/types';
import { t } from '@/i18n';
import { colors, radius } from '@/theme';

type Run = (fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) => unknown;
const items = ['money', 'gold', 'oil', 'ore', 'uranium', 'diamonds'] as const;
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
  const [item, setItem] = useState<(typeof items)[number]>('money');
  const [amount, setAmount] = useState('');
  const value = Number(amount.replace(',', '.'));
  const entries = Object.entries(budget ?? {}).filter(([, v]) => Number(v) > 0);
  return (
    <View style={styles.box}>
      <Text style={styles.small}>
        {autonomy ? `${t('Özerklik: {a}', { a: autonomy })} · ` : ''}
        {t('Vali: {n}', { n: governor ?? t('yok') })} · {autonomy ? t('Özerklik bütçesi') : t('İl bütçesi')}:{' '}
        {entries.length ? entries.map(([k, v]) => `${k === 'money' ? formatAmount(Number(v)) : formatGold(Number(v))} ${itemName(k)}`).join(' · ') : t('boş')}
      </Text>
      {open ? (
        <>
          <View style={styles.chips}>
            {items.map((k) => (
              <Pressable
                key={k}
                accessibilityRole="radio"
                accessibilityState={{ selected: item === k }}
                onPress={() => setItem(k)}
                style={[styles.chip, item === k && { borderColor: colors.gold }]}>
                <Text style={[styles.chipText, { color: item === k ? colors.gold : colors.muted }]}>{itemName(k)}</Text>
              </Pressable>
            ))}
          </View>
          <View style={{ flexDirection: 'row', gap: 8 }}>
            <TextInput
              accessibilityLabel={t('Bağış miktarı')}
              value={amount}
              onChangeText={setAmount}
              placeholder={t('Miktar')}
              placeholderTextColor={colors.faint}
              keyboardType="decimal-pad"
              style={[styles.input, { flex: 1 }]}
            />
            <GameButton
              tone="gold"
              label={t('Bağışla')}
              disabled={busy || !(value > 0)}
              onPress={() => {
                run('donate_to_region', { p_region: regionId, p_item: item, p_amount: value }, (d) => t('İl bütçesine bağışlandı · {a} {i}', { a: formatGold(Number(d)), i: itemName(item) }));
                setAmount('');
              }}
            />
          </View>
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
