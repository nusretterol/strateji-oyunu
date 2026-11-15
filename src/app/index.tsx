import { Link } from 'expo-router';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { GameButton, Panel, PanelTitle, ProgressBar } from '@/components/ui';
import { colors } from '@/theme';

// Ana üs. Veriler şimdilik örnek; Faz 1'de Supabase'den gelecek.
const quests = [
  { title: '3 kez çalış', state: 'claimed' as const, reward: 5 },
  { title: 'Bir savaşa katıl', state: 'ready' as const, reward: 10 },
  { title: 'Bir kanuna oy ver', state: 'open' as const, reward: 5 },
];

export default function AnaUs() {
  return (
    <Screen section="index" title="Ana üs" subtitle="İstanbul · Türkiye">
      <View style={styles.cols}>
        <Panel style={{ width: 210 }}>
          <Text style={styles.name}>Nusret</Text>
          <Text style={styles.muted}>Seviye 47 · Yeni Ufuk</Text>
          <ProgressBar value={0.72} color={colors.xp} height={10} />
          <Text style={styles.muted}>3.420 / 4.750 XP</Text>
          <View style={styles.perk}>
            <Text style={styles.bold}>Güç → 88 · 01:24:10</Text>
            <ProgressBar value={0.62} color={colors.xp} height={6} />
          </View>
        </Panel>

        <Panel style={{ flex: 1 }}>
          <PanelTitle right={<Text style={{ color: colors.gold, fontWeight: '700' }}>3 / 5 tamam</Text>}>Günlük görevler</PanelTitle>
          <ProgressBar value={0.6} color={colors.gold} height={12} />
          {quests.map((q) => (
            <View key={q.title} style={[styles.quest, q.state === 'ready' && styles.questReady]}>
              <Text style={[styles.questText, q.state === 'claimed' && styles.done]}>{q.title}</Text>
              {q.state === 'ready' ? (
                <GameButton tone="gold" label={`Al +${q.reward} altın`} />
              ) : (
                <Text style={{ color: q.state === 'claimed' ? colors.muted : colors.gold, fontWeight: '700' }}>
                  {q.state === 'claimed' ? 'alındı' : `+${q.reward} altın`}
                </Text>
              )}
            </View>
          ))}
          <View style={{ flex: 1 }} />
          <GameButton label="Çalış · 10 enerji" />
        </Panel>

        <Panel style={{ width: 230 }}>
          <PanelTitle>Gündem</PanelTitle>
          <Link href="/savas" asChild>
            <Pressable style={[styles.news, { borderColor: colors.enemy }]}>
              <Text style={styles.bold}>İstanbul saldırı altında!</Text>
              <ProgressBar value={0.58} color={colors.friend} />
            </Pressable>
          </Link>
          <Link href="/siyaset" asChild>
            <Pressable style={[styles.news, { borderColor: colors.gold }]}>
              <Text style={styles.bold}>Seçime 1 gün kaldı</Text>
            </Pressable>
          </Link>
        </Panel>
      </View>
    </Screen>
  );
}

const styles = StyleSheet.create({
  cols: { flex: 1, flexDirection: 'row', gap: 10 },
  name: { color: colors.text, fontSize: 18, fontWeight: '800' },
  muted: { color: colors.muted, fontSize: 12 },
  bold: { color: colors.text, fontSize: 13, fontWeight: '700' },
  perk: { marginTop: 'auto', gap: 4, padding: 8, borderRadius: 12, backgroundColor: colors.panelAlt },
  quest: {
    minHeight: 44,
    borderRadius: 12,
    backgroundColor: colors.panelAlt,
    paddingHorizontal: 10,
    flexDirection: 'row',
    alignItems: 'center',
    justifyContent: 'space-between',
  },
  questReady: { borderWidth: 1, borderColor: colors.friend },
  questText: { color: colors.text, fontSize: 13, fontWeight: '600' },
  done: { color: colors.muted, textDecorationLine: 'line-through' },
  news: { gap: 6, padding: 10, borderRadius: 12, borderWidth: 1, backgroundColor: colors.panelAlt },
});
