import { Link, usePathname } from 'expo-router';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { colors, sections, type SectionKey } from '@/theme';

const routes: { key: SectionKey; href: '/' | '/harita' | '/perkler' | '/savas' | '/siyaset' | '/pazar' }[] = [
  { key: 'index', href: '/' },
  { key: 'harita', href: '/harita' },
  { key: 'perkler', href: '/perkler' },
  { key: 'savas', href: '/savas' },
  { key: 'siyaset', href: '/siyaset' },
  { key: 'pazar', href: '/pazar' },
];

export function activeSection(pathname: string): SectionKey | null {
  if (pathname === '/') return 'index';
  const hit = routes.find((r) => r.href !== '/' && pathname.startsWith(r.href));
  return hit ? hit.key : null;
}

// Soldaki menü. Yatay tutuşta başparmakla kolay erişim için solda duruyor.
// Badge sayıları şimdilik sabit; Faz 1'de bildirim tablosundan gelecek.
export function Rail({ badges = {} }: { badges?: Partial<Record<SectionKey, number>> }) {
  const pathname = usePathname();
  const current = activeSection(pathname);
  return (
    <View style={styles.rail}>
      <View style={styles.logo}>
        <Text style={{ color: colors.gold, fontSize: 22, fontWeight: '900' }}>◆</Text>
      </View>
      {routes.map((r) => {
        const s = sections[r.key];
        const active = current === r.key;
        const badge = badges[r.key];
        return (
          <Link key={r.key} href={r.href} asChild>
            <Pressable
              accessibilityRole="link"
              accessibilityState={{ selected: active }}
              accessibilityLabel={badge ? `${s.label}, ${badge} yeni` : s.label}
              style={[
                styles.item,
                active && { ...styles.itemActive, borderColor: s.color },
              ]}>
              <View style={[styles.dot, { backgroundColor: s.color }]} />
              <Text style={[styles.label, { color: active ? s.color : colors.faint }]}>{s.label}</Text>
              {badge ? (
                <View style={[styles.badge, { backgroundColor: s.color }]}>
                  <Text style={styles.badgeText}>{badge}</Text>
                </View>
              ) : null}
            </Pressable>
          </Link>
        );
      })}
    </View>
  );
}

const styles = StyleSheet.create({
  rail: { width: 84, backgroundColor: colors.bg, paddingLeft: 8, paddingBottom: 8, gap: 4, alignItems: 'flex-end' },
  logo: { width: 76, height: 48, alignItems: 'center', justifyContent: 'center' },
  item: {
    width: 68,
    height: 56,
    marginRight: 8,
    borderRadius: 12,
    alignItems: 'center',
    justifyContent: 'center',
    gap: 6,
    borderWidth: 2,
    borderColor: 'transparent',
  },
  // Seçili öğe içerik alanıyla birleşir: aynı zemin, sağ kenarı açık.
  itemActive: {
    width: 78,
    marginRight: -2,
    backgroundColor: colors.stage,
    borderRightColor: colors.stage,
    borderTopRightRadius: 0,
    borderBottomRightRadius: 0,
    zIndex: 1,
  },
  dot: { width: 10, height: 10, borderRadius: 5 },
  label: { fontSize: 11.5, fontWeight: '700', letterSpacing: 0.5 },
  badge: {
    position: 'absolute',
    top: 4,
    right: 8,
    minWidth: 18,
    height: 18,
    borderRadius: 9,
    paddingHorizontal: 4,
    alignItems: 'center',
    justifyContent: 'center',
  },
  badgeText: { color: '#160B33', fontSize: 11, fontWeight: '800' },
});
