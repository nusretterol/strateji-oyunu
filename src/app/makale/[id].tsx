import { router, useFocusEffect, useLocalSearchParams } from 'expo-router';
import { useCallback, useState } from 'react';
import { Alert, Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { GameButton, Loading, Panel, PanelTitle } from '@/components/ui';
import { timeAgo } from '@/features/Headlines';
import { errorText, useGame } from '@/game/GameProvider';
import { t, trName } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

type Comment = { id: number; nickname: string; body: string; at: string; mine: boolean };
type Article = {
  id: number;
  title: string;
  body: string;
  author: string;
  paper: string;
  paper_id: number;
  state: string | null;
  likes: number;
  comments: number;
  at: string;
  liked: boolean;
  mine: boolean;
  subscribed: boolean;
  is_owner: boolean;
  comment_list: Comment[];
};

// Makale: gövde, beğeni, gazeteye abonelik ve yorumlar. Uygunsuz yazı ya da yoruma şikayet.
export default function Makale() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const { player } = useGame();
  const [a, setA] = useState<Article | null | undefined>(undefined);
  const [failed, setFailed] = useState(false);
  const [text, setText] = useState('');
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);
  const notify = (msg: string, tone: 'reward' | 'error') => setToast({ id: Date.now(), text: msg, tone });

  const load = useCallback(async () => {
    setFailed(false);
    const { data, error } = await supabase.rpc('article_get', { p_article: Number(id) });
    if (error) return setFailed(true);
    setA((data as Article | null) ?? null);
  }, [id]);

  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );

  async function like() {
    if (!a) return;
    const { data, error } = await supabase.rpc('like_article', { p_article: a.id, p_like: !a.liked });
    if (error) return notify(errorText(error), 'error');
    setA({ ...a, liked: !a.liked, likes: data as number });
  }

  async function subscribe() {
    if (!a) return;
    const { error } = await supabase.rpc('subscribe_newspaper', { p_newspaper: a.paper_id, p_on: !a.subscribed });
    if (error) return notify(errorText(error), 'error');
    notify(a.subscribed ? t('{n} aboneliğin bitti', { n: a.paper }) : t('{n} gazetesine abone oldun', { n: a.paper }), 'reward');
    setA({ ...a, subscribed: !a.subscribed });
  }

  async function send() {
    if (!a || !text.trim()) return;
    setBusy(true);
    const { error } = await supabase.rpc('comment_article', { p_article: a.id, p_body: text });
    setBusy(false);
    if (error) return notify(errorText(error), 'error');
    setText('');
    load();
  }

  function report(kind: 'article' | 'comment', target: number) {
    const go = (reason: string) => async () => {
      const { error } = await supabase.rpc('report_content', { p_kind: kind, p_target: target, p_reason: reason });
      notify(error ? errorText(error) : t('Şikayetin alındı'), error ? 'error' : 'reward');
    };
    Alert.alert(t('Şikayet et'), t('Moderatörler inceleyip gerekirse kaldırır. Neden şikayet ediyorsun?'), [
      { text: t('Hakaret / taciz'), onPress: go('hakaret') },
      { text: t('Spam'), onPress: go('spam') },
      { text: t('Uygunsuz içerik'), onPress: go('uygunsuz') },
      { text: t('Vazgeç'), style: 'cancel' },
    ]);
  }

  function deleteArticle() {
    if (!a) return;
    Alert.alert(t('Makale silinsin mi?'), t('Beğeniler ve yorumlar da silinir. Bu geri alınamaz.'), [
      { text: t('Vazgeç'), style: 'cancel' },
      {
        text: t('Sil'),
        style: 'destructive',
        onPress: async () => {
          const { error } = await supabase.rpc('delete_article', { p_article: a.id });
          if (error) return notify(errorText(error), 'error');
          router.back();
        },
      },
    ]);
  }

  // Yoruma uzun basınca: kendi yorumunu ya da kendi makalendeki yorumu sil; başkasınınkini şikayet et
  function commentMenu(c: Comment) {
    if (!a) return;
    const buttons: { text: string; style?: 'cancel' | 'destructive'; onPress?: () => void }[] = [];
    if (c.mine || a.mine) {
      buttons.push({
        text: t('Yorumu sil'),
        style: 'destructive',
        onPress: async () => {
          const { error } = await supabase.rpc('delete_comment', { p_comment: c.id });
          if (error) return notify(errorText(error), 'error');
          load();
        },
      });
    }
    if (!c.mine) buttons.push({ text: t('Şikayet et'), onPress: () => report('comment', c.id) });
    buttons.push({ text: t('Vazgeç'), style: 'cancel' });
    Alert.alert(c.nickname, c.body, buttons);
  }

  const openPlayer = (nick: string) => router.navigate({ pathname: '/oyuncu/[nick]', params: { nick } });

  return (
    <View style={{ flex: 1 }}>
      <Screen section="sohbet" title={t('Gazete')} subtitle={a ? a.paper : ''}>
        {a === undefined ? (
          <Loading failed={failed} onRetry={load} color={colors.money} />
        ) : a === null ? (
          <Panel>
            <Text style={styles.muted}>{t('Bu makale kaldırılmış ya da hiç yok.')}</Text>
            <GameButton tone="xp" label={t('Gazeteye dön')} onPress={() => router.navigate('/gazete')} />
          </Panel>
        ) : (
          <View style={styles.cols}>
            <Panel style={{ flex: 1, gap: 10 }}>
              <Text style={styles.title} accessibilityRole="header">
                {a.title}
              </Text>
              <View style={styles.meta}>
                <Pressable accessibilityRole="link" onPress={() => router.navigate({ pathname: '/gazete', params: { paper: String(a.paper_id) } })} style={styles.metaLink}>
                  <Text style={[styles.muted, { color: colors.money, fontWeight: '800' }]}>{a.paper} ›</Text>
                </Pressable>
                <Pressable accessibilityRole="link" onPress={() => openPlayer(a.author)} style={styles.metaLink}>
                  <Text style={[styles.muted, { color: colors.friend, fontWeight: '800' }]}>{a.author}</Text>
                </Pressable>
                <Text style={styles.small}>
                  {timeAgo(a.at)}
                  {a.state ? ` · ${trName(a.state)}` : ''}
                </Text>
              </View>
              <Text style={styles.body} selectable>
                {a.body}
              </Text>
              <View style={styles.actions}>
                <Pressable
                  accessibilityRole="button"
                  accessibilityState={{ selected: a.liked, disabled: a.mine }}
                  accessibilityLabel={a.liked ? t('Beğeniyi geri al, {n} beğeni', { n: a.likes }) : t('Beğen, {n} beğeni', { n: a.likes })}
                  disabled={a.mine}
                  onPress={like}
                  style={[styles.pill, a.liked && { borderColor: colors.enemy }]}>
                  <Text style={[styles.pillText, { color: a.liked ? colors.enemy : colors.muted }]}>♥ {a.likes}</Text>
                </Pressable>
                {!a.is_owner ? (
                  <Pressable accessibilityRole="button" onPress={subscribe} style={[styles.pill, a.subscribed && { borderColor: colors.money }]}>
                    <Text style={[styles.pillText, { color: a.subscribed ? colors.money : colors.muted }]}>{a.subscribed ? t('Abonesin ✓') : t('Gazeteye abone ol')}</Text>
                  </Pressable>
                ) : null}
                <View style={{ flex: 1 }} />
                {a.mine ? (
                  <Pressable accessibilityRole="button" onPress={deleteArticle} style={styles.pill}>
                    <Text style={[styles.pillText, { color: colors.enemy }]}>{t('Sil')}</Text>
                  </Pressable>
                ) : (
                  <Pressable accessibilityRole="button" onPress={() => report('article', a.id)} style={styles.pill}>
                    <Text style={[styles.pillText, { color: colors.faint }]}>{t('Şikayet et')}</Text>
                  </Pressable>
                )}
              </View>
            </Panel>

            <Panel style={{ width: 300, gap: 8 }}>
              <PanelTitle right={<Text style={styles.small}>{a.comments}</Text>}>{t('Yorumlar')}</PanelTitle>
              {a.comment_list.length === 0 ? <Text style={styles.small}>{t('Henüz yorum yok. İlk yorumu sen yaz.')}</Text> : null}
              {a.comment_list.map((c) => (
                <Pressable key={c.id} onLongPress={() => commentMenu(c)} delayLongPress={350} style={[styles.comment, c.mine && { backgroundColor: '#1F4A40' }]}>
                  <Pressable accessibilityRole="link" onPress={() => openPlayer(c.nickname)}>
                    <Text style={[styles.nick, { color: c.nickname === a.author ? colors.gold : c.mine ? colors.friend : colors.money }]}>
                      {c.nickname} <Text style={styles.small}>{timeAgo(c.at)}</Text>
                    </Text>
                  </Pressable>
                  <Text style={styles.commentBody}>{c.body}</Text>
                </Pressable>
              ))}
              {player ? (
                <View style={{ gap: 6 }}>
                  <TextInput
                    accessibilityLabel={t('Yorum')}
                    value={text}
                    onChangeText={setText}
                    placeholder={t('Yorum yaz…')}
                    placeholderTextColor={colors.faint}
                    maxLength={300}
                    multiline
                    style={[styles.input, { minHeight: 60, textAlignVertical: 'top', paddingTop: 10 }]}
                  />
                  <GameButton label={t('Gönder')} onPress={send} disabled={busy || !text.trim()} />
                  <Text style={styles.small}>{t('Uygunsuz yoruma uzun basıp şikayet et.')}</Text>
                </View>
              ) : null}
            </Panel>
          </View>
        )}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  title: { color: colors.text, fontSize: 22, fontWeight: '900' },
  meta: { flexDirection: 'row', alignItems: 'center', gap: 10, flexWrap: 'wrap' },
  metaLink: { minHeight: 44, justifyContent: 'center' },
  body: { color: colors.text, fontSize: 15, lineHeight: 22 },
  actions: { flexDirection: 'row', alignItems: 'center', gap: 8, flexWrap: 'wrap' },
  pill: { minHeight: 44, paddingHorizontal: 14, borderRadius: radius.pill, borderWidth: 2, borderColor: colors.line, justifyContent: 'center' },
  pillText: { fontWeight: '800', fontSize: 13 },
  comment: { backgroundColor: colors.panelAlt, borderRadius: 10, paddingHorizontal: 10, paddingVertical: 6 },
  nick: { fontWeight: '800', fontSize: 12 },
  commentBody: { color: colors.text, fontSize: 13 },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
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
