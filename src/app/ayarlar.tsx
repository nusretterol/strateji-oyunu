import Constants from 'expo-constants';
import { useFocusEffect } from 'expo-router';
import { useCallback, useEffect, useState } from 'react';
import { Alert, Linking, Platform, Pressable, Share, StyleSheet, Text, TextInput, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { GameButton, Loading, Panel, PanelTitle } from '@/components/ui';
import type { Announcement } from '@/features/Announcements';
import { LangSwitch } from '@/features/LangSwitch';
import { Field } from '@/features/LoginScreen';
import { passwordProblem } from '@/features/SetPasswordScreen';
import { errorText, useGame } from '@/game/GameProvider';
import { formatDuration, useNow } from '@/game/useNow';
import { t } from '@/i18n';
import { canAskPushAgain, registerPush, type PushStatus } from '@/lib/push';
import { setSoundEnabled, useSoundEnabled } from '@/lib/sound';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

// Gizlilik politikası ve hesap silme sayfası (Google Play'e de bu adres verilir)
const LEGAL_URL = 'https://claude.ai/artifact/NJMhJjtEk69iyXBuGZQ9dq';

type Category = 'market' | 'war' | 'politics' | 'press' | 'dm' | 'push';
type Settings = {
  nickname: string;
  notify_prefs: Partial<Record<Category, boolean>>;
  invite: {
    code: string;
    level: number;
    gold_inviter: number;
    gold_invitee: number;
    redeem_until: string | null;
    invited_by: string | null;
    rewarded: boolean;
    friends: { nickname: string; level: number; rewarded: boolean }[];
    total: number;
  };
};

const categories: { key: Category; label: string; sub: string }[] = [
  { key: 'war', label: 'Savaş', sub: 'Saldırılar, savaş sonuçları, ordu emirleri' },
  { key: 'politics', label: 'Siyaset', sub: 'Kanun oylamaları, seçimler, antlaşmalar' },
  { key: 'market', label: 'Pazar', sub: 'Satılan ve alınan teklifler' },
  { key: 'press', label: 'Gazete', sub: 'Aboneliklerdeki yeni makaleler, yorumlar' },
  { key: 'dm', label: 'Özel mesajlar', sub: 'Sana yazılan mesajlar telefonuna bildirim olarak gelir' },
];

// Ayarlardaki aç/kapa satırı
function SwitchRow({ on, label, sub, onPress }: { on: boolean; label: string; sub?: string; onPress: () => void }) {
  return (
    <Pressable accessibilityRole="switch" accessibilityState={{ checked: on }} accessibilityLabel={label} onPress={onPress} style={styles.switchRow}>
      <View style={[styles.switch, on && { backgroundColor: colors.friend, alignItems: 'flex-end' }]}>
        <View style={styles.knob} />
      </View>
      <View style={{ flex: 1 }}>
        <Text style={styles.bold}>{label}</Text>
        {sub ? <Text style={styles.small}>{sub}</Text> : null}
      </View>
    </Pressable>
  );
}
const feedbackKinds = [
  { key: 'bug', label: 'Hata' },
  { key: 'idea', label: 'Öneri' },
  { key: 'other', label: 'Diğer' },
] as const;

// Ayarlar: hesap, dil, bildirimler, davet, geri bildirim, yasal bilgiler ve hesap silme.
export default function Ayarlar() {
  const { player, signOut } = useGame();
  const now = useNow();
  const [data, setData] = useState<Settings | null>(null);
  const [failed, setFailed] = useState(false);
  const [email, setEmail] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);
  const notify = (text: string, tone: 'reward' | 'error') => setToast({ id: Date.now(), text, tone });

  const [pw, setPw] = useState('');
  const [pw2, setPw2] = useState('');
  const [code, setCode] = useState('');
  const [fbKind, setFbKind] = useState<'bug' | 'idea' | 'other'>('bug');
  const [fbText, setFbText] = useState('');
  const [confirm, setConfirm] = useState('');
  const [news, setNews] = useState<Announcement[]>([]);

  const load = useCallback(async () => {
    const { data: d, error } = await supabase.rpc('settings_overview');
    setFailed(!!error);
    if (!error) setData(d as Settings);
  }, []);
  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );
  useEffect(() => {
    supabase.auth.getUser().then(({ data: u }) => setEmail(u.user?.email ?? null));
    supabase.rpc('announcements_list').then(({ data: d }) => setNews((d as Announcement[] | null) ?? []));
  }, []);

  async function changePassword() {
    const problem = passwordProblem(pw, pw2);
    if (problem) return notify(problem, 'error');
    setBusy(true);
    const { error } = await supabase.auth.updateUser({ password: pw });
    setBusy(false);
    if (error) return notify(errorText(error), 'error');
    setPw('');
    setPw2('');
    notify(t('Şifren güncellendi'), 'reward');
  }

  const soundOn = useSoundEnabled();
  const [pushStatus, setPushStatus] = useState<PushStatus | null>(null);
  useEffect(() => {
    registerPush(false).then(setPushStatus);
  }, []);

  async function togglePush(on: boolean) {
    if (on && pushStatus !== 'on') {
      const st = await registerPush(true);
      setPushStatus(st);
      if (st === 'denied' && !(await canAskPushAgain())) {
        notify(t('Bildirim izni kapalı. Telefon ayarlarından bu oyuna bildirim izni ver.'), 'error');
        Linking.openSettings().catch(() => {});
        return;
      }
      if (st === 'unavailable') return notify(t('Bu cihazda telefon bildirimi kullanılamıyor'), 'error');
    }
    togglePref('push', on);
  }

  async function togglePref(c: Category, on: boolean) {
    if (!data) return;
    setData({ ...data, notify_prefs: { ...data.notify_prefs, [c]: on } });
    const { error } = await supabase.rpc('set_notify_pref', { p_category: c, p_on: on });
    if (error) {
      notify(errorText(error), 'error');
      load();
    }
  }

  async function shareInvite() {
    if (!data) return;
    try {
      await Share.share({
        message: t('Strateji Oyunu\'nda devletini kur! Kayıt olurken davet kodum: {c} · {l}. seviyeye gelince ikimiz de altın kazanıyoruz.', {
          c: data.invite.code,
          l: data.invite.level,
        }),
      });
    } catch {}
  }

  async function redeem() {
    setBusy(true);
    const { data: who, error } = await supabase.rpc('redeem_invite', { p_code: code });
    setBusy(false);
    if (error) return notify(errorText(error), 'error');
    setCode('');
    notify(t('{n} oyuncusunun davetini kabul ettin', { n: String(who) }), 'reward');
    load();
  }

  async function sendFeedback() {
    setBusy(true);
    const info = `${Platform.OS} ${Constants.expoConfig?.version ?? ''}`.trim();
    const { error } = await supabase.rpc('send_feedback', { p_kind: fbKind, p_body: fbText, p_app_info: info });
    setBusy(false);
    if (error) return notify(errorText(error), 'error');
    setFbText('');
    notify(t('Teşekkürler! Geri bildirimin ekibe ulaştı.'), 'reward');
  }

  function deleteAccount() {
    Alert.alert(t('Hesabın kalıcı olarak silinsin mi?'), t('Bakiyen, altının, premium süren, mesajların ve yazıların silinir. Bu geri alınamaz.'), [
      { text: t('Vazgeç'), style: 'cancel' },
      {
        text: t('Kalıcı olarak sil'),
        style: 'destructive',
        onPress: async () => {
          setBusy(true);
          const { error } = await supabase.rpc('delete_my_account', { p_confirm: confirm });
          setBusy(false);
          if (error) return notify(errorText(error), 'error');
          await signOut();
        },
      },
    ]);
  }

  if (!player) return null;
  const inv = data?.invite;
  const canRedeem = !!inv?.redeem_until && new Date(inv.redeem_until).getTime() > now;

  return (
    <View style={{ flex: 1 }}>
      <Screen section="index" title={t('Ayarlar')} subtitle={player.nickname}>
        {!data ? (
          <Loading failed={failed} onRetry={load} color={colors.friend} />
        ) : (
          <View style={styles.cols}>
            <View style={{ flex: 1, gap: 10 }}>
              <Panel>
                <PanelTitle>{t('Hesap')}</PanelTitle>
                <Row label={t('Kullanıcı adı')} value={data.nickname} />
                <Row label={t('E-posta')} value={email ?? '—'} />
                <Text style={styles.section}>{t('ŞİFREYİ DEĞİŞTİR')}</Text>
                <Field label={t('Yeni şifre (en az 8 karakter)')} value={pw} onChange={setPw} secure autoComplete="new-password" />
                <Field label={t('Yeni şifre tekrar')} value={pw2} onChange={setPw2} secure autoComplete="new-password" onSubmit={changePassword} />
                <GameButton tone="xp" label={t('Şifreyi kaydet')} onPress={changePassword} disabled={busy || !pw} />
              </Panel>

              <Panel>
                <PanelTitle>{t('Dil')}</PanelTitle>
                <LangSwitch />
              </Panel>

              <Panel>
                <PanelTitle>{t('Bildirimler')}</PanelTitle>
                <SwitchRow
                  on={data.notify_prefs.push !== false && pushStatus === 'on'}
                  label={t('Telefon bildirimleri')}
                  sub={
                    pushStatus === 'denied'
                      ? t('Bildirim izni verilmedi. Açmak için dokun.')
                      : pushStatus === 'unavailable'
                        ? t('Bu cihazda telefon bildirimi kullanılamıyor')
                        : t('Oyun kapalıyken saldırı, oylama ve mesajlar telefonuna gelir')
                  }
                  onPress={() => togglePush(!(data.notify_prefs.push !== false && pushStatus === 'on'))}
                />
                {categories.map((c) => (
                  <SwitchRow key={c.key} on={data.notify_prefs[c.key] !== false} label={t(c.label)} sub={t(c.sub)} onPress={() => togglePref(c.key, data.notify_prefs[c.key] === false)} />
                ))}
                <Text style={styles.small}>{t('Ödül bildirimleri her zaman gelir.')}</Text>
              </Panel>

              <Panel>
                <PanelTitle>{t('Ses')}</PanelTitle>
                <SwitchRow on={soundOn} label={t('Oyun sesleri')} sub={t('Buton, savaş ve ödül sesleri. Telefon sessizdeyse çalmaz.')} onPress={() => setSoundEnabled(!soundOn)} />
              </Panel>

              {news.length ? (
                <Panel>
                  <PanelTitle>{t('Duyurular')}</PanelTitle>
                  {news.slice(0, 5).map((a) => (
                    <View key={a.id} style={{ gap: 2 }}>
                      <Text style={styles.bold}>{a.title}</Text>
                      <Text style={styles.muted}>{a.body}</Text>
                    </View>
                  ))}
                </Panel>
              ) : null}

              <Panel>
                <PanelTitle>{t('Yasal')}</PanelTitle>
                <Pressable accessibilityRole="link" onPress={() => Linking.openURL(LEGAL_URL)} style={styles.link}>
                  <Text style={styles.linkText}>{t('Gizlilik politikası')} ›</Text>
                </Pressable>
                <Pressable accessibilityRole="button" onPress={signOut} style={styles.link}>
                  <Text style={[styles.linkText, { color: colors.muted }]}>{t('Çıkış yap')}</Text>
                </Pressable>
              </Panel>
            </View>

            <View style={{ flex: 1, gap: 10 }}>
              {inv ? (
                <Panel style={{ borderWidth: 1, borderColor: colors.gold }}>
                  <PanelTitle right={<Text style={styles.small}>{t('{n} davet', { n: inv.total })}</Text>}>{t('Arkadaşını davet et')}</PanelTitle>
                  <Text style={styles.muted}>
                    {t('Arkadaşın kayıt olurken kodunu girsin. {l}. seviyeye gelince sen {a}, o {b} altın kazanır.', {
                      l: inv.level,
                      a: inv.gold_inviter,
                      b: inv.gold_invitee,
                    })}
                  </Text>
                  <View style={styles.codeRow}>
                    <View style={styles.codeBox}>
                      <Text style={styles.small}>{t('Davet kodun')}</Text>
                      <Text style={styles.code} selectable>
                        {inv.code}
                      </Text>
                    </View>
                    <GameButton tone="gold" label={t('Paylaş')} onPress={shareInvite} />
                  </View>
                  {inv.friends.map((f) => (
                    <View key={f.nickname} style={styles.rowBetween}>
                      <Text style={styles.muted}>{f.nickname}</Text>
                      <Text style={[styles.small, { color: f.rewarded ? colors.gold : colors.faint }]}>
                        {f.rewarded ? t('Ödül alındı ✓') : t('Seviye {a} / {b}', { a: f.level, b: inv.level })}
                      </Text>
                    </View>
                  ))}
                  {inv.invited_by ? (
                    <Text style={styles.small}>
                      {t('Seni {n} davet etti.', { n: inv.invited_by })} {inv.rewarded ? t('Ödülün alındı ✓') : t('{l}. seviyede ödülün gelecek.', { l: inv.level })}
                    </Text>
                  ) : canRedeem ? (
                    <>
                      <Text style={styles.section}>{t('BİR DAVET KODUN MU VAR?')}</Text>
                      <View style={styles.codeRow}>
                        <TextInput
                          accessibilityLabel={t('Davet kodu')}
                          value={code}
                          onChangeText={setCode}
                          placeholder={t('Davet kodu')}
                          placeholderTextColor={colors.faint}
                          autoCapitalize="none"
                          maxLength={20}
                          style={[styles.input, { flex: 1 }]}
                        />
                        <GameButton label={t('Kullan')} onPress={redeem} disabled={busy || code.trim().length < 3} />
                      </View>
                      <Text style={styles.small}>{t('Kod girmek için kalan süre: {t}', { t: formatDuration(new Date(inv.redeem_until!).getTime() - now) })}</Text>
                    </>
                  ) : null}
                </Panel>
              ) : null}

              <Panel>
                <PanelTitle>{t('Hata bildir / öneri gönder')}</PanelTitle>
                <View style={styles.chips} accessibilityRole="radiogroup">
                  {feedbackKinds.map((k) => (
                    <Pressable
                      key={k.key}
                      accessibilityRole="radio"
                      accessibilityState={{ selected: fbKind === k.key }}
                      onPress={() => setFbKind(k.key)}
                      style={[styles.chip, fbKind === k.key && { borderColor: colors.friend, backgroundColor: colors.panelAlt }]}>
                      <Text style={[styles.chipText, { color: fbKind === k.key ? colors.friend : colors.muted }]}>{t(k.label)}</Text>
                    </Pressable>
                  ))}
                </View>
                <TextInput
                  accessibilityLabel={t('Mesajın')}
                  value={fbText}
                  onChangeText={setFbText}
                  placeholder={fbKind === 'bug' ? t('Ne oldu? Hangi ekranda, ne yaparken?') : t('Aklındakini yaz…')}
                  placeholderTextColor={colors.faint}
                  maxLength={1000}
                  multiline
                  style={[styles.input, { minHeight: 90, textAlignVertical: 'top', paddingTop: 10 }]}
                />
                <GameButton label={t('Gönder')} onPress={sendFeedback} disabled={busy || fbText.trim().length < 5} />
              </Panel>

              <Panel style={{ borderWidth: 1, borderColor: colors.enemy }}>
                <PanelTitle>{t('Hesabı sil')}</PanelTitle>
                <Text style={styles.muted}>
                  {t('Hesabın ve tüm verilerin kalıcı olarak silinir: bakiye, altın, premium, eşyalar, mesajlar, gazete ve makaleler. Fabrikaların devlete geçer. Bu işlem geri alınamaz.')}
                </Text>
                <TextInput
                  accessibilityLabel={t('Onay için kullanıcı adını yaz')}
                  value={confirm}
                  onChangeText={setConfirm}
                  placeholder={t('Onay için kullanıcı adını yaz: {n}', { n: data.nickname })}
                  placeholderTextColor={colors.faint}
                  autoCapitalize="none"
                  style={styles.input}
                />
                <GameButton
                  tone="enemy"
                  label={t('Hesabımı kalıcı olarak sil')}
                  onPress={deleteAccount}
                  disabled={busy || confirm.trim().toLocaleLowerCase('tr-TR') !== data.nickname.toLocaleLowerCase('tr-TR')}
                />
              </Panel>
            </View>
          </View>
        )}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

function Row({ label, value }: { label: string; value: string }) {
  return (
    <View style={styles.rowBetween}>
      <Text style={styles.muted}>{label}</Text>
      <Text style={styles.bold} numberOfLines={1}>
        {value}
      </Text>
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  section: { color: colors.muted, fontSize: 10.5, fontWeight: '800', letterSpacing: 0.5, marginTop: 4 },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  rowBetween: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', gap: 6, minHeight: 28 },
  switchRow: { minHeight: 44, flexDirection: 'row', alignItems: 'center', gap: 10 },
  switch: { width: 44, height: 26, borderRadius: 13, backgroundColor: colors.line, padding: 3, alignItems: 'flex-start', justifyContent: 'center' },
  knob: { width: 20, height: 20, borderRadius: 10, backgroundColor: colors.text },
  link: { minHeight: 44, justifyContent: 'center' },
  linkText: { color: colors.friend, fontWeight: '800' },
  codeRow: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  codeBox: { flex: 1, backgroundColor: colors.panelAlt, borderRadius: 10, paddingHorizontal: 12, paddingVertical: 6 },
  code: { color: colors.gold, fontSize: 20, fontWeight: '900', letterSpacing: 1 },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  chip: { minHeight: 44, paddingHorizontal: 12, borderRadius: 10, borderWidth: 2, borderColor: colors.line, justifyContent: 'center' },
  chipText: { fontSize: 12, fontWeight: '800' },
  input: {
    minHeight: 44,
    borderRadius: 10,
    backgroundColor: colors.bg,
    borderWidth: 1,
    borderColor: colors.line,
    color: colors.text,
    paddingHorizontal: 12,
    fontSize: 14,
  },
});
