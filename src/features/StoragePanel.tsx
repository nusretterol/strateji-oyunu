import { withMoney } from '@/components/Money';
import { useFocusEffect } from 'expo-router';
import { useCallback, useEffect, useState } from 'react';
import { Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { GameButton, Loading, Panel, PanelTitle, ProgressBar } from '@/components/ui';
import { formatAmount, formatGold, formatGoldInt, formatMoney, formatMoneyFull } from '@/game/format';
import { useGame } from '@/game/GameProvider';
import { resourceColors } from '@/game/resourceColors';
import { resourceNames, type ResourceKey } from '@/game/types';
import { formatDuration, useNow } from '@/game/useNow';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

type Act = (fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) => Promise<boolean>;
type Storage = {
  items: { item: ResourceKey; name: string; amount: number; limit: number }[];
  energy_drinks: number;
  drink_ready_at: string | null;
  drink_gold: number;
};

// Ekonomi › Depo: kaynak ve silahlar (depo sınırıyla) ve enerji içeceği
export function StoragePanel({ busy, act, gold }: { busy: boolean; act: Act; gold: number }) {
  const now = useNow();
  const [data, setData] = useState<Storage | null>(null);
  const [failed, setFailed] = useState(false);
  // Açık hızlı işlem: hangi kaynak, alış mı satış mı
  const [quick, setQuick] = useState<{ item: ResourceKey; side: 'buy' | 'sell' } | null>(null);
  const load = useCallback(async () => {
    const { data: d, error } = await supabase.rpc('storage_overview');
    setFailed(!!error);
    if (d) setData(d as Storage);
  }, []);
  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );
  if (!data) return <Loading failed={failed} onRetry={load} color={colors.shop} />;
  const readyIn = data.drink_ready_at ? new Date(data.drink_ready_at).getTime() - now : 0;
  async function run(fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) {
    if (await act(fn, args, ok)) load();
  }
  return (
    <View style={styles.cols}>
      <Panel style={{ flex: 1 }}>
        <PanelTitle>{t('Depo')}</PanelTitle>
        <Text style={styles.small}>{t('Depo sınırı seviyen ve dayanıklılığınla büyür; premium iki katına çıkarır. Dolu depoya pazardan alım ve üretim yapılamaz.')}</Text>
        {data.items.map((s) => {
          const full = s.amount >= s.limit;
          const open = quick?.item === s.item ? quick.side : null;
          return (
            <View key={s.item}>
            <View style={styles.row}>
              <View style={[styles.dot, { backgroundColor: resourceColors[s.item] ?? colors.muted }]} />
              <Text style={[styles.bold, { width: 110 }]} numberOfLines={1}>
                {resourceNames[s.item] ?? s.name}
              </Text>
              <View style={{ flex: 1 }}>
                <ProgressBar value={s.limit > 0 ? Math.min(1, s.amount / s.limit) : 0} color={full ? colors.enemy : colors.shop} height={8} />
              </View>
              <Text style={[styles.muted, { width: 130, textAlign: 'right' }, full && { color: colors.enemy }]}>
                {formatAmount(s.amount)} / {formatAmount(s.limit)}
              </Text>
              <QuickToggle label={t('Al')} on={open === 'buy'} color={colors.friend} onPress={() => setQuick(open === 'buy' ? null : { item: s.item, side: 'buy' })} />
              <QuickToggle label={t('Sat')} on={open === 'sell'} color={colors.gold} onPress={() => setQuick(open === 'sell' ? null : { item: s.item, side: 'sell' })} />
            </View>
            {open ? (
              <QuickTrade
                key={`${s.item}-${open}`}
                item={s.item}
                side={open}
                have={s.amount}
                room={Math.max(0, s.limit - s.amount)}
                busy={busy}
                run={run}
                onClose={() => setQuick(null)}
              />
            ) : null}
            </View>
          );
        })}
      </Panel>
      <Panel style={{ width: 280 }}>
        <PanelTitle>{t('Enerji içeceği')}</PanelTitle>
        <Text style={styles.small}>
          {t('Her içecek 1 enerji verir. 10 dakikada bir kullanılır; eksik enerjin kadar içilir. Pazarda satılmaz.')}
        </Text>
        <Text style={styles.big}>{formatAmount(data.energy_drinks)}</Text>
        <GameButton
          tone="xp"
          label={readyIn > 0 ? t('Hazır olmasına {t}', { t: formatDuration(readyIn) }) : t('İç ve enerji doldur')}
          disabled={busy || readyIn > 0 || data.energy_drinks <= 0}
          onPress={() => run('use_energy_drinks', {}, (d) => t('+{e} enerji', { e: (d as { energy: number }).energy }))}
        />
        <Text style={styles.small}>{t('Üret (100 içecek = {g} altın)', { g: formatGoldInt(100 * data.drink_gold) })}</Text>
        <View style={{ flexDirection: 'row', gap: 6 }}>
          {[20, 100, 200].map((q) => (
            <GameButton
              key={q}
              style={{ flex: 1 }}
              tone="gold"
              label={`${q}`}
              disabled={busy || gold < q * data.drink_gold}
              onPress={() => run('craft_energy_drinks', { p_qty: q }, () => t('{q} enerji içeceği üretildi', { q }))}
            />
          ))}
        </View>
      </Panel>
    </View>
  );
}

function QuickToggle({ label, on, color, onPress }: { label: string; on: boolean; color: string; onPress: () => void }) {
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityState={{ selected: on }}
      onPress={onPress}
      hitSlop={4}
      style={[styles.qBtn, { borderColor: color }, on && { backgroundColor: color }]}>
      <Text style={[styles.qBtnText, { color: on ? colors.bg : color }]}>{label}</Text>
    </Pressable>
  );
}

type Offer = { id: number; amount: number; price: number; mine: boolean };
const WHOLE = new Set(['gold', 'tanks', 'aircraft', 'missiles']);

// Hızlı al / sat: pazardaki en iyi tekliflerden (kendi tekliflerin hariç) anında işlem
function QuickTrade({
  item,
  side,
  have,
  room,
  busy,
  run,
  onClose,
}: {
  item: ResourceKey;
  side: 'buy' | 'sell';
  have: number;
  room: number;
  busy: boolean;
  run: (fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) => Promise<void>;
  onClose: () => void;
}) {
  const { player } = useGame();
  const [offers, setOffers] = useState<Offer[] | null>(null);
  const [amount, setAmount] = useState('');
  const whole = WHOLE.has(item);
  useEffect(() => {
    let alive = true;
    supabase.rpc('market_book', { p_item: item }).then(({ data }) => {
      if (!alive || !data) return;
      const b = data as { sells: Offer[]; buys: Offer[] };
      setOffers((side === 'buy' ? b.sells : b.buys).filter((o) => !o.mine).map((o) => ({ ...o, amount: Number(o.amount), price: Number(o.price) })));
    });
    return () => {
      alive = false;
    };
  }, [item, side]);
  if (!offers) return <Text style={[styles.small, styles.qBox]}>{t('Pazar yükleniyor…')}</Text>;
  if (offers.length === 0) {
    return (
      <View style={styles.qBox}>
        <Text style={styles.muted}>{side === 'buy' ? t('Pazarda satış teklifi yok.') : t('Pazarda alış teklifi yok.')}</Text>
      </View>
    );
  }
  const money = Number(player?.money ?? 0);
  // Ne kadar yapılabilir: istenen miktar, pazar, para (alım) ya da elindeki (satış), depo boşluğu (alım)
  const cap = side === 'buy' ? room : have;
  let want = Number(amount.replace(',', '.')) || 0;
  if (whole) want = Math.floor(want);
  want = Math.min(want, cap);
  let left = want;
  let got = 0;
  let total = 0;
  let worst = offers[0].price;
  let cash = money;
  for (const o of offers) {
    if (left <= 0) break;
    let take = Math.min(left, o.amount);
    if (side === 'buy') take = Math.min(take, Math.floor((cash / o.price) * 100) / 100);
    if (whole) take = Math.floor(take);
    if (take <= 0) break;
    const cost = side === 'buy' ? Math.ceil(take * o.price) : Math.floor(take * o.price);
    cash -= cost;
    total += cost;
    got += take;
    left -= take;
    worst = o.price;
  }
  got = Math.round(got * 100) / 100;
  const marketAll = offers.reduce((a, o) => a + o.amount, 0);
  const presets = side === 'buy' ? [10, 100, 1000] : [];
  return (
    <View style={styles.qBox}>
      <Text style={styles.muted}>
        {withMoney(side === 'buy'
          ? t('En ucuz satış: {p} · pazarda {n}', { p: formatMoneyFull(offers[0].price), n: formatAmount(marketAll) })
          : t('En iyi alış: {p} · pazarda {n}', { p: formatMoneyFull(offers[0].price), n: formatAmount(marketAll) }), 12)}
      </Text>
      <View style={styles.qRow}>
        <TextInput
          value={amount}
          onChangeText={setAmount}
          keyboardType={whole ? 'number-pad' : 'decimal-pad'}
          placeholder={t('Miktar')}
          placeholderTextColor={colors.faint}
          style={styles.qInput}
          accessibilityLabel={t('Miktar')}
        />
        {presets.map((q) => (
          <QuickToggle key={q} label={formatAmount(q)} on={false} color={colors.muted} onPress={() => setAmount(String(q))} />
        ))}
        {side === 'sell' ? (
          <QuickToggle label={t('Hepsi')} on={false} color={colors.muted} onPress={() => setAmount(String(whole ? Math.floor(have) : have))} />
        ) : null}
        <GameButton
          style={{ flex: 1 }}
          tone={side === 'buy' ? 'xp' : 'gold'}
          label={
            got > 0
              ? side === 'buy'
                ? t('{n} al · {m}', { n: formatAmount(got), m: formatMoney(total) })
                : t('{n} sat · +{m}', { n: formatAmount(got), m: formatMoney(total) })
              : side === 'buy'
                ? t('Hızlı al')
                : t('Hızlı sat')
          }
          disabled={busy || got <= 0}
          onPress={() =>
            run('quick_trade', { p_item: item, p_side: side, p_amount: got, p_limit: worst }, (d) => {
              const r = d as { amount: number; total: number };
              onClose();
              return side === 'buy'
                ? t('{n} {r} alındı · {m} para', { n: formatAmount(r.amount), r: resourceNames[item], m: formatAmount(r.total) })
                : t('{n} {r} satıldı · +{m} para', { n: formatAmount(r.amount), r: resourceNames[item], m: formatAmount(r.total) });
            })
          }
        />
      </View>
      {want > 0 && got < want ? (
        <Text style={styles.small}>
          {side === 'buy' && got < Math.min(want, marketAll) ? t('Paran {n} adede yetiyor.', { n: formatAmount(got) }) : t('Pazarda bu fiyatlardan {n} var.', { n: formatAmount(got) })}
        </Text>
      ) : null}
      {side === 'buy' && room <= 0 ? <Text style={[styles.small, { color: colors.enemy }]}>{t('Depon dolu.')}</Text> : null}
    </View>
  );
}

const styles = StyleSheet.create({
  qBtn: { minHeight: 32, minWidth: 44, paddingHorizontal: 10, borderRadius: radius.pill, borderWidth: 2, alignItems: 'center', justifyContent: 'center' },
  qBtnText: { fontSize: 12, fontWeight: '800' },
  qBox: { marginLeft: 20, marginBottom: 6, padding: 8, gap: 6, borderRadius: radius.md, backgroundColor: colors.bg },
  qRow: { flexDirection: 'row', alignItems: 'center', gap: 6 },
  qInput: {
    width: 90,
    minHeight: 36,
    paddingHorizontal: 8,
    borderRadius: radius.sm,
    borderWidth: 2,
    borderColor: colors.line,
    color: colors.text,
    fontWeight: '700',
  },
  cols: { flex: 1, flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  row: { flexDirection: 'row', alignItems: 'center', gap: 8, minHeight: 36 },
  dot: { width: 12, height: 12, borderRadius: 6 },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  big: { color: colors.text, fontSize: 32, fontWeight: '900' },
});
