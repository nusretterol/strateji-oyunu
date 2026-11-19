import { useEffect, useMemo, useState } from 'react';
import { Pressable, ScrollView, StyleSheet, Text, TextInput, View } from 'react-native';

import { GameButton } from '@/components/ui';
import { Field } from '@/features/LoginScreen';
import { passwordProblem } from '@/features/SetPasswordScreen';
import { errorText, useGame } from '@/game/GameProvider';
import type { Region } from '@/game/types';
import { t, trName } from '@/i18n';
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

type StartRegion = Region & { country: string; dev_score: number | null };

export function CreateCharacterScreen() {
  const { refresh, signOut } = useGame();
  const [regions, setRegions] = useState<StartRegion[]>([]);
  // Önce ülke (milliyet), sonra o ülkeden şehir
  const [country, setCountry] = useState<string | null>(null);
  const [search, setSearch] = useState('');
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
      .select('id,name,country,is_starter,health_index,education_index,dev_score')
      .order('name')
      .then(({ data }) => setRegions((data as StartRegion[]) ?? []));
  }, []);

  // Ülkeler: Türkiye önce, sonra il sayısına göre
  const countries = useMemo(() => {
    const m = new Map<string, { name: string; count: number; starters: string[] }>();
    for (const r of regions) {
      const c = m.get(r.country) ?? { name: r.country, count: 0, starters: [] };
      c.count += 1;
      if (r.is_starter) c.starters.push(r.name);
      m.set(r.country, c);
    }
    return [...m.values()].sort((a, b) => (a.name === 'Türkiye' ? -1 : b.name === 'Türkiye' ? 1 : b.count - a.count));
  }, [regions]);

  // Seçilen ülkenin illeri: önerilenler önce, sonra alfabetik; arama kutusuyla süzülür
  const cities = useMemo(() => {
    const q = search.trim().toLocaleLowerCase('tr');
    return regions
      .filter((r) => r.country === country && (!q || r.name.toLocaleLowerCase('tr').includes(q)))
      .sort((a, b) => Number(b.is_starter) - Number(a.is_starter) || a.name.localeCompare(b.name, 'tr'));
  }, [regions, country, search]);

  function pickCountry(c: string | null) {
    setCountry(c);
    setSearch('');
    setSelected(null);
  }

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
    if (!country) {
      setError(t('Önce ülkeni seç.'));
      return;
    }
    if (!selected) {
      setError(t('Bir şehir seç.'));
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
          label={busy ? t('Oluşturuluyor…') : chosen ? t('{r} ile başla', { r: chosen.name }) : country ? t('Şehir seç') : t('Ülke seç')}
          onPress={create}
          disabled={busy || !selected}
        />
        <Pressable accessibilityRole="button" onPress={signOut} style={{ minHeight: 44, justifyContent: 'center' }}>
          <Text style={{ color: colors.faint, fontSize: 12 }}>{t('Farklı e-postayla gir')}</Text>
        </Pressable>
      </ScrollView>
      <View style={{ flex: 1, gap: 8 }}>
        {country ? (
          <View style={styles.head}>
            <Pressable accessibilityRole="button" onPress={() => pickCountry(null)} hitSlop={6} style={styles.back}>
              <Text style={styles.backText}>{t('‹ Ülkeler')}</Text>
            </Pressable>
            <Text style={styles.headTitle} numberOfLines={1}>
              {t('{c} · şehrini seç', { c: t(country) })}
            </Text>
            <TextInput
              value={search}
              onChangeText={setSearch}
              placeholder={t('Ara')}
              placeholderTextColor={colors.faint}
              style={styles.search}
              accessibilityLabel={t('Şehir ara')}
            />
          </View>
        ) : (
          <View style={styles.head}>
            <Text style={styles.headTitle}>{t('Ülkeni seç')}</Text>
            <Text style={styles.cityMeta}>{t('Milliyetin bu ülke olur; vatanını savunurken ek hasar verirsin.')}</Text>
          </View>
        )}
        <ScrollView contentContainerStyle={styles.grid}>
          {!country
            ? countries.map((c) => (
                <Pressable key={c.name} accessibilityRole="button" onPress={() => pickCountry(c.name)} style={styles.city}>
                  <Text style={styles.cityName}>{t(c.name)}</Text>
                  <Text style={styles.cityBlurb} numberOfLines={2}>
                    {c.starters.length ? t('Önerilen: {s}', { s: c.starters.slice(0, 3).map(trName).join(', ') }) : ''}
                  </Text>
                  <Text style={styles.cityMeta}>{t('{n} il', { n: c.count })}</Text>
                </Pressable>
              ))
            : cities.map((r) => {
                const on = r.id === selected;
                return (
                  <Pressable
                    key={r.id}
                    accessibilityRole="radio"
                    accessibilityState={{ selected: on }}
                    onPress={() => setSelected(r.id)}
                    style={[styles.city, on && styles.cityOn]}>
                    <Text style={styles.cityName} numberOfLines={1}>
                      {trName(r.name)}
                    </Text>
                    <Text style={styles.cityBlurb} numberOfLines={2}>
                      {blurbs[r.name] ? t(blurbs[r.name]) : r.is_starter ? t('Önerilen başlangıç şehri') : ''}
                    </Text>
                    <Text style={styles.cityMeta}>{t('Sağlık {h} · Eğitim {e}', { h: r.health_index, e: r.education_index })}</Text>
                  </Pressable>
                );
              })}
          {country && cities.length === 0 ? <Text style={styles.sub}>{t('Bu adla şehir yok.')}</Text> : null}
        </ScrollView>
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
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: 10, paddingBottom: 12 },
  head: { flexDirection: 'row', alignItems: 'center', gap: 10, flexWrap: 'wrap' },
  headTitle: { color: colors.text, fontSize: 18, fontWeight: '800', flexShrink: 1 },
  back: { minHeight: 44, justifyContent: 'center', paddingRight: 4 },
  backText: { color: colors.friend, fontSize: 14, fontWeight: '800' },
  search: {
    marginLeft: 'auto',
    width: 160,
    minHeight: 40,
    borderRadius: 12,
    backgroundColor: colors.panelAlt,
    borderWidth: 1,
    borderColor: colors.line,
    color: colors.text,
    paddingHorizontal: 10,
    fontSize: 14,
  },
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
