import { withMoney } from '@/components/Money';
import type { ReactNode } from 'react';
import { ActivityIndicator, Pressable, StyleSheet, Text, View, type StyleProp, type ViewStyle } from 'react-native';

import { t } from '@/i18n';

import { playSound } from '@/lib/sound';
import { colors, radius, touch } from '@/theme';

type Tone = 'friend' | 'enemy' | 'gold' | 'xp';
const toneColors: Record<Tone, { bg: string; shadow: string; fg: string }> = {
  friend: { bg: colors.friend, shadow: colors.friendDark, fg: '#062118' },
  enemy: { bg: colors.enemy, shadow: colors.enemyDark, fg: '#FFFFFF' },
  gold: { bg: colors.gold, shadow: colors.goldDark, fg: '#2A1C00' },
  xp: { bg: colors.xp, shadow: colors.xpDark, fg: '#160B33' },
};

// Basılınca aşağı inen "kabarık" buton: oyunun ana etkileşim hissi.
export function GameButton({
  label,
  onPress,
  tone = 'friend',
  disabled,
  style,
}: {
  label: string;
  onPress?: () => void;
  tone?: Tone;
  disabled?: boolean;
  style?: ViewStyle;
}) {
  const t = toneColors[tone];
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityState={{ disabled }}
      disabled={disabled}
      onPress={() => {
        playSound('tap');
        onPress?.();
      }}
      style={({ pressed }) => [
        styles.button,
        {
          backgroundColor: disabled ? colors.panelAlt : t.bg,
          borderBottomColor: disabled ? colors.line : t.shadow,
          borderBottomWidth: pressed ? 1 : 4,
          transform: [{ translateY: pressed ? 3 : 0 }],
        },
        style,
      ]}>
      <Text style={[styles.buttonText, { color: disabled ? colors.muted : t.fg }]}>{withMoney(label, 15)}</Text>
    </Pressable>
  );
}

export function Panel({ children, style }: { children: ReactNode; style?: StyleProp<ViewStyle> }) {
  return <View style={[styles.panel, style]}>{children}</View>;
}

export function PanelTitle({ children, right }: { children: ReactNode; right?: ReactNode }) {
  return (
    <View style={styles.titleRow}>
      <Text style={styles.title}>{children}</Text>
      {right}
    </View>
  );
}

export function ProgressBar({ value, color, height = 8 }: { value: number; color: string; height?: number }) {
  const pct = Math.max(0, Math.min(1, value));
  return (
    <View
      accessibilityRole="progressbar"
      accessibilityValue={{ min: 0, max: 100, now: Math.round(pct * 100) }}
      style={{ height, borderRadius: height / 2, backgroundColor: colors.line, overflow: 'hidden' }}>
      <View style={{ width: `${pct * 100}%`, height, borderRadius: height / 2, backgroundColor: color }} />
    </View>
  );
}

const styles = StyleSheet.create({
  button: {
    minHeight: touch,
    borderRadius: 12,
    paddingHorizontal: 14,
    alignItems: 'center',
    justifyContent: 'center',
  },
  buttonText: { fontSize: 15, fontWeight: '800' },
  panel: { backgroundColor: colors.panel, borderRadius: radius.md, padding: 12, gap: 8 },
  titleRow: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' },
  title: { color: colors.text, fontSize: 14, fontWeight: '800' },
});

// Veri gelene kadar dönen gösterge; yükleme başarısız olursa "Tekrar dene" düğmesi.
export function Loading({ failed, onRetry, color }: { failed: boolean; onRetry: () => void; color: string }) {
  if (!failed) return <ActivityIndicator color={color} style={{ marginTop: 30 }} />;
  return (
    <View style={{ alignItems: 'center', gap: 10, marginTop: 30 }}>
      <Text style={{ color: colors.muted, textAlign: 'center' }}>{t('Bilgiler yüklenemedi. Bağlantını kontrol edip tekrar dene.')}</Text>
      <GameButton label={t('Tekrar dene')} onPress={onRetry} style={{ minWidth: 160 }} />
    </View>
  );
}
