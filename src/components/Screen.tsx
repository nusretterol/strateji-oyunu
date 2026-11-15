import type { ReactNode } from 'react';
import { ScrollView, StyleSheet, View } from 'react-native';

import { TopBar } from '@/components/TopBar';
import { useWallet } from '@/game/useWallet';
import { colors, sections, type SectionKey } from '@/theme';

// Bir bölümün içerik alanı: bölüm renginde sol kenar, üst çubuk ve içerik.
export function Screen({ section, title, subtitle, children }: { section: SectionKey | 'magaza'; title: string; subtitle: string; children: ReactNode }) {
  const accent = section === 'magaza' ? colors.gold : sections[section].color;
  const wallet = useWallet();
  return (
    <View style={[styles.stage, { borderLeftColor: accent }]}>
      <TopBar title={title} subtitle={subtitle} accent={accent} wallet={wallet} />
      <ScrollView contentContainerStyle={styles.content} style={{ flex: 1 }}>
        {children}
      </ScrollView>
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
