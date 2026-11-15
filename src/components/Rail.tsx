import Ionicons from '@expo/vector-icons/Ionicons';
import { router, usePathname } from 'expo-router';
import type { ComponentProps } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { t } from '@/i18n';
import { colors, sections, type SectionKey } from '@/theme';

type IconName = ComponentProps<typeof Ionicons>['name'];
type Href = '/' | '/harita' | '/statlar' | '/savas' | '/siyaset' | '/pazar';

const routes: { key: SectionKey; href: Href; icon: IconName }[] = [
  { key: 'index', href: '/', icon: 'home' },
  { key: 'harita', href: '/harita', icon: 'map' },
  { key: 'statlar', href: '/statlar', icon: 'star' },
  { key: 'savas', href: '/savas', icon: 'flame' },
  { key: 'siyaset', href: '/siyaset', icon: 'business' },
  { key: 'pazar', href: '/pazar', icon: 'construct' },
];

export function activeSection(pathname: string): SectionKey | null {
  if (pathname === '/') return 'index';
  const hit = routes.find((r) => r.href !== '/' && pathname.startsWith(r.href));
  return hit ? hit.key : null;
}

// Soldaki menü. Öğeler ekran yüksekliğine göre esner, böylece kısa ekranlarda da sığar.
// Not: expo-router'ın <Link asChild> sarmalayıcısı Pressable stillerini düşürdüğü için
// gezinme router.navigate ile yapılıyor.
export function Rail({ badges = {} }: { badges?: Partial<Record<SectionKey, number>> }) {
  const pathname = usePathname();
  const current = activeSection(pathname);
  return (
    <View style={styles.rail}>
      <View style={styles.logo}>
        <Ionicons name="shield-checkmark" size={22} color={colors.gold} />
      </View>
      {routes.map((r) => {
        const s = sections[r.key];
        const active = current === r.key;
        const badge = badges[r.key];
        return (
          <Pressable
            key={r.key}
            accessibilityRole="tab"
            accessibilityState={{ selected: active }}
            accessibilityLabel={badge ? `${t(s.label)}, ${badge}` : t(s.label)}
            onPress={() => router.navigate(r.href)}
            style={({ pressed }) => [
              styles.item,
              active ? [styles.itemActive, { borderColor: s.color }] : null,
              pressed && !active ? styles.itemPressed : null,
            ]}>
            <Ionicons name={r.icon} size={22} color={active ? s.color : s.color} style={{ opacity: active ? 1 : 0.85 }} />
            <Text numberOfLines={1} style={[styles.label, { color: active ? s.color : colors.faint }]}>
              {t(s.label)}
            </Text>
            {badge ? (
              <View style={[styles.badge, { backgroundColor: s.color }]}>
                <Text style={styles.badgeText}>{badge}</Text>
              </View>
            ) : null}
          </Pressable>
        );
      })}
    </View>
  );
}

const ITEM_W = 72;

const styles = StyleSheet.create({
  rail: {
    width: ITEM_W + 12,
    backgroundColor: colors.bg,
    paddingLeft: 8,
    paddingVertical: 6,
    gap: 4,
    alignItems: 'flex-end',
  },
  logo: { width: ITEM_W, height: 34, alignItems: 'center', justifyContent: 'center' },
  item: {
    width: ITEM_W,
    flex: 1,
    minHeight: 44,
    maxHeight: 60,
    marginRight: 4,
    borderRadius: 12,
    borderWidth: 2,
    borderColor: 'transparent',
    alignItems: 'center',
    justifyContent: 'center',
    gap: 3,
  },
  itemPressed: { backgroundColor: colors.panel },
  // Seçili öğe içerik alanına bağlanır: aynı zemin, sağ kenar açık ve içerik kenarının üstüne taşar.
  itemActive: {
    width: ITEM_W + 6,
    marginRight: -2,
    backgroundColor: colors.stage,
    borderRightWidth: 0,
    borderTopRightRadius: 0,
    borderBottomRightRadius: 0,
    zIndex: 2,
  },
  label: { fontSize: 10.5, fontWeight: '700', letterSpacing: 0.3 },
  badge: {
    position: 'absolute',
    top: 3,
    right: 6,
    minWidth: 18,
    height: 18,
    borderRadius: 9,
    paddingHorizontal: 4,
    alignItems: 'center',
    justifyContent: 'center',
  },
  badgeText: { color: '#160B33', fontSize: 11, fontWeight: '800' },
});
