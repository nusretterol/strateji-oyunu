import { router, useFocusEffect, type Href } from 'expo-router';
import { useCallback, useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Loading, Panel, PanelTitle } from '@/components/ui';
import { formatGold, formatGoldInt } from '@/game/format';
import { formatDuration, useNow } from '@/game/useNow';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

type Row = { rank: number; name: string; value: number; me: boolean };
type Tour = {
  week: string;
  ends_at: string;
  rewards: { g1: number; g2: number; g3: number; group: number };
  damage: Row[];
  work: Row[];
  party: Row[];
  army: Row[];
  me: { damage: number; work: number; damage_rank: number; work_rank: number };
  last: { category: string; rank: number; name: string; value: number; gold: number }[];
};

const cats = [
  { key: 'damage', title: 'Savaş hasarı', unit: 'hasar', color: colors.enemy, players: true },
  { key: 'work', title: 'Çalışma', unit: 'enerji', color: colors.money, players: true },
  { key: 'party', title: 'Parti', unit: 'hasar', color: colors.xp, players: false },
  { key: 'army', title: 'Ordu', unit: 'hasar', color: colors.gold, players: false },
] as const;

const medal = (r: number) => (r === 1 ? colors.gold : r === 2 ? '#C9D1E0' : r === 3 ? '#E0915A' : colors.muted);

// Haftalık turnuva: pazartesi başlar, pazar gece biter. İlk üç oyuncu ve kazanan parti/ordu altın kazanır.
export default function Turnuva() {
  const now = useNow();
  const [data, setData] = useState<Tour | null>(null);
  const [failed, setFailed] = useState(false);

  const load = useCallback(async () => {
    const { data: d, error } = await supabase.rpc('tournament_overview');
    setFailed(!!error);
    if (!error) setData(d as Tour);
  }, []);
  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );

  const left = data ? new Date(data.ends_at).getTime() - now : 0;

  return (
    <Screen section="sohbet" title={t('Haftalık turnuva')} subtitle={data ? t('Bitimine {t}', { t: formatDuration(Math.max(0, left)) }) : ''}>
      {!data ? (
        <Loading failed={failed} onRetry={load} color={colors.gold} />
      ) : (
        <>
          <Panel style={styles.prize}>
            <Text style={styles.prizeTitle}>🏆 {t('Ödüller')}</Text>
            <Text style={styles.muted}>
              {t('Hasar ve çalışmada ilk üç: {a} · {b} · {c} altın', { a: formatGoldInt(data.rewards.g1), b: formatGoldInt(data.rewards.g2), c: formatGoldInt(data.rewards.g3) })}
            </Text>
            <Text style={styles.muted}>{t('Kazanan parti ve ordunun her üyesine {g} altın', { g: formatGoldInt(data.rewards.group) })}</Text>
            <View style={{ flex: 1 }} />
            <Text style={[styles.bold, { color: colors.enemy }]}>
              {t('Senin yerin: hasarda #{a} ({d}) · çalışmada #{b} ({w})', {
                a: data.me.damage_rank,
                d: formatGold(data.me.damage),
                b: data.me.work_rank,
                w: formatGold(data.me.work),
              })}
            </Text>
          </Panel>
          <View style={styles.cols}>
            {cats.map((c) => {
              const rows = data[c.key];
              return (
                <Panel key={c.key} style={{ flex: 1, gap: 4 }}>
                  <PanelTitle>
                    <Text style={{ color: c.color }}>{t(c.title)}</Text>
                  </PanelTitle>
                  {rows.length === 0 ? <Text style={styles.small}>{t('Bu hafta henüz kimse yok. İlk sen ol!')}</Text> : null}
                  {rows.map((r, i) => (
                    <Pressable
                      key={`${r.name}-${i}`}
                      disabled={!c.players}
                      accessibilityRole={c.players ? 'button' : 'text'}
                      onPress={() => router.push(`/oyuncu/${encodeURIComponent(r.name)}` as Href)}
                      style={[styles.row, r.me && { borderColor: c.color }]}>
                      <Text style={[styles.rank, { color: medal(r.rank) }]}>{r.rank}</Text>
                      <Text style={styles.name} numberOfLines={1}>
                        {r.name}
                      </Text>
                      <Text style={[styles.value, { color: c.color }]}>{formatGold(r.value)}</Text>
                    </Pressable>
                  ))}
                  <Text style={[styles.small, { marginTop: 'auto' }]}>{t('Birim: {u}', { u: t(c.unit) })}</Text>
                </Panel>
              );
            })}
          </View>
          {data.last.length > 0 ? (
            <Panel>
              <PanelTitle>{t('Geçen haftanın kazananları')}</PanelTitle>
              <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 8 }}>
                {data.last.map((w, i) => {
                  const c = cats.find((x) => x.key === w.category);
                  return (
                    <View key={i} style={styles.winner}>
                      <Text style={[styles.small, { color: c?.color }]}>
                        {t(c?.title ?? w.category)} · {w.rank}.
                      </Text>
                      <Text style={styles.bold} numberOfLines={1}>
                        {w.name}
                      </Text>
                      <Text style={styles.small}>+{formatGoldInt(w.gold)} {t('altın')}</Text>
                    </View>
                  );
                })}
              </View>
            </Panel>
          ) : null}
        </>
      )}
    </Screen>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: 'row', gap: 10 },
  prize: { gap: 4, borderWidth: 2, borderColor: colors.gold },
  prizeTitle: { color: colors.gold, fontWeight: '900', fontSize: 16 },
  bold: { color: colors.text, fontWeight: '800', fontSize: 13 },
  muted: { color: colors.muted, fontSize: 12.5 },
  small: { color: colors.faint, fontSize: 11 },
  row: { flexDirection: 'row', alignItems: 'center', gap: 6, minHeight: 34, paddingHorizontal: 6, borderRadius: radius.sm, borderWidth: 2, borderColor: 'transparent', backgroundColor: colors.panelAlt },
  rank: { width: 20, fontWeight: '900', textAlign: 'center' },
  name: { flex: 1, color: colors.text, fontWeight: '700', fontSize: 12.5 },
  value: { fontWeight: '900', fontSize: 12 },
  winner: { width: 150, padding: 8, borderRadius: radius.sm, backgroundColor: colors.panelAlt, gap: 2 },
});
