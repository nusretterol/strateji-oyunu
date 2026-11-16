import { useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { ScrollView, StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { GameButton, Loading, ProgressBar } from '@/components/ui';
import { formatGold, formatGoldInt } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

type Ach = {
  key: string;
  title: string;
  description: string;
  icon: string;
  gold: number;
  threshold: number;
  progress: number;
  ready: boolean;
  claimed: boolean;
  owners: number;
};

// Başarımlar: eşik geçilince ödül alınır, rozet profilde görünür
export default function Basarimlar() {
  const { refresh } = useGame();
  const [list, setList] = useState<Ach[] | null>(null);
  const [failed, setFailed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);

  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('achievements_overview');
    setFailed(!!error);
    if (!error) setList((data as Ach[]) ?? []);
  }, []);
  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );

  async function claim(a: Ach) {
    setBusy(true);
    const { data, error } = await supabase.rpc('claim_achievement', { p_key: a.key });
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    setToast({ id: Date.now(), text: t('{i} {n} · +{g} altın', { i: a.icon, n: t(a.title), g: formatGoldInt(Number(data)) }), tone: 'reward' });
    await Promise.all([load(), refresh()]);
  }

  const claimed = list?.filter((a) => a.claimed).length ?? 0;
  const ready = list?.filter((a) => a.ready && !a.claimed) ?? [];
  // Önce alınabilecekler, sonra devam edenler, en son alınmışlar
  const sorted = list ? [...list].sort((a, b) => rank(a) - rank(b)) : [];

  return (
    <View style={{ flex: 1 }}>
      <Screen
        section="sohbet"
        title={t('Başarımlar')}
        subtitle={list ? t('{a}/{b} rozet · {r} ödül hazır', { a: claimed, b: list.length, r: ready.length }) : ''}
        scroll={false}>
        {!list ? (
          <Loading failed={failed} onRetry={load} color={colors.gold} />
        ) : (
          <ScrollView contentContainerStyle={styles.grid}>
            {sorted.map((a) => (
              <View key={a.key} style={[styles.card, a.ready && !a.claimed && { borderColor: colors.gold }, a.claimed && { opacity: 0.75 }]}>
                <View style={styles.top}>
                  <Text style={[styles.icon, !a.ready && !a.claimed && { opacity: 0.35 }]}>{a.icon}</Text>
                  <View style={{ flex: 1 }}>
                    <Text style={styles.title} numberOfLines={1}>
                      {t(a.title)}
                    </Text>
                    <Text style={styles.desc} numberOfLines={2}>
                      {t(a.description)}
                    </Text>
                  </View>
                </View>
                {a.claimed ? (
                  <Text style={[styles.small, { color: colors.friend, fontWeight: '800' }]}>✓ {t('Kazanıldı')}</Text>
                ) : a.ready ? (
                  <GameButton tone="gold" label={t('Ödülü al · +{g} altın', { g: formatGoldInt(a.gold) })} onPress={() => claim(a)} disabled={busy} />
                ) : (
                  <>
                    <ProgressBar value={a.threshold > 0 ? a.progress / a.threshold : 0} color={colors.xp} height={6} />
                    <Text style={styles.small}>
                      {formatGoldInt(a.progress)} / {formatGoldInt(a.threshold)} · +{formatGoldInt(a.gold)} {t('altın')}
                    </Text>
                  </>
                )}
                <Text style={styles.tiny}>{t('{n} oyuncuda var', { n: a.owners })}</Text>
              </View>
            ))}
          </ScrollView>
        )}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

function rank(a: Ach) {
  if (a.ready && !a.claimed) return 0;
  if (!a.claimed) return 1 - a.progress / Math.max(1, a.threshold);
  return 2;
}

const styles = StyleSheet.create({
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: 8, paddingBottom: 16 },
  card: { width: 230, gap: 6, padding: 10, borderRadius: radius.md, borderWidth: 2, borderColor: colors.line, backgroundColor: colors.panel },
  top: { flexDirection: 'row', gap: 8, alignItems: 'center' },
  icon: { fontSize: 26 },
  title: { color: colors.text, fontWeight: '900', fontSize: 14 },
  desc: { color: colors.muted, fontSize: 11.5 },
  small: { color: colors.muted, fontSize: 11 },
  tiny: { color: colors.faint, fontSize: 10 },
});
