import { useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { StyleSheet, Text, View } from 'react-native';

import { formatDuration, useNow } from '@/game/useNow';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

type GameEvent = { id: number; kind: 'xp' | 'wage' | 'damage'; multiplier: number; title: string; starts_at: string; ends_at: string; active: boolean };

const kindText: Record<GameEvent['kind'], string> = {
  xp: 'Kazandığın XP ×{m}',
  wage: 'Fabrika maaşın ×{m}',
  damage: 'Savaş hasarın ×{m}',
};

// Ana sayfada süren ya da yaklaşan etkinlikler (çift XP, maaş, savaş haftası)
export function EventBanner() {
  const now = useNow();
  const [events, setEvents] = useState<GameEvent[]>([]);
  useFocusEffect(
    useCallback(() => {
      supabase.rpc('active_events').then(({ data }) => setEvents((data as GameEvent[] | null) ?? []));
    }, []),
  );
  const visible = events.filter((e) => new Date(e.ends_at).getTime() > now);
  if (visible.length === 0) return null;
  return (
    <View style={{ gap: 6 }}>
      {visible.map((e) => {
        const started = new Date(e.starts_at).getTime() <= now;
        return (
          <View key={e.id} style={[styles.banner, !started && { borderColor: colors.line, backgroundColor: colors.panel }]}>
            <Text style={styles.icon}>🎉</Text>
            <View style={{ flex: 1 }}>
              <Text style={[styles.title, !started && { color: colors.text }]}>{t(kindText[e.kind], { m: Number(e.multiplier) })}</Text>
              <Text style={styles.sub}>
                {started
                  ? t('Etkinlik sürüyor · bitimine {t}', { t: formatDuration(new Date(e.ends_at).getTime() - now) })
                  : t('Yakında · başlamasına {t}', { t: formatDuration(new Date(e.starts_at).getTime() - now) })}
              </Text>
            </View>
          </View>
        );
      })}
    </View>
  );
}

const styles = StyleSheet.create({
  banner: { flexDirection: 'row', alignItems: 'center', gap: 10, paddingHorizontal: 12, paddingVertical: 8, borderRadius: radius.md, borderWidth: 1, borderColor: colors.gold, backgroundColor: colors.goldBg },
  icon: { fontSize: 20 },
  title: { color: colors.gold, fontSize: 14, fontWeight: '900' },
  sub: { color: colors.muted, fontSize: 11 },
});
