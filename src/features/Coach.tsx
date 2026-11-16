import AsyncStorage from '@react-native-async-storage/async-storage';
import { router, usePathname, type Href } from 'expo-router';
import { useCallback, useEffect, useRef, useState, useSyncExternalStore } from 'react';
import { Animated, Easing, Modal, Pressable, StyleSheet, Text, View } from 'react-native';

import { GameButton } from '@/components/ui';
import { formatGold, formatGoldInt } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius, touch } from '@/theme';

type Step = { step: number; title: string; hint: string; gold: number; route: string; done: boolean; claimed: boolean };

const WELCOME_KEY = 'coach_welcome_seen_v1';

// Hoş geldin ekranı açık mı (giriş takvimi bunun kapanmasını bekler)
let welcomeOpen = false;
const welcomeListeners = new Set<() => void>();
export function useWelcomeVisible() {
  return useSyncExternalStore(
    (l) => {
      welcomeListeners.add(l);
      return () => welcomeListeners.delete(l);
    },
    () => welcomeOpen,
    () => welcomeOpen,
  );
}

// Yeni oyuncu rehberi: her ekranın köşesinde sıradaki adımı gösterir, oraya götürür, bitince ödülü verdirir.
export function Coach() {
  const { player, refresh } = useGame();
  const pathname = usePathname();
  const [steps, setSteps] = useState<Step[] | null>(null);
  const [mini, setMini] = useState(false);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const [welcome, setWelcome] = useState(false);
  const pulse = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    welcomeOpen = welcome;
    welcomeListeners.forEach((l) => l());
  }, [welcome]);

  // Oyuncunun durumu değişince (çalıştı, vurdu, gitti…) adımları yeniden sor
  const key = player ? `${player.xp}|${player.level}|${player.money}|${player.gold}|${player.region_id}|${player.factory_id}|${player.energy}` : '';
  const load = useCallback(async () => {
    const { data } = await supabase.rpc('quests_overview');
    const tut = (data as { tutorial?: Step[] } | null)?.tutorial;
    if (tut) setSteps(tut);
  }, []);
  useEffect(() => {
    if (player) load();
  }, [key, pathname, load, player]);

  const current = steps?.find((s) => !s.claimed) ?? null;
  const doneCount = steps?.filter((s) => s.claimed).length ?? 0;

  // İlk açılışta hoş geldin ekranı (rehberin ilk adımı henüz alınmamışsa)
  useEffect(() => {
    if (!steps || doneCount > 0) return;
    AsyncStorage.getItem(WELCOME_KEY)
      .then((v) => {
        if (!v) setWelcome(true);
      })
      .catch(() => {});
  }, [steps, doneCount]);

  // Bitmiş adım: ödül düğmesi nabız gibi atar
  const ready = !!current?.done;
  useEffect(() => {
    if (!ready) {
      pulse.stopAnimation();
      pulse.setValue(0);
      return;
    }
    const loop = Animated.loop(
      Animated.sequence([
        Animated.timing(pulse, { toValue: 1, duration: 650, easing: Easing.out(Easing.quad), useNativeDriver: true }),
        Animated.timing(pulse, { toValue: 0, duration: 650, easing: Easing.in(Easing.quad), useNativeDriver: true }),
      ]),
    );
    loop.start();
    return () => loop.stop();
  }, [ready, pulse]);

  if (!player || !steps || !current) return null;

  // 2. adım: işi olmayan oyuncu önce bir fabrikaya girmeli
  const needsJob = current.step === 2 && !player.factory_id;
  const route = needsJob ? '/pazar' : current.route;
  const hint = needsJob ? t('Önce Ekonomi ekranında bir fabrikada işe gir, sonra Ana üste "Çalış" de.') : t(current.hint);
  const here = pathname === route;
  // Diğer ekranlarda (ör. harita) içeriği kapatmasın: yalnız ana üste ve adımın yapıldığı ekranda görünür
  if (pathname !== '/' && !here) return null;

  async function claim() {
    if (!current) return;
    setBusy(true);
    const { data, error } = await supabase.rpc('claim_tutorial', { p_step: current.step });
    setBusy(false);
    if (error) {
      setMsg(errorText(error));
      return;
    }
    setMsg(t('Rehber · +{g} altın', { g: formatGoldInt(Number(data)) }));
    setTimeout(() => setMsg(null), 2500);
    await Promise.all([load(), refresh()]);
  }

  function closeWelcome() {
    setWelcome(false);
    AsyncStorage.setItem(WELCOME_KEY, '1').catch(() => {});
  }

  const scale = pulse.interpolate({ inputRange: [0, 1], outputRange: [1, 1.06] });

  return (
    <>
      {mini ? (
        <Pressable accessibilityRole="button" accessibilityLabel={t('Rehberi aç')} onPress={() => setMini(false)} style={[styles.pill, ready && { borderColor: colors.gold }]}>
          <Text style={[styles.pillText, ready && { color: colors.gold }]}>
            ★ {t('Rehber {a}/{b}', { a: doneCount, b: steps.length })}
            {ready ? ` · ${t('ödül hazır')}` : ''}
          </Text>
        </Pressable>
      ) : (
        <View style={[styles.card, ready && { borderColor: colors.gold }]} pointerEvents="box-none">
          <View style={styles.head}>
            <Text style={styles.kicker}>{t('REHBER · ADIM {a}/{b}', { a: current.step, b: steps.length })}</Text>
            <Pressable accessibilityRole="button" accessibilityLabel={t('Rehberi küçült')} onPress={() => setMini(true)} hitSlop={10} style={styles.close}>
              <Text style={styles.closeText}>–</Text>
            </Pressable>
          </View>
          <View style={styles.dots}>
            {steps.map((s) => (
              <View key={s.step} style={[styles.dot, s.claimed && { backgroundColor: colors.friend }, s.step === current.step && { backgroundColor: colors.gold }]} />
            ))}
          </View>
          <Text style={styles.title}>{t(current.title)}</Text>
          <Text style={styles.hint}>{msg ?? (ready ? t('Tamamladın! Ödülünü al.') : here ? `👉 ${hint}` : hint)}</Text>
          {ready ? (
            <Animated.View style={{ transform: [{ scale }] }}>
              <GameButton tone="gold" label={t('Ödülü al · +{g} altın', { g: formatGoldInt(current.gold) })} onPress={claim} disabled={busy} />
            </Animated.View>
          ) : !here ? (
            <GameButton tone="xp" label={t('Oraya git ›')} onPress={() => router.navigate(route as Href)} />
          ) : (
            <Text style={[styles.small, { color: colors.friend }]}>{t('Doğru yerdesin. Adımı tamamlayınca ödül burada çıkar.')}</Text>
          )}
        </View>
      )}

      <Modal visible={welcome} transparent animationType="fade" supportedOrientations={['landscape', 'portrait']} onRequestClose={closeWelcome}>
        <View style={styles.backdrop}>
          <View style={styles.welcome}>
            <Text style={styles.kicker}>{t('HOŞ GELDİN, {n}', { n: player.nickname.toLocaleUpperCase('tr-TR') })}</Text>
            <Text style={styles.wTitle}>{t('Kendi devletini kur, haritayı fethet.')}</Text>
            <View style={styles.wCols}>
              <WelcomeCard icon="⚒" color={colors.money} title={t('Çalış')} text={t('Fabrikada çalış, para ve kaynak kazan. Enerjin kendiliğinden dolar.')} />
              <WelcomeCard icon="★" color={colors.xp} title={t('Güçlen')} text={t('Statlarını eğit. Güç arttıkça savaşta daha çok hasar verirsin.')} />
              <WelcomeCard icon="⚔" color={colors.enemy} title={t('Savaş ve yönet')} text={t('Cepheye vur, partine katıl, seçim kazan, kanun çıkar.')} />
            </View>
            <Text style={styles.small}>{t('Sağ alttaki rehber seni adım adım götürecek. Her adımda altın kazanırsın.')}</Text>
            <GameButton label={t('Başlayalım ›')} onPress={closeWelcome} style={{ alignSelf: 'center', minWidth: 220 }} />
          </View>
        </View>
      </Modal>
    </>
  );
}

function WelcomeCard({ icon, color, title, text }: { icon: string; color: string; title: string; text: string }) {
  return (
    <View style={[styles.wCard, { borderColor: color }]}>
      <Text style={[styles.wIcon, { color }]}>{icon}</Text>
      <Text style={[styles.title, { color }]}>{title}</Text>
      <Text style={styles.hint}>{text}</Text>
    </View>
  );
}

const styles = StyleSheet.create({
  card: {
    position: 'absolute',
    right: 12,
    bottom: 12,
    width: 300,
    gap: 6,
    padding: 12,
    borderRadius: radius.lg,
    borderWidth: 2,
    borderColor: colors.xp,
    backgroundColor: colors.panel,
    shadowColor: '#000',
    shadowOpacity: 0.4,
    shadowRadius: 12,
    shadowOffset: { width: 0, height: 4 },
    elevation: 10,
  },
  head: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between' },
  kicker: { color: colors.xp, fontWeight: '900', fontSize: 10.5, letterSpacing: 1.2 },
  close: { width: 32, height: 24, alignItems: 'center', justifyContent: 'center' },
  closeText: { color: colors.muted, fontSize: 20, fontWeight: '900', lineHeight: 22 },
  dots: { flexDirection: 'row', gap: 4 },
  dot: { flex: 1, height: 4, borderRadius: 2, backgroundColor: colors.line },
  title: { color: colors.text, fontWeight: '900', fontSize: 15 },
  hint: { color: colors.muted, fontSize: 12.5, lineHeight: 17 },
  small: { color: colors.faint, fontSize: 11.5 },
  pill: {
    position: 'absolute',
    right: 12,
    bottom: 12,
    minHeight: touch,
    paddingHorizontal: 14,
    borderRadius: 22,
    borderWidth: 2,
    borderColor: colors.xp,
    backgroundColor: colors.panel,
    justifyContent: 'center',
    elevation: 10,
  },
  pillText: { color: colors.xp, fontWeight: '900', fontSize: 13 },
  backdrop: { flex: 1, backgroundColor: 'rgba(8,6,20,0.85)', alignItems: 'center', justifyContent: 'center', padding: 16 },
  welcome: { width: 640, maxWidth: '100%', gap: 12, padding: 18, borderRadius: radius.lg, backgroundColor: colors.stage, borderWidth: 1, borderColor: colors.line },
  wTitle: { color: colors.text, fontWeight: '900', fontSize: 22 },
  wCols: { flexDirection: 'row', gap: 10 },
  wCard: { flex: 1, gap: 4, padding: 12, borderRadius: radius.md, borderWidth: 2, backgroundColor: colors.panelAlt },
  wIcon: { fontSize: 24, fontWeight: '900' },
});
