import { useState } from 'react';
import { StyleSheet, Text, View } from 'react-native';

import { GameButton } from '@/components/ui';
import { Field } from '@/features/LoginScreen';
import { errorText, useGame } from '@/game/GameProvider';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

// "Şifremi unuttum" akışında kod doğrulandıktan sonra yeni şifre belirleme.
export function SetPasswordScreen() {
  const { setNeedsPassword, signOut } = useGame();
  const [password, setPassword] = useState('');
  const [again, setAgain] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [done, setDone] = useState(false);

  async function save() {
    setError(null);
    const problem = passwordProblem(password, again);
    if (problem) {
      setError(problem);
      return;
    }
    setBusy(true);
    const { error: e } = await supabase.auth.updateUser({ password });
    setBusy(false);
    if (e) setError(errorText(e));
    else setDone(true);
  }

  return (
    <View style={styles.wrap}>
      <View style={styles.card}>
        <Text style={styles.title}>{done ? t('Şifren güncellendi') : t('Yeni şifreni belirle')}</Text>
        {done ? (
          <>
            <Text style={styles.hint}>{t('Artık kullanıcı adın ve yeni şifrenle her cihazdan giriş yapabilirsin.')}</Text>
            <GameButton label={t('Oyuna devam et')} onPress={() => setNeedsPassword(false)} />
          </>
        ) : (
          <>
            <Field label={t('Yeni şifre (en az 8 karakter)')} value={password} onChange={setPassword} secure autoComplete="new-password" />
            <Field label={t('Yeni şifre tekrar')} value={again} onChange={setAgain} secure autoComplete="new-password" onSubmit={save} />
            <GameButton label={busy ? t('Kaydediliyor…') : t('Şifreyi kaydet')} onPress={save} disabled={busy} />
            <GameButton tone="xp" label={t('Vazgeç ve çık')} onPress={() => { setNeedsPassword(false); signOut(); }} disabled={busy} />
          </>
        )}
        {error ? <Text style={styles.error}>{error}</Text> : null}
      </View>
    </View>
  );
}

export function passwordProblem(password: string, again: string): string | null {
  if (password.length < 8) return t('Şifre en az 8 karakter olmalı.');
  if (password.length > 72) return t('Şifre en fazla 72 karakter olabilir.');
  if (!/[A-Za-zçğıöşüÇĞİÖŞÜ]/.test(password) || !/\d/.test(password)) return t('Şifrede en az bir harf ve bir rakam olmalı.');
  if (password !== again) return t('Şifreler aynı değil.');
  return null;
}

const styles = StyleSheet.create({
  wrap: { flex: 1, backgroundColor: colors.bg, alignItems: 'center', justifyContent: 'center', padding: 20 },
  card: { width: 380, backgroundColor: colors.panel, borderRadius: 18, padding: 18, gap: 10 },
  title: { color: colors.text, fontSize: 20, fontWeight: '800' },
  hint: { color: colors.muted, fontSize: 13 },
  error: { color: colors.enemy, fontSize: 13, fontWeight: '600' },
});
