import Constants from 'expo-constants';
import * as Updates from 'expo-updates';
import { Platform } from 'react-native';

import { supabase } from '@/lib/supabase';

// Uygulamada yakalanmayan hataları sunucuya bildirir; yönetim panelinde gruplu görünür.
// Oyuncu giriş yapmamışsa sunucu kaydı yok sayar. Aynı hata dakikada bir kez gönderilir.

let currentScreen = '/';
const lastSent = new Map<string, number>();

export function setErrorScreen(path: string) {
  currentScreen = path;
}

export function reportError(error: unknown, extra: Record<string, unknown> = {}) {
  try {
    const e = error instanceof Error ? error : new Error(typeof error === 'string' ? error : JSON.stringify(error));
    const message = `${e.name}: ${e.message}`.slice(0, 500);
    const now = Date.now();
    if ((lastSent.get(message) ?? 0) > now - 60_000) return;
    lastSent.set(message, now);
    void supabase.rpc('log_client_error', {
      p_message: message,
      p_stack: (e.stack ?? '').slice(0, 4000),
      p_context: {
        screen: currentScreen,
        platform: Platform.OS,
        os: String(Platform.Version),
        version: Constants.expoConfig?.version ?? null,
        update: Updates.updateId ?? 'gömülü',
        ...extra,
      },
    });
  } catch {
    // Hata bildirirken hata çıkarsa oyunu etkilemesin
  }
}

let installed = false;

// Global hata yakalayıcı: önce bildirir, sonra React Native'in kendi davranışına bırakır.
export function installErrorReporter() {
  if (installed) return;
  installed = true;
  const g = globalThis as unknown as {
    ErrorUtils?: { getGlobalHandler: () => (e: unknown, fatal?: boolean) => void; setGlobalHandler: (h: (e: unknown, fatal?: boolean) => void) => void };
  };
  const utils = g.ErrorUtils;
  if (!utils) return;
  const previous = utils.getGlobalHandler();
  utils.setGlobalHandler((e, fatal) => {
    reportError(e, { fatal: !!fatal });
    previous(e, fatal);
  });
}
