import { useCallback, useEffect, useState } from 'react';
import { Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { GameButton } from '@/components/ui';
import { formatAmount, formatGoldInt } from '@/game/format';
import { useGame } from '@/game/GameProvider';
import { resourceColors } from '@/game/resourceColors';
import { resourceNames, type ResourceKey } from '@/game/types';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

type Run = (fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) => unknown;
const items = ['money', 'gold', 'oil', 'ore', 'coal', 'gas', 'uranium', 'diamonds'] as const;
type Item = (typeof items)[number];
export const donateItemName = (k: string) => (k === 'money' ? t('Para') : (resourceNames as Record<string, string>)[k] ?? k);

// Bağış formu (devlete ya da ile): ne bağışlanacağı, sende ne kadar olduğu ve hızlı miktar seçimi.
// Para ve altın tam sayı, kaynaklar iki basamaklı.
export function DonateBox({ target, id, busy, run }: { target: 'state' | 'region'; id: number | null; busy: boolean; run: Run }) {
  const { player } = useGame();
  const [item, setItem] = useState<Item>('money');
  const [amount, setAmount] = useState('');
  const [storage, setStorage] = useState<Record<string, number>>({});
  const loadStorage = useCallback(async () => {
    const { data } = await supabase.rpc('storage_overview');
    const list = (data as { items?: { item: string; amount: number }[] } | null)?.items ?? [];
    setStorage(Object.fromEntries(list.map((x) => [x.item, Number(x.amount)])));
  }, []);
  useEffect(() => {
    loadStorage();
  }, [loadStorage]);

  const whole = item === 'money' || item === 'gold';
  const have = item === 'money' ? Number(player?.money ?? 0) : item === 'gold' ? Math.floor(Number(player?.gold ?? 0)) : storage[item] ?? 0;
  const parsed = Number(amount.replace(/\./g, '').replace(',', '.'));
  const value = whole ? Math.floor(parsed) : Math.floor(parsed * 100) / 100;
  const pick = (f: number) => setAmount(String(whole ? Math.floor(have * f) : Math.floor(have * f * 100) / 100));

  async function submit() {
    const fn = target === 'state' ? 'donate_to_state' : 'donate_to_region';
    const args = target === 'state' ? { p_item: item, p_amount: value, p_state: id } : { p_region: id, p_item: item, p_amount: value };
    const label = donateItemName(item);
    await run(fn, args, (d) =>
      target === 'state'
        ? t('Bütçeye bağışlandı · {a} {i}', { a: whole ? formatGoldInt(Number(d)) : formatAmount(Number(d)), i: label })
        : t('İl bütçesine bağışlandı · {a} {i}', { a: whole ? formatGoldInt(Number(d)) : formatAmount(Number(d)), i: label }),
    );
    setAmount('');
    loadStorage();
  }

  return (
    <View style={{ gap: 8 }}>
      <View style={styles.chips}>
        {items.map((k) => (
          <Pressable
            key={k}
            accessibilityRole="radio"
            accessibilityState={{ selected: item === k }}
            onPress={() => {
              setItem(k);
              setAmount('');
            }}
            style={[styles.chip, item === k && { borderColor: k === 'money' ? colors.money : resourceColors[k as ResourceKey] }]}>
            <Text style={[styles.chipText, { color: item === k ? (k === 'money' ? colors.money : resourceColors[k as ResourceKey]) : colors.muted }]}>{donateItemName(k)}</Text>
          </Pressable>
        ))}
      </View>
      <Text style={styles.small}>{t('Sende: {h}', { h: whole ? formatGoldInt(have) : formatAmount(have) })}</Text>
      <View style={{ flexDirection: 'row', gap: 6 }}>
        <TextInput
          accessibilityLabel={t('Bağış miktarı')}
          value={amount}
          onChangeText={setAmount}
          placeholder={t('Miktar')}
          placeholderTextColor={colors.faint}
          keyboardType={whole ? 'number-pad' : 'decimal-pad'}
          style={[styles.input, { flex: 1 }]}
        />
        {[
          { f: 0.1, l: '%10' },
          { f: 0.5, l: '%50' },
          { f: 1, l: t('Tümü') },
        ].map((x) => (
          <Pressable key={x.l} accessibilityRole="button" onPress={() => pick(x.f)} style={styles.quick}>
            <Text style={{ color: colors.muted, fontWeight: '800', fontSize: 12 }}>{x.l}</Text>
          </Pressable>
        ))}
      </View>
      <GameButton tone="gold" label={t('Bağışla')} disabled={busy || !id || !(value > 0) || value > have} onPress={submit} />
    </View>
  );
}

const styles = StyleSheet.create({
  small: { color: colors.faint, fontSize: 11 },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  chip: { minHeight: 36, paddingHorizontal: 8, borderRadius: 10, borderWidth: 2, borderColor: colors.line, justifyContent: 'center' },
  chipText: { fontSize: 12, fontWeight: '800' },
  input: { minHeight: 44, borderRadius: radius.sm, backgroundColor: colors.bg, borderWidth: 1, borderColor: colors.line, color: colors.text, paddingHorizontal: 12, fontSize: 14 },
  quick: { minHeight: 44, minWidth: 44, paddingHorizontal: 8, borderRadius: radius.sm, backgroundColor: colors.panelAlt, alignItems: 'center', justifyContent: 'center' },
});
