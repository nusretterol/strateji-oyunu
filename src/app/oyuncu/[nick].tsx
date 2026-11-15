import { router, useLocalSearchParams } from 'expo-router';
import { useEffect, useState } from 'react';
import { ActivityIndicator, Pressable, StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Panel, PanelTitle } from '@/components/ui';
import { formatGold } from '@/game/format';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

type Profile = {
  nickname: string;
  level: number;
  strength: number;
  education: number;
  endurance: number;
  created_at: string;
  residence: string;
  location: string;
  state: { name: string; color: string; is_president: boolean } | null;
  party: { name: string; color: string; is_leader: boolean } | null;
  deputy: boolean;
  army: { name: string; is_commander: boolean } | null;
  war_damage: number;
  factories: number;
  workplace: string | null;
  is_me: boolean;
};

// Bir oyuncunun herkese açık profili (bakiye ve enerji gösterilmez).
export default function OyuncuProfili() {
  const { nick } = useLocalSearchParams<{ nick: string }>();
  const [p, setP] = useState<Profile | null | undefined>(undefined);

  useEffect(() => {
    if (!nick) return;
    supabase.rpc('player_profile', { p_nickname: nick }).then(({ data }) => setP((data as Profile | null) ?? null));
  }, [nick]);

  return (
    <Screen section="sohbet" title={nick ?? 'Oyuncu'} subtitle="Oyuncu profili">
      {p === undefined ? (
        <ActivityIndicator color={colors.money} />
      ) : p === null ? (
        <Panel>
          <Text style={styles.muted}>Oyuncu bulunamadı.</Text>
        </Panel>
      ) : (
        <View style={styles.cols}>
          <Panel style={{ width: 240 }}>
            <Text style={styles.title}>{p.nickname}</Text>
            <Text style={styles.muted}>
              Seviye {p.level} · {new Date(p.created_at).toLocaleDateString('tr-TR')} tarihinden beri
            </Text>
            <View style={styles.stats}>
              <Stat label="Güç" value={p.strength} />
              <Stat label="Eğitim" value={p.education} />
              <Stat label="Dayanık." value={p.endurance} />
            </View>
            <Row label="Toplam savaş hasarı" value={formatGold(p.war_damage)} color={colors.enemy} />
            <Row label="Fabrika" value={String(p.factories)} />
            {p.workplace ? <Row label="İşyeri" value={p.workplace} /> : null}
          </Panel>
          <Panel style={{ flex: 1 }}>
            <PanelTitle>Siyaset ve ordu</PanelTitle>
            <Row label="İkamet" value={p.residence} />
            <Row label="Bulunduğu il" value={p.location} />
            <Row
              label="Devlet"
              value={p.state ? `${p.state.name}${p.state.is_president ? ' · Başkan' : ''}` : 'Devletsiz'}
              color={p.state?.color}
            />
            <Row
              label="Parti"
              value={p.party ? `${p.party.name}${p.party.is_leader ? ' · Genel başkan' : ''}${p.deputy ? ' · Milletvekili' : ''}` : 'Partisiz'}
              color={p.party?.color}
            />
            <Row label="Ordu" value={p.army ? `${p.army.name}${p.army.is_commander ? ' · Komutan' : ''}` : 'Yok'} />
            <Pressable accessibilityRole="button" onPress={() => router.back()} style={{ minHeight: 44, justifyContent: 'center' }}>
              <Text style={{ color: colors.money, fontWeight: '800' }}>‹ Geri</Text>
            </Pressable>
          </Panel>
        </View>
      )}
    </Screen>
  );
}

function Stat({ label, value }: { label: string; value: number }) {
  return (
    <View style={styles.stat}>
      <Text style={styles.small}>{label}</Text>
      <Text style={styles.statValue}>{value}</Text>
    </View>
  );
}

function Row({ label, value, color }: { label: string; value: string; color?: string }) {
  return (
    <View style={styles.row}>
      <Text style={styles.muted}>{label}</Text>
      <Text style={[styles.bold, color ? { color } : null]} numberOfLines={1}>
        {value}
      </Text>
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  title: { color: colors.text, fontSize: 20, fontWeight: '800' },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700', flexShrink: 1, textAlign: 'right' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.muted, fontSize: 10.5, fontWeight: '600' },
  stats: { flexDirection: 'row', gap: 6 },
  stat: { flex: 1, backgroundColor: colors.panelAlt, borderRadius: 10, paddingVertical: 6, alignItems: 'center' },
  statValue: { color: colors.text, fontSize: 18, fontWeight: '800' },
  row: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', gap: 10, minHeight: 28 },
});
