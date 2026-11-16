import { useEffect, useState } from 'react';
import { Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';

import { GameButton } from '@/components/ui';
import { Field } from '@/features/LoginScreen';
import { passwordProblem } from '@/features/SetPasswordScreen';
import { errorText, useGame } from '@/game/GameProvider';
import type { Region } from '@/game/types';
import { t } from '@/i18n';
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
  const [password, setPassword] = useState('');
  const [again, setAgain] = useState('');
  const [invite, setInvite] = useState('');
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
    if (!/^[A-Za-z0-9_çğıöşüÇĞİÖŞÜ]{3,20}$/.test(name)) {
      setError(t('Kullanıcı adı 3–20 karakter olmalı; harf, rakam ve alt çizgi kullanabilirsin.'));
      return;
    }
    const pw = passwordProblem(password, again);
    if (pw) {
      setError(pw);
      return;
    }
    if (!selected) {
      setError(t('Bir vatan seç.'));
      return;
    }
    setBusy(true);
    const { data: free } = await supabase.rpc('username_available', { p_username: name });
    if (free === false) {
      setBusy(false);
      setError(t('Bu kullanıcı adı alınmış.'));
      return;
    }
    // Önce şifre: böylece hesap her cihazdan kullanıcı adı + şifreyle açılabilir.
    const { error: pe } = await supabase.auth.updateUser({ password });
    if (pe) {
      setBusy(false);
      setError(errorText(pe));
      return;
    }
    const { error: e } = await supabase.rpc('create_player', { p_nickname: name, p_home_region: selected });
    if (e) {
      setBusy(false);
      setError(/nickname/.test(e.message) ? t('Bu kullanıcı adı alınmış.') : errorText(e));
      return;
    }
    // Davet kodu isteğe bağlı: geçersizse oyun yine açılır, kod Ayarlar'dan tekrar girilebilir
    if (invite.trim()) await supabase.rpc('redeem_invite', { p_code: invite.trim() });
    setBusy(false);
    await refresh();
  }

  const chosen = regions.find((r) => r.id === selected);
  return (
    <View style={styles.wrap}>
      <ScrollView style={{ width: 280, flexGrow: 0 }} contentContainerStyle={styles.left} keyboardShouldPersistTaps="handled">
        <Text style={styles.step}>{t('ADIM 1 / 5')}</Text>
        <Text style={styles.hero}>{t('Hesabını oluştur')}</Text>
        <Text style={styles.sub}>{t('Kullanıcı adın ve şifrenle her cihazdan giriş yapacaksın. Vatanını savunurken ek hasar verirsin.')}</Text>
        <Field label={t('Kullanıcı adın (oyunda görünen ad)')} value={nickname} onChange={setNickname} autoComplete="username" />
        <Field label={t('Şifre (en az 8 karakter, harf ve rakam)')} value={password} onChange={setPassword} secure autoComplete="new-password" />
        <Field label={t('Şifre tekrar')} value={again} onChange={setAgain} secure autoComplete="new-password" />
        <Field label={t('Davet kodu (isteğe bağlı)')} value={invite} onChange={setInvite} />
        {error ? <Text style={styles.error}>{error}</Text> : null}
        <GameButton
          label={busy ? t('Oluşturuluyor…') : chosen ? t('{r} ile başla', { r: chosen.name }) : t('Vatan seç')}
          onPress={create}
          disabled={busy || !selected}
        />
        <Pressable accessibilityRole="button" onPress={signOut} style={{ minHeight: 44, justifyContent: 'center' }}>
          <Text style={{ color: colors.faint, fontSize: 12 }}>{t('Farklı e-postayla gir')}</Text>
        </Pressable>
      </ScrollView>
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
              <Text style={styles.cityBlurb}>{blurbs[r.name] ? t(blurbs[r.name]) : ''}</Text>
              <Text style={styles.cityMeta}>
                {t('Sağlık {h} · Eğitim {e}', { h: r.health_index, e: r.education_index })}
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
  left: { flexGrow: 1, gap: 8, justifyContent: 'center' },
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
