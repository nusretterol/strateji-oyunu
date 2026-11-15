import { router } from 'expo-router';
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
  const [channels, setChannels] = useState<Channel[]>([]);
  const [current, setCurrent] = useState('world');
  const [messages, setMessages] = useState<Message[]>([]);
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

  const load = useCallback(async (ch: string) => {
    const { data, error } = await supabase.rpc('chat_history', { p_channel: ch });
    if (!error) setMessages((data as Message[]) ?? []);
  }, []);

  // Kanal açıkken yeni mesajlar anlık gelir; bağlantı koparsa 15 sn'de bir yedek yenileme.
  useEffect(() => {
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
  }, [current, load]);

  async function send() {
    const body = text.trim();
    if (!body) return;
    setBusy(true);
    const { error } = await supabase.rpc('send_message', { p_channel: current, p_body: body });
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    setText('');
    load(current);
  }

  if (!player) return null;
  const cur = channels.find((c) => c.key === current);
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

  return (
    <View style={{ flex: 1 }}>
      <Screen section="sohbet" title={t('Sohbet')} subtitle={cur ? t('{c} kanalı', { c: cur.label }) : t('Dünya kanalı')} scroll={false}>
        <KeyboardAvoidingView behavior="height" style={styles.cols}>
          <View style={{ width: 160, gap: 6 }}>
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
            <Text style={styles.small}>{t('Partine, orduna ya da devletine katıldıkça yeni kanallar açılır. Uygunsuz mesaja uzun basıp şikayet et.')}</Text>
          </View>

          <View style={styles.chat}>
            <ScrollView
              ref={scrollRef}
              style={{ flex: 1 }}
              contentContainerStyle={{ padding: 10, gap: 6 }}
              onContentSizeChange={() => scrollRef.current?.scrollToEnd({ animated: false })}>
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
            </ScrollView>
            <View style={styles.inputRow}>
              <TextInput
                accessibilityLabel={t('Mesaj')}
                value={text}
                onChangeText={setText}
                placeholder={t('Mesaj yaz…')}
                placeholderTextColor={colors.faint}
                maxLength={300}
                onSubmitEditing={send}
                returnKeyType="send"
                style={styles.input}
              />
              <Pressable accessibilityRole="button" accessibilityLabel={t('Gönder')} disabled={busy || !text.trim()} onPress={send} style={[styles.send, (busy || !text.trim()) && { opacity: 0.5 }]}>
                <Text style={styles.sendText}>{t('Gönder')}</Text>
              </Pressable>
            </View>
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
