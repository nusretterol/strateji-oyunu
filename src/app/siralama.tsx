import { router, useLocalSearchParams, type Href } from 'expo-router';
import { useCallback, useEffect, useState } from 'react';
import { FlatList, Pressable, StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { GameButton, Loading, Panel } from '@/components/ui';
import { formatGold } from '@/game/format';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius, touch } from '@/theme';

type Kind = 'level' | 'damage' | 'strength';
type Row = { rank: number; nickname: string; level: number; value: number; party: string | null; state_color: string | null; is_me: boolean };
type Result = { kind: Kind; total: number; rows: Row[]; me: { rank: number; value: number } | null };

const tabs: { key: Kind; label: string; unit: string; color: string }[] = [
  { key: 'level', label: 'Seviye', unit: 'Sv', color: colors.xp },
  { key: 'damage', label: 'Savaş hasarı', unit: 'hasar', color: colors.enemy },
  { key: 'strength', label: 'Güç', unit: 'güç', color: colors.gold },
];

// Tüm oyuncuların sıralaması: seviye, toplam savaş hasarı ve güç. Senin yerin hep üstte görünür.
export default function Siralama() {
  const params = useLocalSearchParams<{ k?: string }>();
  const [kind, setKind] = useState<Kind>((tabs.find((x) => x.key === params.k)?.key ?? 'level') as Kind);
  const [data, setData] = useState<Result | null>(null);
  const [failed, setFailed] = useState(false);
  const [more, setMore] = useState(false);

  const load = useCallback(async () => {
    setFailed(false);
    const { data: d, error } = await supabase.rpc('rankings', { p_kind: kind, p_offset: 0 });
    if (error) {
      setFailed(true);
      return;
    }
    setData(d as Result);
  }, [kind]);

  useEffect(() => {
    setData(null);
    load();
  }, [load]);

  async function loadMore() {
    if (!data || more || data.rows.length >= data.total) return;
    setMore(true);
    const { data: d } = await supabase.rpc('rankings', { p_kind: kind, p_offset: data.rows.length });
    setMore(false);
    if (d) setData({ ...data, rows: [...data.rows, ...(d as Result).rows] });
  }

  const tab = tabs.find((x) => x.key === kind)!;
  const fmt = (v: number) => (kind === 'level' ? `${t('Sv')} ${v}` : kind === 'damage' ? t('{d} hasar', { d: formatGold(v) }) : t('{d} güç', { d: v }));

  return (
    <Screen section="sohbet" title={t('Sıralama')} subtitle={data ? t('{n} oyuncu', { n: data.total }) : ''} scroll={false}>
      <View style={styles.cols}>
        <View style={{ width: 210, gap: 8 }}>
          {tabs.map((x) => (
            <Pressable
              key={x.key}
              accessibilityRole="tab"
              accessibilityState={{ selected: x.key === kind }}
              onPress={() => setKind(x.key)}
              style={[styles.tab, x.key === kind && { borderColor: x.color, backgroundColor: colors.panelAlt }]}>
              <Text style={[styles.tabText, x.key === kind && { color: x.color }]}>{t(x.label)}</Text>
            </Pressable>
          ))}
          {data?.me ? (
            <Panel style={{ borderWidth: 2, borderColor: tab.color }}>
              <Text style={styles.small}>{t('SENİN YERİN')}</Text>
              <Text style={[styles.myRank, { color: tab.color }]}>#{data.me.rank}</Text>
              <Text style={styles.muted}>{fmt(Number(data.me.value))}</Text>
              <Text style={styles.small}>{t('{n} oyuncu içinde', { n: data.total })}</Text>
            </Panel>
          ) : null}
          <Text style={styles.small}>{t('Sıralama her açılışta güncellenir. Bir oyuncuya dokunup profilini görebilirsin.')}</Text>
        </View>

        <View style={{ flex: 1 }}>
          {!data ? (
            <Loading failed={failed} onRetry={load} color={tab.color} />
          ) : (
            <FlatList
              data={data.rows}
              keyExtractor={(r) => `${r.rank}-${r.nickname}`}
              onEndReached={loadMore}
              onEndReachedThreshold={0.4}
              contentContainerStyle={{ gap: 4, paddingBottom: 12 }}
              ListEmptyComponent={<Text style={styles.muted}>{t('Henüz kimse yok.')}</Text>}
              ListFooterComponent={
                data.rows.length < data.total ? <GameButton tone="xp" label={more ? '…' : t('Daha fazla göster')} onPress={loadMore} disabled={more} /> : undefined
              }
              renderItem={({ item: r }) => {
                const medal = r.rank === 1 ? colors.gold : r.rank === 2 ? '#C9D1E0' : r.rank === 3 ? '#E0915A' : null;
                return (
                  <Pressable
                    accessibilityRole="button"
                    accessibilityLabel={t('{r}. {n}, {v}', { r: r.rank, n: r.nickname, v: fmt(Number(r.value)) })}
                    onPress={() => router.push(`/oyuncu/${encodeURIComponent(r.nickname)}` as Href)}
                    style={({ pressed }) => [styles.row, r.is_me && { borderColor: tab.color }, pressed && { backgroundColor: colors.line }]}>
                    <Text style={[styles.rank, medal ? { color: medal } : null]}>{r.rank}</Text>
                    <View style={[styles.dot, { backgroundColor: r.state_color ?? colors.line }]} />
                    <View style={{ flex: 1 }}>
                      <Text style={styles.name} numberOfLines={1}>
                        {r.nickname}
                        {r.is_me ? ` (${t('sen')})` : ''}
                      </Text>
                      <Text style={styles.small} numberOfLines={1}>
                        {t('Sv {l}', { l: r.level })}
                        {r.party ? ` · ${r.party}` : ''}
                      </Text>
                    </View>
                    <Text style={[styles.value, { color: tab.color }]}>{fmt(Number(r.value))}</Text>
                  </Pressable>
                );
              }}
            />
          )}
        </View>
      </View>
    </Screen>
  );
}

const styles = StyleSheet.create({
  cols: { flex: 1, flexDirection: 'row', gap: 10 },
  tab: { minHeight: touch, borderRadius: radius.sm, borderWidth: 2, borderColor: colors.line, justifyContent: 'center', paddingHorizontal: 12 },
  tabText: { color: colors.muted, fontWeight: '800', fontSize: 14 },
  myRank: { fontSize: 30, fontWeight: '900' },
  muted: { color: colors.muted, fontSize: 13 },
  small: { color: colors.faint, fontSize: 11 },
  row: {
    minHeight: 52,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    paddingHorizontal: 12,
    borderRadius: radius.sm,
    borderWidth: 2,
    borderColor: 'transparent',
    backgroundColor: colors.panel,
  },
  rank: { width: 36, color: colors.text, fontWeight: '900', fontSize: 16, textAlign: 'center' },
  dot: { width: 8, height: 8, borderRadius: 4 },
  name: { color: colors.text, fontWeight: '800', fontSize: 14 },
  value: { fontWeight: '900', fontSize: 14 },
});
