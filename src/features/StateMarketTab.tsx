import { useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { SelectField } from '@/components/SelectField';
import { GameButton, Loading, Panel, PanelTitle } from '@/components/ui';
import { formatAmount, formatGold, formatMoney } from '@/game/format';
import { resourceColors } from '@/game/resourceColors';
import { resourceNames, type ResourceKey } from '@/game/types';
import { formatDuration, useNow } from '@/game/useNow';
import { t, trName } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

type Act = (fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) => Promise<boolean>;
type Offer = { id: number; state: string; state_id: number; color: string; item: ResourceKey; amount: number; price: number; expires_at: string; mine: boolean; sanctioned: boolean };
type Data = {
  role: 'state' | 'region' | null;
  state_id: number | null;
  offers: Offer[];
  budget: Record<string, number> | null;
  region: string | null;
  sanctions: { id: number; name: string }[];
  sanctioned_by: string[];
  states: { id: number; name: string }[];
};
const items = ['oil', 'ore', 'coal', 'gas', 'uranium', 'diamonds'] as const;

// Ekonomi › Devlet pazarı: devletler bütçelerindeki kaynakları birbirine satar. Yaptırım listesi de burada.
export function StateMarketTab({ busy, act }: { busy: boolean; act: Act }) {
  const now = useNow();
  const [data, setData] = useState<Data | null>(null);
  const [failed, setFailed] = useState(false);
  const [item, setItem] = useState<(typeof items)[number]>('oil');
  const [amount, setAmount] = useState('');
  const [price, setPrice] = useState('');
  const [qty, setQty] = useState<Record<number, string>>({});
  const [target, setTarget] = useState<number | null>(null);
  const load = useCallback(async () => {
    const { data: d, error } = await supabase.rpc('state_market_overview');
    setFailed(!!error);
    if (d) setData(d as Data);
  }, []);
  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );
  if (!data) return <Loading failed={failed} onRetry={load} color={colors.shop} />;
  async function run(fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) {
    if (await act(fn, args, ok)) load();
  }
  const budget = data.budget ?? {};
  const canBuy = data.role !== null;
  return (
    <View style={styles.cols}>
      <Panel style={{ flex: 1 }}>
        <PanelTitle>{t('Devlet pazarı')}</PanelTitle>
        <Text style={styles.small}>
          {canBuy
            ? data.role === 'state'
              ? t('Devlet bütçesiyle alırsın; aldığın kaynak bütçeye girer.')
              : t('{r} il bütçesiyle alırsın; aldığın kaynak il bütçesine girer.', { r: data.region ?? '' })
            : t('Devlet pazarından yalnız liderler, ekonomi bakanları ve valiler alım yapar.')}
        </Text>
        {data.sanctioned_by.length ? (
          <Text style={[styles.small, { color: colors.enemy }]}>{t('Devletine yaptırım uygulayanlar: {s}', { s: data.sanctioned_by.map(trName).join(', ') })}</Text>
        ) : null}
        {data.offers.length === 0 ? <Text style={styles.muted}>{t('Şu an satışta kaynak yok.')}</Text> : null}
        {data.offers.map((o) => {
          const left = new Date(o.expires_at).getTime() - now;
          const q = Number((qty[o.id] ?? '').replace(',', '.')) || o.amount;
          return (
            <View key={o.id} style={styles.offer}>
              <View style={[styles.dot, { backgroundColor: resourceColors[o.item] }]} />
              <View style={{ flex: 1 }}>
                <Text style={styles.bold}>
                  {formatAmount(o.amount)} {resourceNames[o.item]} · {formatGold(o.price)} {t('para/birim')}
                </Text>
                <Text style={styles.small}>
                  <Text style={{ color: o.color, fontWeight: '800' }}>{trName(o.state)}</Text> · {t('{t} kaldı', { t: formatDuration(Math.max(0, left)) })}
                </Text>
              </View>
              {o.mine ? (
                <GameButton tone="enemy" label={t('Geri çek')} disabled={busy} onPress={() => run('state_market_cancel', { p_offer: o.id }, () => t('Teklif bütçeye geri döndü'))} />
              ) : canBuy ? (
                <>
                  <TextInput
                    accessibilityLabel={t('Miktar')}
                    value={qty[o.id] ?? ''}
                    onChangeText={(v) => setQty({ ...qty, [o.id]: v })}
                    placeholder={formatAmount(o.amount)}
                    placeholderTextColor={colors.faint}
                    keyboardType="decimal-pad"
                    style={[styles.input, { width: 90 }]}
                  />
                  <GameButton
                    tone="gold"
                    label={o.sanctioned ? t('Yaptırım') : t('Al · {m}', { m: formatMoney(Math.ceil(q * o.price)) })}
                    disabled={busy || o.sanctioned || Number(budget.money ?? 0) < Math.ceil(q * o.price)}
                    onPress={() => run('state_market_buy', { p_offer: o.id, p_amount: q }, (d) => t('{a} {i} bütçeye alındı', { a: formatAmount((d as { amount: number }).amount), i: resourceNames[o.item] }))}
                  />
                </>
              ) : null}
            </View>
          );
        })}
      </Panel>

      {data.role === 'state' ? (
        <View style={{ width: 290, gap: 10 }}>
          <Panel>
            <PanelTitle>{t('Bütçeden sat')}</PanelTitle>
            <View style={styles.chips}>
              {items.map((k) => (
                <Pressable key={k} accessibilityRole="radio" accessibilityState={{ selected: item === k }} onPress={() => setItem(k)} style={[styles.chip, item === k && { borderColor: resourceColors[k] }]}>
                  <Text style={[styles.chipText, { color: item === k ? resourceColors[k] : colors.muted }]}>{resourceNames[k]}</Text>
                </Pressable>
              ))}
            </View>
            <Text style={styles.small}>{t('Bütçede: {b}', { b: formatAmount(Number(budget[item] ?? 0)) })}</Text>
            <View style={{ flexDirection: 'row', gap: 8 }}>
              <TextInput accessibilityLabel={t('Miktar')} value={amount} onChangeText={setAmount} placeholder={t('Miktar')} placeholderTextColor={colors.faint} keyboardType="decimal-pad" style={[styles.input, { flex: 1 }]} />
              <TextInput accessibilityLabel={t('Birim fiyat')} value={price} onChangeText={setPrice} placeholder={t('Birim fiyat')} placeholderTextColor={colors.faint} keyboardType="decimal-pad" style={[styles.input, { flex: 1 }]} />
            </View>
            <GameButton
              tone="gold"
              label={t('Satışa koy (7 gün)')}
              disabled={busy || !(Number(amount) > 0) || !(Number(price.replace(',', '.')) > 0)}
              onPress={async () => {
                await run('state_market_sell', { p_item: item, p_amount: Number(amount), p_price: Number(price.replace(',', '.')) }, () => t('Bütçeden satışa kondu'));
                setAmount('');
              }}
            />
            <Text style={styles.small}>{t('7 günde satılmayan kısım bütçeye geri döner. Satış parası devlet bütçesine gider.')}</Text>
          </Panel>
          <Panel>
            <PanelTitle>{t('Yaptırımlar')}</PanelTitle>
            <Text style={styles.small}>{t('Yaptırım uyguladığın devlet, devlet pazarından alamaz; vatandaşların da o devletin vatandaşlarına pazarda satış yapamaz.')}</Text>
            {data.sanctions.map((s) => (
              <View key={s.id} style={styles.rowBetween}>
                <Text style={styles.bold}>{trName(s.name)}</Text>
                <GameButton tone="friend" label={t('Kaldır')} disabled={busy} onPress={() => run('set_sanction', { p_state: s.id, p_on: false }, () => t('Yaptırım kaldırıldı'))} />
              </View>
            ))}
            <SelectField
              label={t('Devlet')}
              value={target}
              placeholder={t('Devlet seç')}
              options={data.states.filter((s) => !data.sanctions.some((x) => x.id === s.id)).map((s) => ({ key: s.id, label: trName(s.name) }))}
              onChange={setTarget}
            />
            <GameButton tone="enemy" label={t('Yaptırım uygula')} disabled={busy || !target} onPress={() => run('set_sanction', { p_state: target, p_on: true }, () => t('Yaptırım uygulandı'))} />
          </Panel>
        </View>
      ) : null}
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flex: 1, flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  offer: { flexDirection: 'row', alignItems: 'center', gap: 8, minHeight: 52, borderBottomWidth: 1, borderBottomColor: colors.line, paddingVertical: 4 },
  dot: { width: 12, height: 12, borderRadius: 6 },
  rowBetween: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', gap: 6 },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  chip: { minHeight: 36, paddingHorizontal: 10, borderRadius: 10, borderWidth: 2, borderColor: colors.line, justifyContent: 'center' },
  chipText: { fontSize: 12, fontWeight: '800' },
  input: { minHeight: 44, borderRadius: radius.sm, backgroundColor: colors.bg, borderWidth: 1, borderColor: colors.line, color: colors.text, paddingHorizontal: 12, fontSize: 14 },
});
