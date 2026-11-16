import { useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { StyleSheet, Text, View } from 'react-native';

import { GameButton, Loading, Panel, PanelTitle, ProgressBar } from '@/components/ui';
import { formatAmount, formatGold, formatGoldInt } from '@/game/format';
import { resourceColors } from '@/game/resourceColors';
import { resourceNames, type ResourceKey } from '@/game/types';
import { formatDuration, useNow } from '@/game/useNow';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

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
          return (
            <View key={s.item} style={styles.row}>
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

const styles = StyleSheet.create({
  cols: { flex: 1, flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  row: { flexDirection: 'row', alignItems: 'center', gap: 8, minHeight: 36 },
  dot: { width: 12, height: 12, borderRadius: 6 },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  big: { color: colors.text, fontSize: 32, fontWeight: '900' },
});
