import { useState } from 'react';
import { ActivityIndicator, StyleSheet, Text, TextInput, View } from 'react-native';

import { GameButton } from '@/components/ui';
import { errorText } from '@/game/GameProvider';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

// E-posta + 6 haneli doğrulama koduyla giriş. Hesap yoksa ilk girişte otomatik açılır.
export function LoginScreen() {
  const [email, setEmail] = useState('');
  const [code, setCode] = useState('');
  const [step, setStep] = useState<'email' | 'code'>('email');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);

  async function sendCode() {
    setError(null);
    const clean = email.trim().toLowerCase();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(clean)) {
      setError('Geçerli bir e-posta adresi yaz.');
      return;
    }
    setBusy(true);
    const { error: e } = await supabase.auth.signInWithOtp({ email: clean, options: { shouldCreateUser: true } });
    setBusy(false);
    if (e) setError(errorText(e));
    else setStep('code');
  }

  async function verify() {
    setError(null);
    setBusy(true);
    const { error: e } = await supabase.auth.verifyOtp({ email: email.trim().toLowerCase(), token: code.trim(), type: 'email' });
    setBusy(false);
    if (e) setError('Kod hatalı ya da süresi dolmuş. Yeni kod iste.');
  }

  return (
    <View style={styles.wrap}>
      <View style={styles.left}>
        <Text style={styles.brand}>[OYUN ADI]</Text>
        <Text style={styles.hero}>Kendi devletini kur.</Text>
        <Text style={styles.sub}>Çalış, güçlen, partini büyüt ve devletini yönet.</Text>
      </View>
      <View style={styles.card}>
        {step === 'email' ? (
          <>
            <Text style={styles.title}>Giriş yap</Text>
            <Text style={styles.label}>E-posta adresin</Text>
            <TextInput
              accessibilityLabel="E-posta adresi"
              value={email}
              onChangeText={setEmail}
              autoCapitalize="none"
              autoComplete="email"
              keyboardType="email-address"
              placeholder="ornek@mail.com"
              placeholderTextColor={colors.faint}
              style={styles.input}
              onSubmitEditing={sendCode}
            />
            <Text style={styles.hint}>Bu adrese 6 haneli bir giriş kodu göndereceğiz.</Text>
            <GameButton label={busy ? 'Gönderiliyor…' : 'Kod gönder'} onPress={sendCode} disabled={busy} />
          </>
        ) : (
          <>
            <Text style={styles.title}>Kodu gir</Text>
            <Text style={styles.label}>{email} adresine gelen kod</Text>
            <TextInput
              accessibilityLabel="Doğrulama kodu"
              value={code}
              onChangeText={(t) => setCode(t.replace(/\D/g, '').slice(0, 6))}
              keyboardType="number-pad"
              autoComplete="one-time-code"
              placeholder="000000"
              placeholderTextColor={colors.faint}
              style={[styles.input, styles.code]}
              onSubmitEditing={verify}
            />
            <GameButton label={busy ? 'Kontrol ediliyor…' : 'Giriş yap'} onPress={verify} disabled={busy || code.length < 6} />
            <GameButton tone="xp" label="E-postayı değiştir" onPress={() => setStep('email')} disabled={busy} />
          </>
        )}
        {busy ? <ActivityIndicator color={colors.friend} /> : null}
        {error ? <Text style={styles.error}>{error}</Text> : null}
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  wrap: { flex: 1, flexDirection: 'row', backgroundColor: colors.bg, padding: 20, gap: 20, alignItems: 'center' },
  left: { flex: 1, gap: 10 },
  brand: { color: colors.muted, fontSize: 13, fontWeight: '800', letterSpacing: 1 },
  hero: { color: colors.text, fontSize: 30, fontWeight: '800' },
  sub: { color: colors.muted, fontSize: 14 },
  card: { width: 340, backgroundColor: colors.panel, borderRadius: 18, padding: 18, gap: 10 },
  title: { color: colors.text, fontSize: 20, fontWeight: '800' },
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
  code: { fontSize: 22, letterSpacing: 8, textAlign: 'center', fontWeight: '800' },
  error: { color: colors.enemy, fontSize: 13, fontWeight: '600' },
});
