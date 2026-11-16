import { useEffect, useRef, useState, useSyncExternalStore } from 'react';
import { Animated, Easing, Modal, Pressable, StyleSheet, Text, View } from 'react-native';

import { t } from '@/i18n';
import { colors } from '@/theme';

// ── Sayan sayı: değer değişince eski değerden yeniye ~0,7 sn'de sayarak gider.
// İlk çizimde sayma olmaz; yalnız ekran açıkken gelen değişiklik sayılır.
export function useCountUp(value: number, duration = 700) {
  const [shown, setShown] = useState(value);
  const from = useRef(value);
  const shownRef = useRef(value);
  useEffect(() => {
    const start = shownRef.current;
    if (start === value) return;
    from.current = start;
    const t0 = Date.now();
    let raf = 0;
    const tick = () => {
      const k = Math.min(1, (Date.now() - t0) / duration);
      const eased = 1 - (1 - k) ** 3;
      const v = k >= 1 ? value : from.current + (value - from.current) * eased;
      shownRef.current = v;
      setShown(v);
      if (k < 1) raf = requestAnimationFrame(tick);
    };
    raf = requestAnimationFrame(tick);
    return () => cancelAnimationFrame(raf);
  }, [value, duration]);
  return shown;
}

// ── Değişim yazısı: bakiye artınca "+25.000" yukarı uçup kaybolur (azalınca kırmızı, daha sönük).
type Delta = { id: number; amount: number };
export function FloatingDelta({ value, format, color }: { value: number; format: (n: number) => string; color: string }) {
  const prev = useRef(value);
  const [items, setItems] = useState<Delta[]>([]);
  useEffect(() => {
    const d = value - prev.current;
    prev.current = value;
    if (Math.abs(d) < 1e-9) return;
    const id = Date.now() + Math.random();
    setItems((xs) => [...xs.slice(-2), { id, amount: d }]);
  }, [value]);
  return (
    <View pointerEvents="none" style={styles.deltaLayer}>
      {items.map((it) => (
        <DeltaText
          key={it.id}
          text={`${it.amount > 0 ? '+' : '−'}${format(Math.abs(it.amount))}`}
          color={it.amount > 0 ? color : colors.enemy}
          strong={it.amount > 0}
          onDone={() => setItems((xs) => xs.filter((x) => x.id !== it.id))}
        />
      ))}
    </View>
  );
}

function DeltaText({ text, color, strong, onDone }: { text: string; color: string; strong: boolean; onDone: () => void }) {
  const a = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    Animated.timing(a, { toValue: 1, duration: strong ? 1400 : 1000, easing: Easing.out(Easing.cubic), useNativeDriver: true }).start(onDone);
  }, [a, strong, onDone]);
  const translateY = a.interpolate({ inputRange: [0, 1], outputRange: [6, 34] });
  const opacity = a.interpolate({ inputRange: [0, 0.15, 0.7, 1], outputRange: [0, 1, 1, 0] });
  const scale = a.interpolate({ inputRange: [0, 0.2, 1], outputRange: [0.7, strong ? 1.15 : 1, 1] });
  return (
    <Animated.Text style={[styles.delta, { color, opacity, transform: [{ translateY }, { scale }] }, !strong && { fontSize: 12 }]}>
      {text}
    </Animated.Text>
  );
}

// ── Patlama: ortadan dışarı saçılan simgeler (sandık, seviye atlama)
export function Burst({ icons = ['🪙', '✨', '⭐'], count = 16, radius = 150, size = 26 }: { icons?: string[]; count?: number; radius?: number; size?: number }) {
  const a = useRef(new Animated.Value(0)).current;
  const parts = useRef(
    Array.from({ length: count }, (_, i) => {
      const ang = (i / count) * Math.PI * 2 + Math.random() * 0.4;
      const r = radius * (0.6 + Math.random() * 0.5);
      return { dx: Math.cos(ang) * r, dy: Math.sin(ang) * r - 20, icon: icons[i % icons.length], rot: Math.random() * 360 };
    }),
  ).current;
  useEffect(() => {
    Animated.timing(a, { toValue: 1, duration: 1100, easing: Easing.out(Easing.quad), useNativeDriver: true }).start();
  }, [a]);
  const opacity = a.interpolate({ inputRange: [0, 0.1, 0.75, 1], outputRange: [0, 1, 1, 0] });
  return (
    <View pointerEvents="none" style={StyleSheet.absoluteFill}>
      <View style={styles.burstCenter}>
        {parts.map((p, i) => (
          <Animated.Text
            key={i}
            style={{
              position: 'absolute',
              fontSize: size,
              opacity,
              transform: [
                { translateX: a.interpolate({ inputRange: [0, 1], outputRange: [0, p.dx] }) },
                { translateY: a.interpolate({ inputRange: [0, 1], outputRange: [0, p.dy] }) },
                { rotate: a.interpolate({ inputRange: [0, 1], outputRange: ['0deg', `${p.rot}deg`] }) },
                { scale: a.interpolate({ inputRange: [0, 0.3, 1], outputRange: [0.3, 1.2, 0.9] }) },
              ],
            }}>
            {p.icon}
          </Animated.Text>
        ))}
      </View>
    </View>
  );
}

// ── Seviye atlama kutlaması: tam ekran, kendiliğinden kapanır (dokununca hemen kapanır)
let levelShown: number | null = null;
const levelListeners = new Set<() => void>();
export function celebrateLevel(level: number) {
  levelShown = level;
  levelListeners.forEach((l) => l());
}
function useCelebratedLevel() {
  return useSyncExternalStore(
    (l) => {
      levelListeners.add(l);
      return () => levelListeners.delete(l);
    },
    () => levelShown,
    () => levelShown,
  );
}

export function LevelUpOverlay() {
  const level = useCelebratedLevel();
  const a = useRef(new Animated.Value(0)).current;
  useEffect(() => {
    if (level === null) return;
    a.setValue(0);
    Animated.spring(a, { toValue: 1, friction: 5, tension: 80, useNativeDriver: true }).start();
    const id = setTimeout(close, 2800);
    return () => clearTimeout(id);
  }, [level, a]);
  function close() {
    levelShown = null;
    levelListeners.forEach((l) => l());
  }
  if (level === null) return null;
  const scale = a.interpolate({ inputRange: [0, 1], outputRange: [0.4, 1] });
  return (
    <Modal visible transparent animationType="fade" supportedOrientations={['landscape', 'portrait']} onRequestClose={close}>
      <Pressable accessibilityRole="button" accessibilityLabel={t('Kapat')} onPress={close} style={styles.levelBackdrop}>
        <Burst key={level} icons={['⭐', '✨', '🎉', '🏅']} count={22} radius={260} size={30} />
        <Animated.View style={{ alignItems: 'center', transform: [{ scale }], opacity: a }}>
          <Text style={styles.levelKicker}>{t('SEVİYE ATLADIN!')}</Text>
          <Text style={styles.levelNum}>{level}</Text>
          <Text style={styles.levelSub}>{t('Tebrikler, böyle devam!')}</Text>
        </Animated.View>
      </Pressable>
    </Modal>
  );
}

const styles = StyleSheet.create({
  deltaLayer: { position: 'absolute', top: '100%', left: 0, right: 0, alignItems: 'center' },
  delta: { position: 'absolute', fontSize: 15, fontWeight: '900', textShadowColor: 'rgba(0,0,0,0.6)', textShadowRadius: 4 },
  burstCenter: { flex: 1, alignItems: 'center', justifyContent: 'center' },
  levelBackdrop: { flex: 1, backgroundColor: 'rgba(5,4,15,0.82)', alignItems: 'center', justifyContent: 'center' },
  levelKicker: { color: colors.gold, fontSize: 22, fontWeight: '900', letterSpacing: 3 },
  levelNum: { color: colors.text, fontSize: 120, fontWeight: '900', lineHeight: 130, textShadowColor: colors.xp, textShadowRadius: 24 },
  levelSub: { color: colors.muted, fontSize: 15, fontWeight: '700' },
});
