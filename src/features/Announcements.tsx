import { useCallback, useEffect, useState, useSyncExternalStore } from 'react';
import { AppState, Modal, ScrollView, StyleSheet, Text, View } from 'react-native';

import { GameButton } from '@/components/ui';
import { useAwayVisible } from '@/features/AwayReport';
import { timeAgo } from '@/features/Headlines';
import { useGame } from '@/game/GameProvider';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

export type Announcement = { id: number; title: string; body: string; at: string };

// Duyuru penceresi açık mı (giriş takvimi bunun kapanmasını bekler)
let newsVisible = false;
const newsListeners = new Set<() => void>();
function setNewsVisible(v: boolean) {
  if (newsVisible === v) return;
  newsVisible = v;
  newsListeners.forEach((l) => l());
}
export function useAnnouncementsVisible() {
  return useSyncExternalStore(
    (l) => {
      newsListeners.add(l);
      return () => newsListeners.delete(l);
    },
    () => newsVisible,
    () => newsVisible,
  );
}

// Açılışta okunmamış duyurular ve güncelleme notları. "Sen yokken" penceresi kapanınca açılır.
export function Announcements() {
  const { player } = useGame();
  const awayOpen = useAwayVisible();
  const [items, setItems] = useState<Announcement[]>([]);
  const playerId = player?.id;

  const load = useCallback(async () => {
    const { data } = await supabase.rpc('unseen_announcements');
    if (Array.isArray(data)) setItems(data as Announcement[]);
  }, []);

  useEffect(() => {
    if (!playerId) return;
    load();
    const sub = AppState.addEventListener('change', (s) => {
      if (s === 'active') load();
    });
    return () => sub.remove();
  }, [playerId, load]);

  async function close() {
    const newest = items[0]?.id;
    setItems([]);
    if (newest) await supabase.rpc('mark_announcements_seen', { p_id: newest });
  }

  const open = items.length > 0;
  useEffect(() => {
    setNewsVisible(open);
  }, [open]);

  if (!open || awayOpen) return null;
  return (
    <Modal visible transparent animationType="fade" supportedOrientations={['landscape', 'portrait']} onRequestClose={close}>
      <View style={styles.backdrop}>
        <View style={styles.sheet}>
          <Text style={styles.kicker}>📣 {t('DUYURULAR')}</Text>
          <ScrollView style={{ flexGrow: 0 }} contentContainerStyle={{ gap: 10 }}>
            {items.map((a) => (
              <View key={a.id} style={styles.item}>
                <View style={styles.row}>
                  <Text style={styles.title}>{a.title}</Text>
                  <Text style={styles.time}>{timeAgo(a.at)}</Text>
                </View>
                <Text style={styles.body}>{a.body}</Text>
              </View>
            ))}
          </ScrollView>
          <GameButton label={t('Tamam')} onPress={close} />
        </View>
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  backdrop: { flex: 1, backgroundColor: 'rgba(5,3,20,0.72)', alignItems: 'center', justifyContent: 'center', padding: 20 },
  sheet: { width: '100%', maxWidth: 560, maxHeight: '90%', backgroundColor: colors.panel, borderRadius: radius.lg, padding: 16, gap: 12, borderWidth: 1, borderColor: colors.gold },
  kicker: { color: colors.gold, fontSize: 12, fontWeight: '900', letterSpacing: 0.6 },
  item: { backgroundColor: colors.panelAlt, borderRadius: radius.sm, padding: 12, gap: 4 },
  row: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'baseline', gap: 8 },
  title: { color: colors.text, fontSize: 16, fontWeight: '800', flex: 1 },
  time: { color: colors.faint, fontSize: 11 },
  body: { color: colors.muted, fontSize: 14, lineHeight: 20 },
});
