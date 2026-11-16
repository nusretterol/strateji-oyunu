import { useSyncExternalStore } from 'react';
import { Alert, Modal, Platform, Pressable, StyleSheet, Text, View, type AlertButton } from 'react-native';

import { t } from '@/i18n';
import { colors, radius } from '@/theme';

// Web sürümü: React Native'in Alert'i tarayıcıda hiçbir şey göstermez. Orada Alert.alert çağrıları
// oyunun kendi penceresine yönlendirilir; telefonda hiçbir şey değişmez.
type Pending = { title: string; message?: string; buttons: AlertButton[] };
let current: Pending | null = null;
const listeners = new Set<() => void>();
function set(p: Pending | null) {
  current = p;
  listeners.forEach((l) => l());
}

if (Platform.OS === 'web') {
  Alert.alert = (title: string, message?: string, buttons?: AlertButton[]) => {
    set({ title, message, buttons: buttons?.length ? buttons : [{ text: t('Tamam') }] });
  };
}

export function WebAlertHost() {
  const p = useSyncExternalStore(
    (l) => {
      listeners.add(l);
      return () => listeners.delete(l);
    },
    () => current,
    () => null,
  );
  if (Platform.OS !== 'web' || !p) return null;
  const cancel = p.buttons.find((b) => b.style === 'cancel');
  function press(b: AlertButton) {
    set(null);
    b.onPress?.();
  }
  return (
    <Modal visible transparent animationType="fade" onRequestClose={() => (cancel ? press(cancel) : set(null))}>
      <View style={styles.backdrop}>
        <View style={styles.sheet} accessibilityRole="alert">
          <Text style={styles.title}>{p.title}</Text>
          {p.message ? <Text style={styles.message}>{p.message}</Text> : null}
          <View style={styles.buttons}>
            {p.buttons.map((b, i) => (
              <Pressable
                key={i}
                accessibilityRole="button"
                onPress={() => press(b)}
                style={({ pressed }) => [
                  styles.button,
                  b.style === 'cancel' && styles.cancel,
                  b.style === 'destructive' && styles.destructive,
                  pressed && { opacity: 0.75 },
                ]}>
                <Text style={[styles.buttonText, b.style === 'cancel' && { color: colors.muted }]}>{b.text ?? t('Tamam')}</Text>
              </Pressable>
            ))}
          </View>
        </View>
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  backdrop: { flex: 1, backgroundColor: 'rgba(5,4,15,0.78)', alignItems: 'center', justifyContent: 'center', padding: 16 },
  sheet: { width: 440, maxWidth: '100%', backgroundColor: colors.panel, borderRadius: radius.lg, padding: 18, gap: 10, borderWidth: 1, borderColor: colors.line },
  title: { color: colors.text, fontSize: 18, fontWeight: '800' },
  message: { color: colors.muted, fontSize: 14 },
  buttons: { flexDirection: 'row', flexWrap: 'wrap', justifyContent: 'flex-end', gap: 8, marginTop: 6 },
  button: { minHeight: 44, paddingHorizontal: 16, borderRadius: 12, backgroundColor: colors.friend, alignItems: 'center', justifyContent: 'center' },
  cancel: { backgroundColor: colors.panelAlt },
  destructive: { backgroundColor: colors.enemy },
  buttonText: { color: '#062118', fontWeight: '800', fontSize: 14 },
});
