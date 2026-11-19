import { withMoney } from '@/components/Money';
import { useEffect } from 'react';
import { StyleSheet, Text, View } from 'react-native';
import Animated, { FadeInUp, FadeOutUp } from 'react-native-reanimated';

import { playSound, type SoundName } from '@/lib/sound';
import { colors } from '@/theme';

// sound verilmezse ödülde altın sesi, hatada uyarı sesi çalar
export type ToastMsg = { id: number; text: string; tone: 'reward' | 'error'; sound?: SoundName };

// Ödül ve hata bildirimi. Ödül anları oyuncuya hemen geri bildirim vermeli.
export function Toast({ msg, onDone }: { msg: ToastMsg | null; onDone: () => void }) {
  useEffect(() => {
    if (!msg) return;
    playSound(msg.sound ?? (msg.tone === 'reward' ? 'reward' : 'error'));
    const id = setTimeout(onDone, 2200);
    return () => clearTimeout(id);
  }, [msg, onDone]);
  if (!msg) return null;
  const reward = msg.tone === 'reward';
  return (
    <View pointerEvents="none" style={styles.layer}>
      <Animated.View
        key={msg.id}
        entering={FadeInUp}
        exiting={FadeOutUp}
        accessibilityLiveRegion="polite"
        style={[styles.toast, { backgroundColor: reward ? colors.gold : colors.enemy }]}>
        <Text style={[styles.text, { color: reward ? '#2A1C00' : '#FFFFFF' }]}>{withMoney(msg.text, 15)}</Text>
      </Animated.View>
    </View>
  );
}

const styles = StyleSheet.create({
  layer: { position: 'absolute', top: 60, left: 0, right: 0, alignItems: 'center', zIndex: 10 },
  toast: { paddingHorizontal: 18, paddingVertical: 10, borderRadius: 22 },
  text: { fontSize: 15, fontWeight: '800' },
});
