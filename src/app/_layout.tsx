import { Slot } from 'expo-router';
import * as ScreenOrientation from 'expo-screen-orientation';
import * as SplashScreen from 'expo-splash-screen';
import * as Updates from 'expo-updates';
import { StatusBar } from 'expo-status-bar';
import { useEffect } from 'react';
import { ActivityIndicator, Platform, StyleSheet, View } from 'react-native';
import { GestureHandlerRootView } from 'react-native-gesture-handler';
import { SafeAreaProvider, SafeAreaView } from 'react-native-safe-area-context';

import { Rail } from '@/components/Rail';
import { CreateCharacterScreen } from '@/features/CreateCharacterScreen';
import { LoginScreen } from '@/features/LoginScreen';
import { SetPasswordScreen } from '@/features/SetPasswordScreen';
import { GameProvider, useGame } from '@/game/GameProvider';
import { colors } from '@/theme';

SplashScreen.preventAutoHideAsync();

// Oturum yoksa giriş, karakter yoksa vatan seçimi, ikisi de varsa oyun.
function Gate() {
  const { ready, session, player, needsPassword } = useGame();

  useEffect(() => {
    if (ready) SplashScreen.hideAsync();
  }, [ready]);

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
      <Rail badges={{ savas: 2, siyaset: 3 }} />
      <View style={{ flex: 1 }}>
        <Slot />
      </View>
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

export default function RootLayout() {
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
          <Gate />
        </GameProvider>
      </SafeAreaView>
    </SafeAreaProvider>
    </GestureHandlerRootView>
  );
}

const styles = StyleSheet.create({
  root: { flex: 1, backgroundColor: colors.bg },
  center: { alignItems: 'center', justifyContent: 'center' },
  row: { flex: 1, flexDirection: 'row' },
});
