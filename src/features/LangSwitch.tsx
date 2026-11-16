import { Pressable, StyleSheet, Text, View } from 'react-native';

import { setLang, useLang } from '@/i18n';
import { colors } from '@/theme';

// Dil seçimi: Türkçe / English (seçim cihazda saklanır)
export function LangSwitch() {
  const lang = useLang();
  return (
    <View style={{ flexDirection: 'row', gap: 6 }} accessibilityRole="radiogroup">
      {(['tr', 'en'] as const).map((l) => (
        <Pressable
          key={l}
          accessibilityRole="radio"
          accessibilityState={{ selected: lang === l }}
          onPress={() => setLang(l)}
          style={[styles.lang, lang === l && { borderColor: colors.friend }]}>
          <Text style={{ color: lang === l ? colors.friend : colors.muted, fontWeight: '800', fontSize: 12 }}>{l === 'tr' ? 'Türkçe' : 'English'}</Text>
        </Pressable>
      ))}
    </View>
  );
}

const styles = StyleSheet.create({
  lang: { flex: 1, minHeight: 44, borderRadius: 10, borderWidth: 2, borderColor: colors.line, alignItems: 'center', justifyContent: 'center' },
});
