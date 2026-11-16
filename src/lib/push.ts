import Constants from 'expo-constants';
import * as Device from 'expo-device';
import * as Notifications from 'expo-notifications';
import { router, type Href } from 'expo-router';
import { Platform } from 'react-native';

import { getLang, t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { playSound } from '@/lib/sound';

// Telefon bildirimleri: sunucu önemli olaylarda (saldırı, oylama, özel mesaj…) Expo üzerinden bildirim yollar.
// Oyun açıkken telefon bildirimi gösterilmez; zil sesi çalar ve oyun içi zil zaten güncellenir.
if (Platform.OS !== 'web') {
  Notifications.setNotificationHandler({
    handleNotification: async () => {
      playSound('ding');
      return { shouldShowBanner: false, shouldShowList: false, shouldPlaySound: false, shouldSetBadge: false };
    },
  });
}

let currentToken: string | null = null;

export type PushStatus = 'on' | 'denied' | 'unavailable';

async function ensureChannel() {
  if (Platform.OS !== 'android') return;
  await Notifications.setNotificationChannelAsync('oyun', {
    name: t('Oyun bildirimleri'),
    importance: Notifications.AndroidImportance.HIGH,
    vibrationPattern: [0, 200, 120, 200],
    lightColor: '#F2B53A',
  });
}

// İzin ister (gerekirse) ve cihazı sunucuya kaydeder. askIfNeeded=false ise izin penceresi açılmaz.
export async function registerPush(askIfNeeded: boolean): Promise<PushStatus> {
  if (Platform.OS === 'web' || !Device.isDevice) return 'unavailable';
  try {
    await ensureChannel();
    let { status, canAskAgain } = await Notifications.getPermissionsAsync();
    if (status !== 'granted' && askIfNeeded && canAskAgain) {
      ({ status } = await Notifications.requestPermissionsAsync());
    }
    if (status !== 'granted') return 'denied';
    const projectId = Constants.expoConfig?.extra?.eas?.projectId ?? Constants.easConfig?.projectId;
    const token = (await Notifications.getExpoPushTokenAsync({ projectId })).data;
    const { error } = await supabase.rpc('register_push_token', { p_token: token, p_lang: getLang() });
    if (error) return 'unavailable';
    currentToken = token;
    return 'on';
  } catch {
    // Telefon bildirim servisine ulaşılamadı (ör. Google Play hizmetleri yok)
    return 'unavailable';
  }
}

// Çıkış yapılırken bu telefon artık o hesabın bildirimlerini almaz
export async function unregisterPush() {
  if (!currentToken) return;
  const token = currentToken;
  currentToken = null;
  await supabase.rpc('unregister_push_token', { p_token: token });
}

export async function canAskPushAgain() {
  try {
    return (await Notifications.getPermissionsAsync()).canAskAgain;
  } catch {
    return false;
  }
}

// Bildirime dokununca ilgili ekran açılır
export function openFromNotification(response: Notifications.NotificationResponse | null | undefined) {
  if (!response || response.actionIdentifier !== Notifications.DEFAULT_ACTION_IDENTIFIER) return;
  const route = response.notification.request.content.data?.route;
  if (typeof route === 'string' && route.startsWith('/')) {
    router.push(route as Href);
  }
  Notifications.clearLastNotificationResponse();
}

// Son dokunulan bildirim (web'de telefon bildirimi yok, hep null)
export const useLastNotificationResponse: () => Notifications.NotificationResponse | null | undefined =
  Platform.OS === 'web' ? () => null : Notifications.useLastNotificationResponse;
