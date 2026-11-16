import AsyncStorage from '@react-native-async-storage/async-storage';
import { Slot, usePathname, type ErrorBoundaryProps } from 'expo-router';
import * as ScreenOrientation from 'expo-screen-orientation';
import * as SplashScreen from 'expo-splash-screen';
import * as Updates from 'expo-updates';
import { StatusBar } from 'expo-status-bar';
import { useEffect, useState } from 'react';
import { ActivityIndicator, Platform, Pressable, StyleSheet, Text, useWindowDimensions, View } from 'react-native';
import { GestureHandlerRootView } from 'react-native-gesture-handler';
import { SafeAreaProvider, SafeAreaView } from 'react-native-safe-area-context';

import { LevelUpOverlay } from '@/components/Effects';
import { Rail } from '@/components/Rail';
import { WebAlertHost } from '@/components/WebAlert';
import { Announcements } from '@/features/Announcements';
import { AwayReport } from '@/features/AwayReport';
import { Coach } from '@/features/Coach';
import { DailyCalendar } from '@/features/DailyCalendar';
import { CreateCharacterScreen } from '@/features/CreateCharacterScreen';
import { LoginScreen } from '@/features/LoginScreen';
import { SetPasswordScreen } from '@/features/SetPasswordScreen';
import { GameProvider, useGame } from '@/game/GameProvider';
import { t, translateError, useLang } from '@/i18n';
import { installErrorReporter, reportError, setErrorScreen } from '@/lib/errorReporter';
import { openFromNotification, registerPush, useLastNotificationResponse } from '@/lib/push';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

SplashScreen.preventAutoHideAsync();
installErrorReporter();

// Oturum yoksa giriş, karakter yoksa vatan seçimi, ikisi de varsa oyun.
// Bu kurulumun kalıcı kimliği (çoklu hesap tespiti için oturum kaydına eklenir).
async function installId() {
  const key = 'sv.install_id';
  let id = await AsyncStorage.getItem(key);
  if (!id) {
    id = Array.from({ length: 32 }, () => Math.floor(Math.random() * 16).toString(16)).join('');
    await AsyncStorage.setItem(key, id);
  }
  return id;
}

function Gate() {
  const { ready, session, player, needsPassword, blocked, signOut } = useGame();
  const playerId = player?.id;
  const pathname = usePathname();
  useEffect(() => {
    setErrorScreen(pathname);
  }, [pathname]);

  useEffect(() => {
    if (ready) SplashScreen.hideAsync();
  }, [ready]);

  // Oyuncu girince oturum kaydı (IP sunucuda özetlenir)
  useEffect(() => {
    if (!playerId) return;
    installId().then((id) => supabase.rpc('record_session', { p_install: id }));
    // Telefon bildirimleri: izin yalnız ilk girişte bir kez sorulur, sonra Ayarlar'dan açılır
    AsyncStorage.getItem('sv.push_asked').then((asked) => {
      registerPush(!asked);
      if (!asked) AsyncStorage.setItem('sv.push_asked', '1');
    });
  }, [playerId]);

  // Bildirime dokunarak açıldıysa ilgili ekrana git
  const lastResponse = useLastNotificationResponse();
  useEffect(() => {
    if (playerId) openFromNotification(lastResponse);
  }, [playerId, lastResponse]);

  if (blocked) {
    return (
      <View style={[styles.root, styles.center, { gap: 12, padding: 24 }]}>
        <Text style={{ color: colors.enemy, fontSize: 20, fontWeight: '800' }}>{t('Hesabın askıya alındı')}</Text>
        <Text style={{ color: colors.muted, textAlign: 'center' }}>{translateError(blocked)}</Text>
        <Pressable accessibilityRole="button" onPress={signOut} style={{ minHeight: 44, justifyContent: 'center' }}>
          <Text style={{ color: colors.text, fontWeight: '800' }}>{t('Çıkış yap')}</Text>
        </Pressable>
      </View>
    );
  }

  if (!ready) {
    return (
      <View style={[styles.root, styles.center]}>
        <ActivityIndicator color={colors.friend} />
      </View>
    );
  }
  if (!session) return <LoginScreen />;
  if (needsPassword) return <SetPasswordScreen />;
  if (!player) return <CreateCharacterScreen />;
  return (
    <View style={styles.row}>
      <Rail />
      <View style={{ flex: 1 }}>
        <Slot />
        <Coach />
        <AwayReport />
        <Announcements />
        <DailyCalendar />
        <LevelUpOverlay />
      </View>
    </View>
  );
}

// Bir ekran çizilirken hata olursa oyun çökmek yerine bu ekranı gösterir ve hatayı bildirir.
export function ErrorBoundary({ error, retry }: ErrorBoundaryProps) {
  useEffect(() => {
    reportError(error, { boundary: true });
  }, [error]);
  return (
    <View style={[styles.root, styles.center, { gap: 12, padding: 24 }]}>
      <Text style={{ color: colors.text, fontSize: 20, fontWeight: '800' }}>{t('Bir şeyler ters gitti')}</Text>
      <Text style={{ color: colors.muted, textAlign: 'center' }}>{t('Hata ekibe otomatik bildirildi. Tekrar deneyebilirsin.')}</Text>
      <Pressable accessibilityRole="button" onPress={retry} style={styles.retry}>
        <Text style={{ color: '#062118', fontWeight: '900' }}>{t('Tekrar dene')}</Text>
      </Pressable>
    </View>
  );
}

// Açılışta yeni güncelleme varsa indirip hemen uygular; oyuncunun iki kez açıp kapatması gerekmez.
async function applyUpdateIfAvailable() {
  if (__DEV__ || !Updates.isEnabled) return;
  try {
    const check = await Updates.checkForUpdateAsync();
    if (check.isAvailable) {
      await Updates.fetchUpdateAsync();
      await Updates.reloadAsync();
    }
  } catch {
    // Ağ yoksa ya da sunucuya ulaşılamazsa mevcut sürümle devam edilir.
  }
}

// Web'de ekran yönü kilitlenemez: telefon dik tutulursa yan çevirme uyarısı gösterilir.
function RotateHint() {
  const { width, height } = useWindowDimensions();
  // Sayfa sunucuda ekran boyutu bilinmeden üretilir; uyarı ancak tarayıcıda açıldıktan sonra çizilir
  const [mounted, setMounted] = useState(false);
  useEffect(() => setMounted(true), []);
  if (Platform.OS !== 'web' || !mounted || height <= width || width > 900) return null;
  return (
    <View style={[StyleSheet.absoluteFill, styles.center, { backgroundColor: colors.bg, gap: 12, padding: 24, zIndex: 100 }]}>
      <Text style={{ fontSize: 56 }}>
        📱<Text style={{ color: colors.gold }}> ↻</Text>
      </Text>
      <Text style={{ color: colors.text, fontSize: 20, fontWeight: '800', textAlign: 'center' }}>{t('Telefonunu yan çevir')}</Text>
      <Text style={{ color: colors.muted, textAlign: 'center' }}>{t('Oyun yatay ekranda oynanır.')}</Text>
    </View>
  );
}

export default function RootLayout() {
  // Dil değişince oyun ağacı yeniden kurulur ve tüm metinler yeni dilde çizilir.
  const lang = useLang();
  useEffect(() => {
    applyUpdateIfAvailable();
    if (Platform.OS !== 'web') {
      ScreenOrientation.lockAsync(ScreenOrientation.OrientationLock.LANDSCAPE).catch(() => {});
    }
  }, []);

  return (
    <GestureHandlerRootView style={{ flex: 1 }}>
    <SafeAreaProvider>
      <StatusBar hidden />
      <SafeAreaView edges={['left', 'right']} style={styles.root}>
        <GameProvider>
          <Gate key={lang} />
        </GameProvider>
        <WebAlertHost />
        <RotateHint />
      </SafeAreaView>
    </SafeAreaProvider>
    </GestureHandlerRootView>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1, backgroundColor: colors.bg },
  center: { alignItems: 'center', justifyContent: 'center' },
  row: { flex: 1, flexDirection: 'row' },
  retry: { minHeight: 44, paddingHorizontal: 24, borderRadius: 12, backgroundColor: colors.friend, alignItems: 'center', justifyContent: 'center' },
});
