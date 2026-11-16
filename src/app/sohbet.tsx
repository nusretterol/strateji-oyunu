import { router, useLocalSearchParams } from 'expo-router';
import { useCallback, useEffect, useRef, useState } from 'react';
import { Alert, KeyboardAvoidingView, Pressable, ScrollView, StyleSheet, Text, TextInput, View, type ScrollViewInstance } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { errorText, useGame } from '@/game/GameProvider';
import { t, trName } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

type Message = { id: number; channel: string; player_id: string | null; nickname: string; body: string; created_at: string };
type Channel = { key: string; label: string; color: string };
type Conv = { nickname: string; premium: boolean; last_body: string; last_at: string; last_mine: boolean; unread: number; blocked: boolean };
type Dm = { id: number; mine: boolean; body: string; at: string; read: boolean };
type DmThread = { items: Dm[]; blocked: boolean; blocked_me: boolean };

const DM_PAGE = 50;

function timeOf(iso: string) {
  const d = new Date(iso);
  return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
}

// Kanal anahtarlarını okunur adlara çevirir (devlet, parti, ordu adı).
async function labelChannels(keys: string[]): Promise<Channel[]> {
  const idOf = (prefix: string) => keys.find((k) => k.startsWith(prefix))?.split(':')[1];
  const [st, pa, ar] = [idOf('state:'), idOf('party:'), idOf('army:')];
  const [s, p, a] = await Promise.all([
    st ? supabase.from('states').select('name').eq('id', st).maybeSingle() : Promise.resolve({ data: null }),
    pa ? supabase.from('parties').select('name').eq('id', pa).maybeSingle() : Promise.resolve({ data: null }),
    ar ? supabase.from('armies').select('name').eq('id', ar).maybeSingle() : Promise.resolve({ data: null }),
  ]);
  return keys.map((k) => {
    if (k === 'world') return { key: k, label: t('Dünya'), color: colors.money };
    if (k.startsWith('state:')) return { key: k, label: trName((s.data as { name: string } | null)?.name ?? t('Devlet')), color: colors.gold };
    if (k.startsWith('party:')) return { key: k, label: (p.data as { name: string } | null)?.name ?? t('Parti'), color: colors.friend };
    return { key: k, label: (a.data as { name: string } | null)?.name ?? t('Ordu'), color: colors.enemy };
  });
}

export default function Sohbet() {
  const { player } = useGame();
  const { dm } = useLocalSearchParams<{ dm?: string }>();
  const [channels, setChannels] = useState<Channel[]>([]);
  const [current, setCurrent] = useState(dm ? `dm:${dm}` : 'world');
  const [messages, setMessages] = useState<Message[]>([]);
  const [convs, setConvs] = useState<Conv[]>([]);
  const [thread, setThread] = useState<DmThread | null>(null);
  const [hasOlder, setHasOlder] = useState(false);
  const stickBottom = useRef(true);
  const isDm = current.startsWith('dm:');
  const peer = isDm ? current.slice(3) : '';
  const currentRef = useRef(current);
  currentRef.current = current;
  const [text, setText] = useState('');
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);
  const scrollRef = useRef<ScrollViewInstance>(null);

  useEffect(() => {
    supabase.rpc('my_chat_channels').then(async ({ data }) => {
      setChannels(await labelChannels((data as string[]) ?? ['world']));
    });
  }, []);

  // Profilden "Mesaj gönder" ile gelince o kişinin yazışması açılır
  useEffect(() => {
    if (dm) setCurrent(`dm:${dm}`);
  }, [dm]);

  const loadConvs = useCallback(async () => {
    const { data } = await supabase.rpc('dm_conversations');
    if (Array.isArray(data)) setConvs(data as Conv[]);
  }, []);

  const loadDm = useCallback(async (nick: string) => {
    const { data, error } = await supabase.rpc('dm_history', { p_nickname: nick, p_limit: DM_PAGE });
    if (error || currentRef.current !== `dm:${nick}`) return;
    const r = data as DmThread;
    stickBottom.current = true;
    setThread(r);
    setHasOlder(r.items.length >= DM_PAGE);
    // Açınca okunmuş sayıldığı için listedeki rozet de sıfırlanır
    setConvs((prev) => prev.map((c) => (c.nickname.toLowerCase() === nick.toLowerCase() ? { ...c, unread: 0 } : c)));
  }, []);

  async function loadOlder() {
    if (!thread || thread.items.length === 0) return;
    const { data } = await supabase.rpc('dm_history', { p_nickname: peer, p_before: thread.items[0].id, p_limit: DM_PAGE });
    const older = (data as DmThread | null)?.items ?? [];
    stickBottom.current = false;
    setThread((prev) => (prev ? { ...prev, items: [...older, ...prev.items] } : prev));
    setHasOlder(older.length >= DM_PAGE);
  }

  // Özel mesajlar anlık gelir (RLS gereği yalnızca kendi mesajların); listeyi ve açık yazışmayı yenile.
  useEffect(() => {
    loadConvs();
    const sub = supabase
      .channel('dm-inbox')
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'dm_messages' }, () => {
        loadConvs();
        const c = currentRef.current;
        if (c.startsWith('dm:')) loadDm(c.slice(3));
      })
      .subscribe();
    return () => {
      supabase.removeChannel(sub);
    };
  }, [loadConvs, loadDm]);

  const load = useCallback(async (ch: string) => {
    const { data, error } = await supabase.rpc('chat_history', { p_channel: ch });
    if (!error) setMessages((data as Message[]) ?? []);
  }, []);

  // Kanal açıkken yeni mesajlar anlık gelir; bağlantı koparsa 15 sn'de bir yedek yenileme.
  useEffect(() => {
    if (current.startsWith('dm:')) {
      const nick = current.slice(3);
      setThread(null);
      loadDm(nick);
      const poll = setInterval(() => {
        loadDm(nick);
        loadConvs();
      }, 15_000);
      return () => clearInterval(poll);
    }
    stickBottom.current = true;
    load(current);
    const sub = supabase
      .channel(`chat-${current}`)
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'chat_messages', filter: `channel=eq.${current}` }, (payload) => {
        const m = payload.new as Message;
        setMessages((prev) => (prev.some((x) => x.id === m.id) ? prev : [...prev.slice(-199), m]));
      })
      .subscribe();
    const poll = setInterval(() => load(current), 15_000);
    return () => {
      clearInterval(poll);
      supabase.removeChannel(sub);
    };
  }, [current, load, loadDm, loadConvs]);

  async function send() {
    const body = text.trim();
    if (!body) return;
    setBusy(true);
    const { error } = isDm
      ? await supabase.rpc('send_dm', { p_nickname: peer, p_body: body })
      : await supabase.rpc('send_message', { p_channel: current, p_body: body });
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    setText('');
    if (isDm) {
      loadDm(peer);
      loadConvs();
    } else load(current);
  }

  async function toggleBlock() {
    if (!thread) return;
    const block = !thread.blocked;
    const go = async () => {
      const { error } = await supabase.rpc('block_player', { p_nickname: peer, p_block: block });
      setToast({ id: Date.now(), text: error ? errorText(error) : block ? t('{n} engellendi', { n: peer }) : t('{n} engeli kaldırıldı', { n: peer }), tone: error ? 'error' : 'reward' });
      if (!error) {
        loadDm(peer);
        loadConvs();
      }
    };
    if (!block) return go();
    Alert.alert(t('{n} engellensin mi?', { n: peer }), t('Sana özel mesaj gönderemez. İstediğin zaman engeli kaldırabilirsin.'), [
      { text: t('Vazgeç'), style: 'cancel' },
      { text: t('Engelle'), style: 'destructive', onPress: go },
    ]);
  }

  // Gelen özel mesaja uzun basınca: şikayet et (moderatör yalnızca bu mesajı ve öncesindeki 3 mesajı görür)
  function dmMenu(m: Dm) {
    if (m.mine) return;
    const report = (reason: string) => async () => {
      const { error } = await supabase.rpc('report_dm', { p_message: m.id, p_reason: reason });
      setToast({ id: Date.now(), text: error ? errorText(error) : t('Şikayetin alındı'), tone: error ? 'error' : 'reward' });
    };
    Alert.alert(t('Şikayet et'), t('Bu mesaj moderatörlere gönderilir. Neden şikayet ediyorsun?'), [
      { text: t('Hakaret / taciz'), onPress: report('hakaret') },
      { text: t('Dolandırıcılık'), onPress: report('dolandırıcılık') },
      { text: t('Spam'), onPress: report('spam') },
      { text: t('Vazgeç'), style: 'cancel' },
    ]);
  }

  if (!player) return null;
  const cur = channels.find((c) => c.key === current);
  // Profilden gelinen kişiyle henüz yazışma yoksa listede geçici olarak gösterilir
  const convList = isDm && !convs.some((c) => c.nickname.toLowerCase() === peer.toLowerCase())
    ? [{ nickname: peer, premium: false, last_body: '', last_at: '', last_mine: false, unread: 0, blocked: false }, ...convs]
    : convs;
  const cantWrite = isDm && !!thread && (thread.blocked || thread.blocked_me);
  const staff = player.role === 'admin' || player.role === 'moderator';

  async function call(fn: string, args: Record<string, unknown>, ok: string) {
    const { error } = await supabase.rpc(fn, args);
    setToast({ id: Date.now(), text: error ? errorText(error) : ok, tone: error ? 'error' : 'reward' });
    if (!error) load(current);
  }

  // Mesaja uzun basınca: şikayet; yöneticiye ayrıca silme ve susturma
  function messageMenu(m: Message) {
    if (m.player_id === player?.id && !staff) return;
    const buttons: { text: string; style?: 'cancel' | 'destructive'; onPress?: () => void }[] = [];
    if (m.player_id !== player?.id) {
      buttons.push({ text: t('Şikayet et'), onPress: () => call('report_message', { p_message: m.id, p_reason: null }, t('Şikayetin alındı')) });
    }
    if (staff) {
      buttons.push({ text: t('Mesajı sil'), style: 'destructive', onPress: () => call('mod_delete_message', { p_message: m.id }, t('Mesaj silindi')) });
      if (m.player_id !== player?.id) {
        buttons.push({ text: t('1 saat sustur'), onPress: () => call('mod_mute', { p_nickname: m.nickname, p_minutes: 60, p_reason: 'sohbet' }, t('{n} 1 saat susturuldu', { n: m.nickname })) });
        buttons.push({ text: t('24 saat sustur'), onPress: () => call('mod_mute', { p_nickname: m.nickname, p_minutes: 1440, p_reason: 'sohbet' }, t('{n} 24 saat susturuldu', { n: m.nickname })) });
      }
    }
    buttons.push({ text: t('Vazgeç'), style: 'cancel' });
    Alert.alert(m.nickname, m.body, buttons);
  }

  const subtitle = isDm ? t('{n} ile özel mesaj', { n: peer }) : cur ? t('{c} kanalı', { c: cur.label }) : t('Dünya kanalı');

  return (
    <View style={{ flex: 1 }}>
      <Screen section="sohbet" title={t('Sohbet')} subtitle={subtitle} scroll={false}>
        <KeyboardAvoidingView behavior="height" style={styles.cols}>
          <ScrollView style={{ width: 180, flexGrow: 0 }} contentContainerStyle={{ gap: 6, paddingBottom: 8 }}>
            {channels.map((c) => (
              <Pressable
                key={c.key}
                accessibilityRole="tab"
                accessibilityState={{ selected: current === c.key }}
                onPress={() => setCurrent(c.key)}
                style={[styles.channel, current === c.key && { borderColor: c.color, backgroundColor: colors.panel }]}>
                <Text style={[styles.channelText, { color: current === c.key ? c.color : colors.muted }]} numberOfLines={1}>
                  {c.label}
                </Text>
              </Pressable>
            ))}
            <Text style={styles.section}>{t('ÖZEL MESAJLAR')}</Text>
            {convList.length === 0 ? (
              <Text style={styles.small}>{t('Birine yazmak için adına dokun, profilinde "Mesaj gönder"e bas.')}</Text>
            ) : null}
            {convList.map((c) => {
              const key = `dm:${c.nickname}`;
              const sel = current.toLowerCase() === key.toLowerCase();
              return (
                <Pressable
                  key={key}
                  accessibilityRole="tab"
                  accessibilityState={{ selected: sel }}
                  accessibilityLabel={c.unread ? t('{n}, {u} okunmamış', { n: c.nickname, u: c.unread }) : c.nickname}
                  onPress={() => setCurrent(key)}
                  style={[styles.conv, sel && { borderColor: colors.friend, backgroundColor: colors.panel }]}>
                  <View style={{ flex: 1 }}>
                    <Text style={[styles.channelText, { color: c.blocked ? colors.faint : sel ? colors.friend : colors.text }]} numberOfLines={1}>
                      {c.premium ? '★ ' : ''}
                      {c.nickname}
                    </Text>
                    {c.last_body ? (
                      <Text style={[styles.preview, c.unread ? { color: colors.text } : null]} numberOfLines={1}>
                        {c.blocked ? t('Engellendi') : `${c.last_mine ? t('Sen: ') : ''}${c.last_body}`}
                      </Text>
                    ) : null}
                  </View>
                  {c.unread > 0 ? (
                    <View style={styles.badge}>
                      <Text style={styles.badgeText}>{c.unread > 99 ? '99+' : c.unread}</Text>
                    </View>
                  ) : null}
                </Pressable>
              );
            })}
            <Text style={styles.small}>{t('Partine, orduna ya da devletine katıldıkça yeni kanallar açılır. Uygunsuz mesaja uzun basıp şikayet et.')}</Text>
          </ScrollView>

          <View style={styles.chat}>
            {isDm ? (
              <View style={styles.dmHead}>
                <Pressable accessibilityRole="link" onPress={() => router.navigate({ pathname: '/oyuncu/[nick]', params: { nick: peer } })} style={{ flex: 1, minHeight: 40, justifyContent: 'center' }}>
                  <Text style={[styles.channelText, { color: colors.friend, fontSize: 14 }]} numberOfLines={1}>
                    {peer} <Text style={styles.time}>{t('profili ›')}</Text>
                  </Text>
                </Pressable>
                {thread ? (
                  <Pressable accessibilityRole="button" onPress={toggleBlock} style={styles.blockBtn}>
                    <Text style={{ color: thread.blocked ? colors.friend : colors.enemy, fontWeight: '800', fontSize: 12 }}>
                      {thread.blocked ? t('Engeli kaldır') : t('Engelle')}
                    </Text>
                  </Pressable>
                ) : null}
              </View>
            ) : null}
            <ScrollView
              ref={scrollRef}
              style={{ flex: 1 }}
              contentContainerStyle={{ padding: 10, gap: 6 }}
              onContentSizeChange={() => {
                if (stickBottom.current) scrollRef.current?.scrollToEnd({ animated: false });
              }}>
              {isDm ? (
                !thread ? (
                  <Text style={styles.small}>{t('Yükleniyor…')}</Text>
                ) : (
                  <>
                    {hasOlder ? (
                      <Pressable accessibilityRole="button" onPress={loadOlder} style={styles.older}>
                        <Text style={{ color: colors.money, fontWeight: '800', fontSize: 12 }}>{t('Daha eski mesajlar')}</Text>
                      </Pressable>
                    ) : null}
                    {thread.items.length === 0 ? <Text style={styles.small}>{t('Henüz mesaj yok. İlk mesajı sen yaz.')}</Text> : null}
                    {thread.items.map((m) => (
                      <Pressable key={m.id} onLongPress={() => dmMenu(m)} delayLongPress={350} style={[styles.msg, m.mine && styles.msgMine]}>
                        <Text style={styles.body}>{m.body}</Text>
                        <Text style={[styles.time, { alignSelf: 'flex-end' }]}>
                          {timeOf(m.at)}
                          {m.mine ? (m.read ? `  ${t('görüldü')}` : '  ✓') : ''}
                        </Text>
                      </Pressable>
                    ))}
                  </>
                )
              ) : (
                <>
                  {messages.length === 0 ? <Text style={styles.small}>{t('Henüz mesaj yok. İlk mesajı sen yaz.')}</Text> : null}
                  {messages.map((m) => {
                    const mine = m.player_id === player.id;
                    return (
                      <Pressable key={m.id} onLongPress={() => messageMenu(m)} delayLongPress={350} style={[styles.msg, mine && styles.msgMine]}>
                        <Pressable accessibilityRole="link" onPress={() => router.navigate({ pathname: '/oyuncu/[nick]', params: { nick: m.nickname } })}>
                          <Text style={[styles.nick, { color: mine ? colors.friend : cur?.color ?? colors.money }]}>
                            {m.nickname} <Text style={styles.time}>{timeOf(m.created_at)}</Text>
                          </Text>
                        </Pressable>
                        <Text style={styles.body}>{m.body}</Text>
                      </Pressable>
                    );
                  })}
                </>
              )}
            </ScrollView>
            {cantWrite ? (
              <View style={styles.inputRow}>
                <Text style={[styles.small, { flex: 1, alignSelf: 'center', fontSize: 12 }]}>
                  {thread?.blocked ? t('Bu oyuncuyu engelledin. Yazmak için engeli kaldır.') : t('Bu oyuncu mesajlarını kabul etmiyor.')}
                </Text>
              </View>
            ) : (
              <View style={styles.inputRow}>
                <TextInput
                  accessibilityLabel={t('Mesaj')}
                  value={text}
                  onChangeText={setText}
                  placeholder={isDm ? t('{n} kişisine yaz…', { n: peer }) : t('Mesaj yaz…')}
                  placeholderTextColor={colors.faint}
                  maxLength={isDm ? 500 : 300}
                  onSubmitEditing={send}
                  returnKeyType="send"
                  style={styles.input}
                />
                <Pressable accessibilityRole="button" accessibilityLabel={t('Gönder')} disabled={busy || !text.trim()} onPress={send} style={[styles.send, (busy || !text.trim()) && { opacity: 0.5 }]}>
                  <Text style={styles.sendText}>{t('Gönder')}</Text>
                </Pressable>
              </View>
            )}
          </View>
        </KeyboardAvoidingView>
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flex: 1, flexDirection: 'row', gap: 10 },
  channel: { minHeight: 44, borderRadius: 12, borderWidth: 2, borderColor: colors.line, justifyContent: 'center', paddingHorizontal: 10 },
  channelText: { fontWeight: '800', fontSize: 13 },
  small: { color: colors.faint, fontSize: 11 },
  section: { color: colors.muted, fontSize: 10.5, fontWeight: '800', letterSpacing: 0.5, marginTop: 6 },
  conv: { minHeight: 48, borderRadius: 12, borderWidth: 2, borderColor: colors.line, flexDirection: 'row', alignItems: 'center', gap: 6, paddingHorizontal: 10, paddingVertical: 4 },
  preview: { color: colors.faint, fontSize: 11 },
  badge: { minWidth: 20, height: 20, borderRadius: 10, paddingHorizontal: 5, backgroundColor: colors.friend, alignItems: 'center', justifyContent: 'center' },
  badgeText: { color: '#06202F', fontSize: 11, fontWeight: '900' },
  dmHead: { flexDirection: 'row', alignItems: 'center', gap: 8, paddingHorizontal: 10, paddingVertical: 4, borderBottomWidth: 1, borderBottomColor: colors.line },
  blockBtn: { minHeight: 36, paddingHorizontal: 12, borderRadius: 10, backgroundColor: colors.panelAlt, justifyContent: 'center' },
  older: { alignSelf: 'center', minHeight: 36, paddingHorizontal: 14, borderRadius: 10, backgroundColor: colors.panelAlt, justifyContent: 'center' },
  chat: { flex: 1, backgroundColor: colors.panel, borderRadius: 14, overflow: 'hidden' },
  msg: { backgroundColor: colors.panelAlt, borderRadius: 10, paddingHorizontal: 10, paddingVertical: 6, maxWidth: '85%', alignSelf: 'flex-start' },
  msgMine: { alignSelf: 'flex-end', backgroundColor: '#1F4A40' },
  nick: { fontWeight: '800', fontSize: 12 },
  time: { color: colors.faint, fontWeight: '600', fontSize: 10 },
  body: { color: colors.text, fontSize: 14 },
  inputRow: { flexDirection: 'row', gap: 8, padding: 8, borderTopWidth: 1, borderTopColor: colors.line },
  input: { flex: 1, minHeight: 44, borderRadius: 10, backgroundColor: colors.bg, color: colors.text, paddingHorizontal: 12, fontSize: 14 },
  send: { minHeight: 44, paddingHorizontal: 16, borderRadius: 10, backgroundColor: colors.money, alignItems: 'center', justifyContent: 'center' },
  sendText: { color: '#06202F', fontWeight: '900' },
});
