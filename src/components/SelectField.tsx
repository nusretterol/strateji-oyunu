import { useMemo, useState } from 'react';
import { FlatList, Modal, Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { t } from '@/i18n';
import { colors, radius, touch } from '@/theme';

export type SelectOption<K extends string | number> = { key: K; label: string; sub?: string; color?: string };

// Dokununca açılan liste: seçenekleri alt alta gösterir, çoksa arama kutusu açar.
export function SelectField<K extends string | number>({
  label,
  value,
  options,
  onChange,
  placeholder,
  accent = colors.gold,
  searchable,
}: {
  label: string;
  value: K | null;
  options: SelectOption<K>[];
  onChange: (k: K) => void;
  placeholder?: string;
  accent?: string;
  searchable?: boolean;
}) {
  const [open, setOpen] = useState(false);
  const [q, setQ] = useState('');
  const current = options.find((o) => o.key === value) ?? null;
  const search = searchable ?? options.length > 8;

  const list = useMemo(() => {
    const s = q.trim().toLocaleLowerCase('tr-TR');
    if (!s) return options;
    return options.filter((o) => o.label.toLocaleLowerCase('tr-TR').includes(s));
  }, [options, q]);

  function pick(k: K) {
    onChange(k);
    setOpen(false);
    setQ('');
  }

  return (
    <View style={{ gap: 4 }}>
      <Text style={styles.label}>{label}</Text>
      <Pressable
        accessibilityRole="button"
        accessibilityLabel={`${label}: ${current?.label ?? placeholder ?? t('Seç')}`}
        onPress={() => setOpen(true)}
        style={[styles.field, current && { borderColor: current.color ?? accent }]}>
        {current?.color ? <View style={[styles.dot, { backgroundColor: current.color }]} /> : null}
        <Text style={[styles.value, !current && { color: colors.faint }]} numberOfLines={1}>
          {current?.label ?? placeholder ?? t('Seç')}
        </Text>
        {current?.sub ? (
          <Text style={styles.sub} numberOfLines={1}>
            {current.sub}
          </Text>
        ) : null}
        <Text style={styles.caret}>▾</Text>
      </Pressable>

      <Modal visible={open} transparent animationType="fade" supportedOrientations={['landscape', 'portrait']} onRequestClose={() => setOpen(false)}>
        <Pressable accessibilityLabel={t('Kapat')} style={styles.backdrop} onPress={() => setOpen(false)}>
          <Pressable style={styles.sheet} onPress={() => {}}>
            <View style={styles.head}>
              <Text style={styles.title}>{label}</Text>
              <Pressable accessibilityRole="button" accessibilityLabel={t('Kapat')} onPress={() => setOpen(false)} style={styles.close}>
                <Text style={styles.closeText}>✕</Text>
              </Pressable>
            </View>
            {search ? (
              <TextInput
                accessibilityLabel={t('Ara')}
                value={q}
                onChangeText={setQ}
                placeholder={t('Ara…')}
                placeholderTextColor={colors.faint}
                autoCorrect={false}
                style={styles.search}
              />
            ) : null}
            <FlatList
              data={list}
              keyExtractor={(o) => String(o.key)}
              keyboardShouldPersistTaps="handled"
              ListEmptyComponent={<Text style={styles.sub}>{t('Sonuç yok.')}</Text>}
              renderItem={({ item: o }) => {
                const on = o.key === value;
                return (
                  <Pressable
                    accessibilityRole="radio"
                    accessibilityState={{ selected: on }}
                    onPress={() => pick(o.key)}
                    style={({ pressed }) => [styles.row, on && { borderColor: o.color ?? accent }, pressed && { backgroundColor: colors.line }]}>
                    {o.color ? <View style={[styles.dot, { backgroundColor: o.color }]} /> : null}
                    <Text style={[styles.rowText, on && { color: o.color ?? accent }]} numberOfLines={1}>
                      {o.label}
                    </Text>
                    {o.sub ? (
                      <Text style={styles.sub} numberOfLines={1}>
                        {o.sub}
                      </Text>
                    ) : null}
                    {on ? <Text style={{ color: o.color ?? accent, fontWeight: '900' }}>✓</Text> : null}
                  </Pressable>
                );
              }}
            />
          </Pressable>
        </Pressable>
      </Modal>
    </View>
  );
}

const styles = StyleSheet.create({
  label: { color: colors.muted, fontSize: 11, fontWeight: '800', letterSpacing: 0.5 },
  field: {
    minHeight: touch,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    paddingHorizontal: 12,
    borderRadius: radius.sm,
    borderWidth: 2,
    borderColor: colors.line,
    backgroundColor: colors.panelAlt,
  },
  value: { flex: 1, color: colors.text, fontWeight: '800', fontSize: 14 },
  caret: { color: colors.muted, fontSize: 14 },
  dot: { width: 10, height: 10, borderRadius: 5 },
  sub: { color: colors.faint, fontSize: 12 },
  backdrop: { flex: 1, backgroundColor: 'rgba(8,6,20,0.7)', alignItems: 'center', justifyContent: 'center', padding: 16 },
  sheet: { width: 420, maxWidth: '100%', maxHeight: '92%', backgroundColor: colors.panel, borderRadius: radius.lg, padding: 12, gap: 8, borderWidth: 1, borderColor: colors.line },
  head: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between' },
  title: { color: colors.text, fontWeight: '900', fontSize: 16 },
  close: { minWidth: touch, minHeight: touch, alignItems: 'center', justifyContent: 'center' },
  closeText: { color: colors.muted, fontSize: 18 },
  search: { minHeight: touch, borderRadius: radius.sm, backgroundColor: colors.panelAlt, color: colors.text, paddingHorizontal: 12, fontSize: 14 },
  row: {
    minHeight: touch,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 8,
    paddingHorizontal: 10,
    marginBottom: 4,
    borderRadius: radius.sm,
    borderWidth: 2,
    borderColor: 'transparent',
    backgroundColor: colors.panelAlt,
  },
  rowText: { flex: 1, color: colors.text, fontWeight: '700', fontSize: 14 },
});
