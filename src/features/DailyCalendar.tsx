import { withMoney } from '@/components/Money';
import { useCallback, useEffect, useState, useSyncExternalStore } from 'react';
import { AppState, Modal, ScrollView, StyleSheet, Text, View } from 'react-native';

import { Burst } from '@/components/Effects';
import { GameButton } from '@/components/ui';
import { useAnnouncementsVisible } from '@/features/Announcements';
import { useAwayVisible } from '@/features/AwayReport';
import { useWelcomeVisible } from '@/features/Coach';
import { formatAmount, formatGold, formatGoldInt, formatMoney } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import { t } from '@/i18n';
import { playSound } from '@/lib/sound';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

type Reward = { day: number; money: number; gold: number; premium_days: number; chest: boolean };
type Calendar = { claimed_today: boolean; day: number; claimed_days: number; streak: number; rewards: Reward[] };

// Takvim penceresini başka ekranlardan (ör. günlük görevler) açmak için
let openRequested = false;
const claimedListeners = new Set<() => void>();
const openListeners = new Set<() => void>();
export function openDailyCalendar() {
  openRequested = true;
  openListeners.forEach((l) => l());
}
// Ödül alınınca görev panelinin yenilenmesi için
export function onDailyClaimed(l: () => void) {
  claimedListeners.add(l);
  return () => {
    claimedListeners.delete(l);
  };
}
function useOpenRequested() {
  return useSyncExternalStore(
    (l) => {
      openListeners.add(l);
      return () => openListeners.delete(l);
    },
    () => openRequested,
    () => openRequested,
  );
}

// 30 günlük giriş takvimi: oyuna girişte bugünün ödülü alınmadıysa kendiliğinden açılır.
// Gün atlanırsa takvim sıfırlanmaz; 7, 14, 21 ve 30. gün sandık.
export function DailyCalendar() {
  const { player, refresh } = useGame();
  const awayOpen = useAwayVisible();
  const newsOpen = useAnnouncementsVisible();
  const welcomeOpen = useWelcomeVisible();
  const requested = useOpenRequested();
  const [cal, setCal] = useState<Calendar | null>(null);
  const [autoOpen, setAutoOpen] = useState(false);
  const [busy, setBusy] = useState(false);
  const [result, setResult] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  // Ödül alınınca ortadan saçılan altınlar (sandıkta daha büyük patlama)
  const [burst, setBurst] = useState<{ id: number; chest: boolean } | null>(null);
  const playerId = player?.id;

  const load = useCallback(async (auto: boolean) => {
    const { data } = await supabase.rpc('daily_calendar');
    if (!data) return;
    const c = data as Calendar;
    setCal(c);
    if (auto && !c.claimed_today) setAutoOpen(true);
  }, []);

  useEffect(() => {
    if (!playerId) return;
    load(true);
    // Uygulama gece açık kalıp ertesi gün öne gelirse yeni günün ödülü yine gösterilir
    const sub = AppState.addEventListener('change', (s) => {
      if (s === 'active') load(true);
    });
    return () => sub.remove();
  }, [playerId, load]);

  useEffect(() => {
    if (requested) load(false);
  }, [requested, load]);

  function close() {
    openRequested = false;
    openListeners.forEach((l) => l());
    setAutoOpen(false);
    setResult(null);
    setError(null);
    setBurst(null);
  }

  async function claim() {
    setBusy(true);
    setError(null);
    const { data, error: err } = await supabase.rpc('claim_daily_reward');
    setBusy(false);
    if (err) {
      setError(errorText(err));
      return;
    }
    const r = data as { day: number; money: number; gold: number; premium_days: number; chest: boolean };
    playSound(r.chest ? 'levelup' : 'reward');
    setBurst({ id: Date.now(), chest: r.chest });
    const parts = [`+${formatMoney(r.money)}`, `+${formatGoldInt(r.gold)} ${t('altın')}`];
    if (r.premium_days > 0) parts.push(t('+{d} gün premium', { d: r.premium_days }));
    setResult(t('{n}. gün ödülü alındı', { n: r.day }) + ' · ' + parts.join(' · '));
    claimedListeners.forEach((l) => l());
    await Promise.all([load(false), refresh()]);
  }

  const visible = !!cal && (autoOpen || requested) && !awayOpen && !newsOpen && !welcomeOpen;
  if (!visible || !cal) return null;
  const today = cal.rewards.find((r) => r.day === cal.day);

  return (
    <Modal visible transparent animationType="fade" supportedOrientations={['landscape', 'portrait']} onRequestClose={close}>
      <View style={styles.backdrop}>
        <View style={styles.sheet}>
          <View style={styles.head}>
            <View style={{ flex: 1 }}>
              <Text style={styles.kicker}>{t('GÜNLÜK ÖDÜL')}</Text>
              <Text style={styles.title}>{t('Her gün gir, ödülün büyüsün')}</Text>
            </View>
            <View style={styles.pill}>
              <Text style={styles.pillText}>{t('Takvim: {n}. gün / 30', { n: cal.day })}</Text>
            </View>
          </View>
          <ScrollView style={{ flexGrow: 0 }} contentContainerStyle={styles.grid}>
            {cal.rewards.map((r) => {
              const done = r.day <= cal.claimed_days;
              const isToday = r.day === cal.day && !cal.claimed_today;
              return (
                <View
                  key={r.day}
                  accessibilityLabel={t('{n}. gün', { n: r.day })}
                  style={[
                    styles.cell,
                    r.chest && styles.chestCell,
                    done && styles.doneCell,
                    isToday && styles.todayCell,
                  ]}>
                  <Text style={styles.dayNum}>{r.day}</Text>
                  <Text style={styles.icon}>{done ? '✅' : r.chest ? '🎁' : '🪙'}</Text>
                  <Text style={[styles.amount, r.chest && { color: colors.gold }]} numberOfLines={1}>
                    {formatGoldInt(r.gold)} {t('altın')}
                  </Text>
                  <Text style={styles.sub} numberOfLines={1}>
                    {r.premium_days > 0 ? t('+{d} gün premium', { d: r.premium_days }) : withMoney(formatMoney(r.money), 12)}
                  </Text>
                </View>
              );
            })}
          </ScrollView>
          <Text style={styles.note}>
            {t('Gün atlarsan takvim sıfırlanmaz, kaldığın günden devam eder · 7, 14, 21 ve 30. gün sandık')}
          </Text>
          {result ? <Text style={[styles.note, { color: colors.gold, fontWeight: '800' }]}>{withMoney(result)}</Text> : null}
          {error ? <Text style={[styles.note, { color: colors.enemy }]}>{error}</Text> : null}
          <View style={{ flexDirection: 'row', gap: 10 }}>
            {!cal.claimed_today && today ? (
              <GameButton
                tone="gold"
                style={{ flex: 2 }}
                label={busy ? '…' : t('Al · +{g} altın · +{m} para', { g: formatGoldInt(today.gold), m: formatMoney(today.money) })}
                onPress={claim}
                disabled={busy}
              />
            ) : null}
            <GameButton tone={cal.claimed_today ? 'friend' : 'xp'} style={{ flex: 1 }} label={cal.claimed_today ? t('Tamam') : t('Sonra')} onPress={close} />
          </View>
          {burst ? (
            <Burst
              key={burst.id}
              icons={burst.chest ? ['🪙', '💰', '✨', '⭐', '🎁'] : ['🪙', '✨']}
              count={burst.chest ? 28 : 14}
              radius={burst.chest ? 320 : 180}
              size={burst.chest ? 32 : 24}
            />
          ) : null}
        </View>
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  backdrop: { flex: 1, backgroundColor: 'rgba(5,4,15,0.78)', alignItems: 'center', justifyContent: 'center', padding: 16 },
  sheet: {
    width: '100%',
    maxWidth: 820,
    maxHeight: '100%',
    backgroundColor: colors.panel,
    borderRadius: radius.lg,
    borderWidth: 2,
    borderColor: colors.gold,
    padding: 16,
    gap: 10,
  },
  head: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  kicker: { color: colors.gold, fontSize: 12, fontWeight: '900', letterSpacing: 2 },
  title: { color: colors.text, fontSize: 22, fontWeight: '900' },
  pill: { backgroundColor: colors.panelAlt, borderRadius: 999, paddingHorizontal: 14, paddingVertical: 8 },
  pillText: { color: colors.gold, fontWeight: '800', fontSize: 13 },
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  cell: {
    width: '9.3%',
    minWidth: 62,
    minHeight: 64,
    borderRadius: 10,
    backgroundColor: colors.panelAlt,
    borderWidth: 1,
    borderColor: colors.line,
    padding: 4,
    alignItems: 'center',
    justifyContent: 'center',
  },
  chestCell: { borderColor: colors.gold, backgroundColor: '#3A2C10' },
  doneCell: { backgroundColor: '#123A2F', borderColor: colors.friend },
  todayCell: { borderColor: colors.gold, borderWidth: 3 },
  dayNum: { position: 'absolute', top: 2, left: 5, color: colors.muted, fontSize: 10, fontWeight: '800' },
  icon: { fontSize: 18 },
  amount: { color: colors.text, fontSize: 11, fontWeight: '800' },
  sub: { color: colors.faint, fontSize: 9.5, fontWeight: '700' },
  note: { color: colors.muted, fontSize: 12 },
});
