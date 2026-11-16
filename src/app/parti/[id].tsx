import { router, useFocusEffect, useLocalSearchParams } from 'expo-router';
import { useCallback, useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { GameButton, Loading, Panel, PanelTitle } from '@/components/ui';
import { errorText, useGame } from '@/game/GameProvider';
import { t, trName } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

type PartyProfile = {
  id: number;
  name: string;
  color: string;
  description: string | null;
  state: { id: number; name: string; color: string } | null;
  leader: string | null;
  seats: number;
  is_member: boolean;
  can_join: boolean;
  members: { nickname: string; level: number; leader: boolean; deputy: boolean }[];
};

// Parti profili: genel başkan, üyeler, meclisteki sandalyeler; aynı devletin vatandaşı katılabilir
export default function PartiProfili() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const { refresh } = useGame();
  const [p, setP] = useState<PartyProfile | null | undefined>(undefined);
  const [failed, setFailed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);

  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('party_profile', { p_party: Number(id) });
    setFailed(!!error);
    if (!error) setP((data as PartyProfile | null) ?? null);
  }, [id]);
  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );

  async function join() {
    if (!p) return;
    setBusy(true);
    const { error } = await supabase.rpc('join_party', { p_party: p.id });
    setBusy(false);
    setToast({ id: Date.now(), text: error ? errorText(error) : t('{n} partisine katıldın', { n: p.name }), tone: error ? 'error' : 'reward' });
    if (!error) await Promise.all([load(), refresh()]);
  }

  return (
    <View style={{ flex: 1 }}>
      <Screen section="siyaset" title={p ? p.name : t('Parti')} subtitle={p?.state ? trName(p.state.name) : ''}>
        {p === undefined ? (
          <Loading failed={failed} onRetry={load} color={colors.gold} />
        ) : p === null ? (
          <Panel>
            <Text style={styles.muted}>{t('Bu parti artık yok.')}</Text>
          </Panel>
        ) : (
          <View style={styles.cols}>
            <Panel style={{ width: 280, borderLeftWidth: 4, borderLeftColor: p.color }}>
              <Text style={styles.title}>{p.name}</Text>
              {p.description ? <Text style={styles.body}>{p.description}</Text> : null}
              {p.state ? (
                <Pressable accessibilityRole="link" onPress={() => router.navigate({ pathname: '/devlet/[id]', params: { id: String(p.state!.id) } })} style={styles.link}>
                  <Text style={{ color: colors.gold, fontWeight: '800' }}>{trName(p.state.name)} ›</Text>
                </Pressable>
              ) : null}
              <Text style={styles.muted}>
                {t('Genel başkan: {n}', { n: p.leader ?? '—' })} · {t('{m} üye · {s} sandalye', { m: p.members.length, s: p.seats })}
              </Text>
              {p.is_member ? (
                <Text style={[styles.small, { color: colors.friend }]}>{t('Bu partinin üyesisin.')}</Text>
              ) : p.can_join ? (
                <GameButton tone="gold" label={t('Partiye katıl')} onPress={join} disabled={busy} />
              ) : (
                <Text style={styles.small}>{t('Yalnızca bu devletin partisiz vatandaşları katılabilir.')}</Text>
              )}
            </Panel>
            <Panel style={{ flex: 1 }}>
              <PanelTitle right={<Text style={styles.small}>{p.members.length}</Text>}>{t('Üyeler')}</PanelTitle>
              {p.members.map((m) => (
                <Pressable
                  key={m.nickname}
                  accessibilityRole="link"
                  onPress={() => router.navigate({ pathname: '/oyuncu/[nick]', params: { nick: m.nickname } })}
                  style={styles.row}>
                  <Text style={[styles.bold, { flex: 1 }]} numberOfLines={1}>
                    {m.nickname}
                  </Text>
                  <Text style={[styles.small, (m.leader || m.deputy) && { color: colors.gold }]}>
                    {[m.leader ? t('Genel başkan') : null, m.deputy ? t('Milletvekili') : null, t('Sv {l}', { l: m.level })].filter(Boolean).join(' · ')}
                  </Text>
                </Pressable>
              ))}
            </Panel>
          </View>
        )}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  title: { color: colors.text, fontSize: 20, fontWeight: '900' },
  body: { color: colors.text, fontSize: 14 },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  link: { minHeight: 44, justifyContent: 'center' },
  row: { minHeight: 44, flexDirection: 'row', alignItems: 'center', gap: 8 },
});
