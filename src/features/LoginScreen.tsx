import { useState } from 'react';
import { ActivityIndicator, Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { GameButton } from '@/components/ui';
import { errorText, useGame } from '@/game/GameProvider';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

type Mode = 'login' | 'register' | 'forgot';

// Giriş: kullanıcı adı (veya e-posta) + şifre.
// Kayıt ve şifre sıfırlama: e-postaya tek seferlik kod; kod doğrulanınca
// kayıtta karakter oluşturma, sıfırlamada yeni şifre ekranı açılır.
export function LoginScreen() {
  const { setNeedsPassword } = useGame();
  const [mode, setMode] = useState<Mode>('login');
  const [login, setLogin] = useState('');
  const [password, setPassword] = useState('');
  const [email, setEmail] = useState('');
  const [code, setCode] = useState('');
  const [codeSent, setCodeSent] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  function switchMode(m: Mode) {
    setMode(m);
    setError(null);
    setCodeSent(false);
    setCode('');
  }

  async function doLogin() {
    setError(null);
    if (!login.trim() || password.length < 8) {
      setError(t('Kullanıcı adını ve en az 8 karakterlik şifreni yaz.'));
      return;
    }
    setBusy(true);
    const { data, error: e } = await supabase.functions.invoke('login', { body: { login: login.trim(), password } });
    if (e || !data?.access_token) {
      let msg = t('Kullanıcı adı veya şifre hatalı.');
      try {
        const body = await (e as { context?: Response })?.context?.json();
        if (body?.error) msg = body.error;
      } catch {}
      setBusy(false);
      setError(msg);
      return;
    }
    const { error: se } = await supabase.auth.setSession({ access_token: data.access_token, refresh_token: data.refresh_token });
    setBusy(false);
    if (se) setError(errorText(se));
  }

  async function sendCode() {
    setError(null);
    const clean = email.trim().toLowerCase();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(clean)) {
      setError(t('Geçerli bir e-posta adresi yaz.'));
      return;
    }
    setBusy(true);
    const { error: e } = await supabase.auth.signInWithOtp({
      email: clean,
      options: { shouldCreateUser: mode === 'register' },
    });
    setBusy(false);
    if (e) {
      setError(
        mode === 'forgot' && /signups not allowed|not found/i.test(e.message)
          ? t('Bu e-postayla kayıtlı hesap yok.')
          : errorText(e),
      );
    } else setCodeSent(true);
  }

  async function verify() {
    setError(null);
    setBusy(true);
    if (mode === 'forgot') setNeedsPassword(true);
    const { error: e } = await supabase.auth.verifyOtp({ email: email.trim().toLowerCase(), token: code.trim(), type: 'email' });
    setBusy(false);
    if (e) {
      if (mode === 'forgot') setNeedsPassword(false);
      setError(t('Kod hatalı ya da süresi dolmuş. Yeni kod iste.'));
    }
  }

  return (
    <View style={styles.wrap}>
      <View style={styles.left}>
        <Text style={styles.brand}>[OYUN ADI]</Text>
        <Text style={styles.hero}>{t('Kendi devletini kur.')}</Text>
        <Text style={styles.sub}>{t('Çalış, güçlen, partini büyüt ve devletini yönet. Telefondan da bilgisayardan da aynı hesapla oyna.')}</Text>
      </View>

      <View style={styles.card}>
        <View style={styles.tabs}>
          <Tab label={t('Giriş yap')} on={mode === 'login'} onPress={() => switchMode('login')} />
          <Tab label={t('Kayıt ol')} on={mode === 'register'} onPress={() => switchMode('register')} />
        </View>

        {mode === 'login' ? (
          <>
            <Field label={t('Kullanıcı adı veya e-posta')} value={login} onChange={setLogin} autoComplete="username" />
            <Field label={t('Şifre')} value={password} onChange={setPassword} secure autoComplete="current-password" onSubmit={doLogin} />
            <GameButton label={busy ? t('Giriş yapılıyor…') : t('Giriş yap')} onPress={doLogin} disabled={busy} />
            <Pressable accessibilityRole="button" onPress={() => switchMode('forgot')} style={styles.link}>
              <Text style={styles.linkText}>{t('Şifremi unuttum')}</Text>
            </Pressable>
          </>
        ) : !codeSent ? (
          <>
            <Text style={styles.title}>{mode === 'register' ? t('E-postanı doğrula') : t('Şifreni sıfırla')}</Text>
            <Field label={t('E-posta adresin')} value={email} onChange={setEmail} keyboard="email-address" autoComplete="email" onSubmit={sendCode} />
            <Text style={styles.hint}>
              {mode === 'register'
                ? t('Bu adrese tek seferlik bir doğrulama kodu göndereceğiz. Sonra kullanıcı adını ve şifreni belirleyeceksin.')
                : t('Bu adrese bir kod göndereceğiz, sonra yeni şifreni belirleyeceksin.')}
            </Text>
            <GameButton label={busy ? t('Gönderiliyor…') : t('Kod gönder')} onPress={sendCode} disabled={busy} />
            {mode === 'forgot' ? (
              <Pressable accessibilityRole="button" onPress={() => switchMode('login')} style={styles.link}>
                <Text style={styles.linkText}>{t('Girişe dön')}</Text>
              </Pressable>
            ) : null}
          </>
        ) : (
          <>
            <Text style={styles.title}>{t('Kodu gir')}</Text>
            <Text style={styles.hint}>{t('{e} adresine gelen kodu yaz. Gelmediyse spam klasörüne bak.', { e: email })}</Text>
            <TextInput
              accessibilityLabel={t('Doğrulama kodu')}
              value={code}
              onChangeText={(v) => setCode(v.replace(/\D/g, '').slice(0, 10))}
              keyboardType="number-pad"
              autoComplete="one-time-code"
              placeholder={t('kod')}
              placeholderTextColor={colors.faint}
              style={[styles.input, styles.code]}
              onSubmitEditing={verify}
            />
            <GameButton label={busy ? t('Kontrol ediliyor…') : t('Doğrula')} onPress={verify} disabled={busy || code.length < 6} />
            <Pressable accessibilityRole="button" onPress={() => setCodeSent(false)} style={styles.link}>
              <Text style={styles.linkText}>{t('E-postayı değiştir')}</Text>
            </Pressable>
          </>
        )}

        {busy ? <ActivityIndicator color={colors.friend} /> : null}
        {error ? <Text style={styles.error}>{error}</Text> : null}
      </View>
    </View>
  );
}

function Tab({ label, on, onPress }: { label: string; on: boolean; onPress: () => void }) {
  return (
    <Pressable
      accessibilityRole="tab"
      accessibilityState={{ selected: on }}
      onPress={onPress}
      style={[styles.tab, on && styles.tabOn]}>
      <Text style={[styles.tabText, on && { color: colors.text }]}>{label}</Text>
    </Pressable>
  );
}

export function Field({
  label,
  value,
  onChange,
  secure,
  keyboard,
  autoComplete,
  onSubmit,
}: {
  label: string;
  value: string;
  onChange: (t: string) => void;
  secure?: boolean;
  keyboard?: 'default' | 'email-address';
  autoComplete?: 'username' | 'email' | 'current-password' | 'new-password';
  onSubmit?: () => void;
}) {
  return (
    <View style={{ gap: 4 }}>
      <Text style={styles.label}>{label}</Text>
      <TextInput
        accessibilityLabel={label}
        value={value}
        onChangeText={onChange}
        secureTextEntry={secure}
        autoCapitalize="none"
        autoCorrect={false}
        keyboardType={keyboard ?? 'default'}
        autoComplete={autoComplete}
        placeholderTextColor={colors.faint}
        style={styles.input}
        onSubmitEditing={onSubmit}
      />
    </View>
  );
}

const styles = StyleSheet.create({
  wrap: { flex: 1, flexDirection: 'row', backgroundColor: colors.bg, padding: 20, gap: 20, alignItems: 'center' },
  left: { flex: 1, gap: 10 },
  brand: { color: colors.muted, fontSize: 13, fontWeight: '800', letterSpacing: 1 },
  hero: { color: colors.text, fontSize: 30, fontWeight: '800' },
  sub: { color: colors.muted, fontSize: 14 },
  card: { width: 360, backgroundColor: colors.panel, borderRadius: 18, padding: 16, gap: 10 },
  tabs: { flexDirection: 'row', backgroundColor: colors.panelAlt, borderRadius: 12, padding: 4, gap: 4 },
  tab: { flex: 1, minHeight: 40, borderRadius: 9, alignItems: 'center', justifyContent: 'center' },
  tabOn: { backgroundColor: colors.stage },
  tabText: { color: colors.muted, fontSize: 14, fontWeight: '700' },
  title: { color: colors.text, fontSize: 18, fontWeight: '800' },
  label: { color: colors.muted, fontSize: 12, fontWeight: '600' },
  hint: { color: colors.faint, fontSize: 12 },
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
  code: { fontSize: 22, letterSpacing: 6, textAlign: 'center', fontWeight: '800' },
  link: { minHeight: 36, justifyContent: 'center', alignSelf: 'center' },
  linkText: { color: colors.friend, fontSize: 13, fontWeight: '600' },
  error: { color: colors.enemy, fontSize: 13, fontWeight: '600' },
});
