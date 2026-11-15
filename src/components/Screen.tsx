import type { ReactNode } from 'react';
import { ScrollView, StyleSheet, View } from 'react-native';

import { TopBar } from '@/components/TopBar';
import { useWallet } from '@/game/useWallet';
import { colors, sections, type SectionKey } from '@/theme';

// Bir bölümün içerik alanı: bölüm renginde sol kenar, üst çubuk ve içerik.
// scroll=false: içerik kendi hareketini yönetir (ör. kaydırılıp yakınlaştırılan harita).
export function Screen({
  section,
  title,
  subtitle,
  children,
  scroll = true,
}: {
  section: SectionKey | 'magaza' | 'sohbet' | 'yonetim';
  title: string;
  subtitle: string;
  children: ReactNode;
  scroll?: boolean;
}) {
  const accent = section === 'magaza' ? colors.gold : section === 'sohbet' ? colors.money : section === 'yonetim' ? colors.enemy : sections[section].color;
  const wallet = useWallet();
  return (
    <View style={[styles.stage, { borderLeftColor: accent }]}>
      <TopBar title={title} subtitle={subtitle} accent={accent} wallet={wallet} />
      {scroll ? (
        <ScrollView contentContainerStyle={styles.content} style={{ flex: 1 }}>
          {children}
        </ScrollView>
      ) : (
        <View style={[styles.content, { flex: 1 }]}>{children}</View>
      )}
    </View>
  );
}

const styles = StyleSheet.create({
  stage: {
    flex: 1,
    backgroundColor: colors.stage,
    borderLeftWidth: 2,
    borderTopLeftRadius: 16,
    borderBottomLeftRadius: 16,
  },
  content: { padding: 10, gap: 10, flexGrow: 1 },
});
