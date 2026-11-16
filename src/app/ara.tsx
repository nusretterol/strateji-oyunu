import { router } from 'expo-router';
import { useEffect, useRef, useState } from 'react';
import { ActivityIndicator, Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Panel, PanelTitle } from '@/components/ui';
import { t, trName } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

type Results = {
  players: { nickname: string; level: number; state: string | null }[];
  parties: { id: number; name: string; color: string; state: string | null; members: number }[];
  states: { id: number; name: string; color: string; regions: number }[];
  papers: { id: number; name: string; subscribers: number; owner: string }[];
};

// Oyuncu, parti, devlet ve gazete araması (yazdıkça)
export default function Ara() {
  const [q, setQ] = useState('');
  const [res, setRes] = useState<Results | null>(null);
  const [busy, setBusy] = useState(false);
  const seq = useRef(0);

  useEffect(() => {
    const query = q.trim();
    if (query.length < 2) {
      seq.current++;
      setRes(null);
      setBusy(false);
      return;
    }
    const n = ++seq.current;
    setBusy(true);
    const timer = setTimeout(async () => {
      const { data } = await supabase.rpc('search_all', { p_q: query });
      if (n !== seq.current) return;
      setBusy(false);
      setRes((data as Results | null) ?? null);
    }, 300);
    return () => clearTimeout(timer);
  }, [q]);

  const empty = res && res.players.length + res.parties.length + res.states.length + res.papers.length === 0;

  return (
    <Screen section="sohbet" title={t('Ara')} subtitle={t('Oyuncu, parti, devlet ya da gazete')}>
      <View style={styles.searchRow}>
        <TextInput
          accessibilityLabel={t('Ara')}
          value={q}
          onChangeText={setQ}
          placeholder={t('En az 2 harf yaz…')}
          placeholderTextColor={colors.faint}
          autoFocus
          autoCapitalize="none"
          returnKeyType="search"
          style={styles.input}
        />
        {busy ? <ActivityIndicator color={colors.money} /> : null}
      </View>

      {empty ? (
        <Panel>
          <Text style={styles.muted}>{t('Sonuç bulunamadı.')}</Text>
        </Panel>
      ) : null}

      {res && !empty ? (
        <View style={styles.cols}>
          <View style={{ flex: 1, gap: 10 }}>
            {res.players.length ? (
              <Panel>
                <PanelTitle>{t('Oyuncular')}</PanelTitle>
                {res.players.map((p) => (
                  <Row
                    key={p.nickname}
                    title={p.nickname}
                    sub={`${t('Sv {l}', { l: p.level })}${p.state ? ` · ${trName(p.state)}` : ''}`}
                    onPress={() => router.navigate({ pathname: '/oyuncu/[nick]', params: { nick: p.nickname } })}
                  />
                ))}
              </Panel>
            ) : null}
            {res.papers.length ? (
              <Panel>
                <PanelTitle>{t('Gazeteler')}</PanelTitle>
                {res.papers.map((p) => (
                  <Row
                    key={p.id}
                    title={`📰 ${p.name}`}
                    sub={`${p.owner} · ${t('{s} abone', { s: p.subscribers })}`}
                    onPress={() => router.navigate({ pathname: '/gazete', params: { paper: String(p.id) } })}
                  />
                ))}
              </Panel>
            ) : null}
          </View>
          <View style={{ flex: 1, gap: 10 }}>
            {res.states.length ? (
              <Panel>
                <PanelTitle>{t('Devletler')}</PanelTitle>
                {res.states.map((s) => (
                  <Row
                    key={s.id}
                    dot={s.color}
                    title={trName(s.name)}
                    sub={t('{n} il', { n: s.regions })}
                    onPress={() => router.navigate({ pathname: '/devlet/[id]', params: { id: String(s.id) } })}
                  />
                ))}
              </Panel>
            ) : null}
            {res.parties.length ? (
              <Panel>
                <PanelTitle>{t('Partiler')}</PanelTitle>
                {res.parties.map((p) => (
                  <Row
                    key={p.id}
                    dot={p.color}
                    title={p.name}
                    sub={`${p.state ? trName(p.state) : ''} · ${t('{m} üye', { m: p.members })}`}
                    onPress={() => router.navigate({ pathname: '/parti/[id]', params: { id: String(p.id) } })}
                  />
                ))}
              </Panel>
            ) : null}
          </View>
        </View>
      ) : null}
    </Screen>
  );
}

function Row({ title, sub, dot, onPress }: { title: string; sub: string; dot?: string; onPress: () => void }) {
  return (
    <Pressable accessibilityRole="link" onPress={onPress} style={({ pressed }) => [styles.row, pressed && { backgroundColor: colors.panelAlt }]}>
      {dot ? <View style={[styles.dot, { backgroundColor: dot }]} /> : null}
      <Text style={[styles.bold, { flex: 1 }]} numberOfLines={1}>
        {title}
      </Text>
      <Text style={styles.small} numberOfLines={1}>
        {sub}
      </Text>
      <Text style={styles.small}>›</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  searchRow: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  cols: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  row: { minHeight: 44, flexDirection: 'row', alignItems: 'center', gap: 8, borderRadius: 8, paddingHorizontal: 6 },
  dot: { width: 12, height: 12, borderRadius: 6 },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  input: {
    flex: 1,
    minHeight: 44,
    borderRadius: 10,
    backgroundColor: colors.bg,
    borderWidth: 1,
    borderColor: colors.line,
    color: colors.text,
    paddingHorizontal: 12,
    fontSize: 14,
  },
});
