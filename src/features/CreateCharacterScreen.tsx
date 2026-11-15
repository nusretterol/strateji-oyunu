import { useEffect, useState } from 'react';
import { Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { GameButton } from '@/components/ui';
import { errorText, useGame } from '@/game/GameProvider';
import type { Region } from '@/game/types';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

// Şehir kartlarındaki kısa tanımlar (tasarımdaki "Vatanını seç" ekranı).
const blurbs: Record<string, string> = {
  İstanbul: 'Kalabalık · yüksek maaş',
  Ankara: 'Başkent · siyaset merkezi',
  İzmir: 'Dengeli · iyi eğitim endeksi',
  Bursa: 'Sanayi · bol cevher',
  Antalya: 'Sakin · yeni oyunculara önerilir',
  Trabzon: 'Küçük · hızlı yükseliş',
};

export function CreateCharacterScreen() {
  const { refresh, signOut } = useGame();
  const [regions, setRegions] = useState<Region[]>([]);
  const [selected, setSelected] = useState<number | null>(null);
  const [nickname, setNickname] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    supabase
      .from('regions')
      .select('id,name,is_starter,health_index,education_index')
      .eq('is_starter', true)
      .order('id')
      .then(({ data }) => setRegions((data as Region[]) ?? []));
  }, []);

  async function create() {
    setError(null);
    const name = nickname.trim();
    if (name.length < 3 || name.length > 20) {
      setError('Takma ad 3–20 karakter olmalı.');
      return;
    }
    if (!selected) {
      setError('Bir vatan seç.');
      return;
    }
    setBusy(true);
    const { error: e } = await supabase.rpc('create_player', { p_nickname: name, p_home_region: selected });
    setBusy(false);
    if (e) {
      setError(e.message.includes('players_nickname_key') ? 'Bu takma ad alınmış.' : errorText(e));
      return;
    }
    await refresh();
  }

  const chosen = regions.find((r) => r.id === selected);
  return (
    <View style={styles.wrap}>
      <View style={styles.left}>
        <Text style={styles.step}>ADIM 1 / 5</Text>
        <Text style={styles.hero}>Vatanını seç</Text>
        <Text style={styles.sub}>Vatanını savunurken ek hasar alırsın. Sonra istediğin zaman taşınabilirsin.</Text>
        <Text style={styles.label}>Takma adın</Text>
        <TextInput
          accessibilityLabel="Takma ad"
          value={nickname}
          onChangeText={setNickname}
          maxLength={20}
          autoCapitalize="none"
          placeholder="3–20 karakter"
          placeholderTextColor={colors.faint}
          style={styles.input}
        />
        {error ? <Text style={styles.error}>{error}</Text> : null}
        <GameButton
          label={busy ? 'Oluşturuluyor…' : chosen ? `${chosen.name}'da başla` : 'Vatan seç'}
          onPress={create}
          disabled={busy || !selected}
        />
        <Pressable accessibilityRole="button" onPress={signOut} style={{ minHeight: 44, justifyContent: 'center' }}>
          <Text style={{ color: colors.faint, fontSize: 12 }}>Farklı e-postayla gir</Text>
        </Pressable>
      </View>
      <View style={styles.grid}>
        {regions.map((r) => {
          const on = r.id === selected;
          return (
            <Pressable
              key={r.id}
              accessibilityRole="radio"
              accessibilityState={{ selected: on }}
              onPress={() => setSelected(r.id)}
              style={[styles.city, on && styles.cityOn]}>
              <Text style={styles.cityName}>{r.name}</Text>
              <Text style={styles.cityBlurb}>{blurbs[r.name] ?? ''}</Text>
              <Text style={styles.cityMeta}>
                Sağlık {r.health_index} · Eğitim {r.education_index}
              </Text>
            </Pressable>
          );
        })}
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  wrap: { flex: 1, flexDirection: 'row', backgroundColor: colors.bg, padding: 16, gap: 16 },
  left: { width: 280, gap: 8, justifyContent: 'center' },
  step: { color: colors.gold, fontSize: 12, fontWeight: '800', letterSpacing: 1.5 },
  hero: { color: colors.text, fontSize: 26, fontWeight: '800' },
  sub: { color: colors.muted, fontSize: 13 },
  label: { color: colors.muted, fontSize: 12, fontWeight: '600', marginTop: 6 },
  input: {
    minHeight: 46,
    borderRadius: 12,
    backgroundColor: colors.panelAlt,
    borderWidth: 1,
    borderColor: colors.line,
    color: colors.text,
    paddingHorizontal: 12,
    fontSize: 16,
  },
  error: { color: colors.enemy, fontSize: 13, fontWeight: '600' },
  grid: { flex: 1, flexDirection: 'row', flexWrap: 'wrap', gap: 10, alignContent: 'center' },
  city: {
    width: '31%',
    minHeight: 110,
    borderRadius: 14,
    backgroundColor: colors.panel,
    borderWidth: 1,
    borderColor: colors.line,
    padding: 12,
    gap: 4,
  },
  cityOn: { borderWidth: 2, borderColor: colors.friend, backgroundColor: '#2D2A5E' },
  cityName: { color: colors.text, fontSize: 17, fontWeight: '800' },
  cityBlurb: { color: '#DCD8F5', fontSize: 12 },
  cityMeta: { color: colors.muted, fontSize: 11, marginTop: 'auto' },
});
