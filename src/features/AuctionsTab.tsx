import { withMoney } from '@/components/Money';
import { useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { StyleSheet, Text, TextInput, View } from 'react-native';

import { SelectField } from '@/components/SelectField';
import { GameButton, Loading, Panel, PanelTitle } from '@/components/ui';
import { timeAgo } from '@/features/Headlines';
import { formatAmount, formatGold, formatGoldInt, formatMoney } from '@/game/format';
import { resourceNames, type ResourceKey } from '@/game/types';
import { formatDuration, useNow } from '@/game/useNow';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

type Act = (fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) => Promise<boolean>;
type Auction = {
  id: number;
  kind: 'gold' | 'premium' | 'factory';
  lot: number;
  min_bid: number;
  top_bid: number | null;
  top_bidder: string | null;
  mine_top: boolean;
  mine_seller: boolean;
  bids: number;
  ends_at: string;
  next_min: number;
  factory: { name: string; level: number; resource: ResourceKey; region: string } | null;
};
type Data = {
  min_level: number;
  factory_min_level: number;
  open: Auction[];
  recent: { kind: Auction['kind']; lot: number; bid: number | null; winner: string | null; factory: string | null; at: string }[];
  my_factories: { id: number; name: string; level: number }[];
};

function lotText(a: { kind: Auction['kind']; lot: number; factory?: Auction['factory'] | string | null }) {
  if (a.kind === 'gold') return t('{g} altın', { g: formatGoldInt(a.lot) });
  if (a.kind === 'premium') return t('{d} gün premium', { d: a.lot });
  const f = a.factory;
  return typeof f === 'string' ? f : f ? `${f.name} · ${t('Sv {l}', { l: f.level })}` : t('Fabrika');
}

// Ekonomi › Açık artırma: altın, premium ve fabrika ihaleleri (parayla teklif)
export function AuctionsTab({ busy, act, level, money }: { busy: boolean; act: Act; level: number; money: number }) {
  const now = useNow();
  const [data, setData] = useState<Data | null>(null);
  const [failed, setFailed] = useState(false);
  const [bid, setBid] = useState<Record<number, string>>({});
  const [factory, setFactory] = useState<number | null>(null);
  const [minBid, setMinBid] = useState('');
  const load = useCallback(async () => {
    const { data: d, error } = await supabase.rpc('auctions_overview');
    setFailed(!!error);
    if (d) setData(d as Data);
  }, []);
  useFocusEffect(
    useCallback(() => {
      load();
      const id = setInterval(load, 20_000);
      return () => clearInterval(id);
    }, [load]),
  );
  if (!data) return <Loading failed={failed} onRetry={load} color={colors.shop} />;
  async function run(fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) {
    if (await act(fn, args, ok)) load();
  }
  const canBid = level >= data.min_level;
  const eligible = data.my_factories.filter((f) => f.level >= data.factory_min_level);
  return (
    <View style={styles.cols}>
      <Panel style={{ flex: 1 }}>
        <PanelTitle>{t('Açık artırmalar')}</PanelTitle>
        <Text style={styles.small}>
          {t('Teklif parayla verilir ve emanette tutulur; geçilirsen paran iade edilir. Son 5 dakikada gelen teklif süreyi uzatır. Aynı anda yalnız bir ihalede önde olabilirsin.')}
        </Text>
        {!canBid ? <Text style={[styles.small, { color: colors.enemy }]}>{t('Açık artırmalara {l}. seviyeden sonra katılabilirsin.', { l: data.min_level })}</Text> : null}
        {data.open.length === 0 ? <Text style={styles.muted}>{t('Şu an açık ihale yok.')}</Text> : null}
        {data.open.map((a) => {
          const left = new Date(a.ends_at).getTime() - now;
          const value = Number((bid[a.id] ?? '').replace(/\./g, '')) || a.next_min;
          return (
            <View key={a.id} style={[styles.auction, a.mine_top && { borderColor: colors.friend }]}>
              <View style={{ flex: 1, gap: 2 }}>
                <Text style={styles.title}>{lotText(a)}</Text>
                {a.factory ? (
                  <Text style={styles.small}>
                    {resourceNames[a.factory.resource]} · {a.factory.region}
                  </Text>
                ) : null}
                <Text style={styles.muted}>
                  {a.top_bid ? withMoney(t('En yüksek: {b} · {n}', { b: formatMoney(a.top_bid), n: a.top_bidder ?? '' })) : withMoney(t('Başlangıç: {b}', { b: formatMoney(a.min_bid) }))}
                  {' · '}
                  {t('{n} teklif', { n: a.bids })}
                </Text>
                <Text style={[styles.small, { color: left < 300_000 ? colors.enemy : colors.faint }]}>{t('Bitimine {t}', { t: formatDuration(Math.max(0, left)) })}</Text>
              </View>
              {a.mine_seller ? (
                <Text style={styles.small}>{t('Senin ihalen')}</Text>
              ) : (
                <View style={{ width: 200, gap: 6 }}>
                  <TextInput
                    accessibilityLabel={t('Teklif')}
                    value={bid[a.id] ?? ''}
                    onChangeText={(v) => setBid({ ...bid, [a.id]: v })}
                    placeholder={t('En az {b}', { b: formatAmount(a.next_min) })}
                    placeholderTextColor={colors.faint}
                    keyboardType="number-pad"
                    style={styles.input}
                  />
                  <GameButton
                    tone={a.mine_top ? 'friend' : 'gold'}
                    label={a.mine_top ? t('Öndesin · artır') : t('Teklif ver')}
                    disabled={busy || !canBid || value < a.next_min || money + (a.mine_top ? a.top_bid ?? 0 : 0) < value}
                    onPress={async () => {
                      await run('place_bid', { p_auction: a.id, p_amount: value }, () => t('Teklifin verildi: {b}', { b: formatMoney(value) }));
                      setBid({ ...bid, [a.id]: '' });
                    }}
                  />
                </View>
              )}
            </View>
          );
        })}
      </Panel>
      <View style={{ width: 280, gap: 10 }}>
        <Panel>
          <PanelTitle>{t('Fabrikanı ihaleye koy')}</PanelTitle>
          {eligible.length === 0 ? (
            <Text style={styles.small}>{t('İhaleye en az {l}. seviye fabrika konabilir.', { l: data.factory_min_level })}</Text>
          ) : (
            <>
              <SelectField
                label={t('Fabrika')}
                value={factory}
                placeholder={t('Fabrika seç')}
                options={eligible.map((f) => ({ key: f.id, label: f.name, sub: t('Sv {l}', { l: f.level }) }))}
                onChange={setFactory}
              />
              <TextInput
                accessibilityLabel={t('En düşük teklif')}
                value={minBid}
                onChangeText={setMinBid}
                placeholder={t('En düşük teklif (para)')}
                placeholderTextColor={colors.faint}
                keyboardType="number-pad"
                style={styles.input}
              />
              <GameButton
                tone="gold"
                label={t('24 saatlik ihale aç')}
                disabled={busy || !factory || !(Number(minBid) >= 1000)}
                onPress={() => run('create_factory_auction', { p_factory: factory, p_min_bid: Number(minBid) }, () => t('Fabrika ihaleye kondu'))}
              />
            </>
          )}
        </Panel>
        <Panel>
          <PanelTitle>{t('Son sonuçlar')}</PanelTitle>
          {data.recent.length === 0 ? <Text style={styles.small}>{t('Henüz sonuçlanan ihale yok.')}</Text> : null}
          {data.recent.map((r, i) => (
            <Text key={i} style={styles.small} numberOfLines={1}>
              {lotText(r)} · {r.winner ? withMoney(t('{n} · {b}', { n: r.winner, b: formatMoney(r.bid ?? 0) })) : t('teklif yok')} · {timeAgo(r.at)}
            </Text>
          ))}
        </Panel>
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flex: 1, flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  auction: { flexDirection: 'row', alignItems: 'center', gap: 10, borderWidth: 2, borderColor: colors.line, borderRadius: radius.md, padding: 10 },
  title: { color: colors.text, fontSize: 16, fontWeight: '800' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  input: { minHeight: 44, borderRadius: radius.sm, backgroundColor: colors.bg, borderWidth: 1, borderColor: colors.line, color: colors.text, paddingHorizontal: 12, fontSize: 14 },
});
