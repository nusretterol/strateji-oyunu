import { router, useFocusEffect, useLocalSearchParams } from 'expo-router';
import { useCallback, useEffect, useState } from 'react';
import { Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { GameButton, Loading, Panel, PanelTitle } from '@/components/ui';
import { timeAgo } from '@/features/Headlines';
import { formatAmount, formatMoney } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import { formatDuration, useNow } from '@/game/useNow';
import { t, trName } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

export type ArticleCard = {
  id: number;
  title: string;
  excerpt: string;
  author: string;
  paper: string;
  paper_id: number;
  state: string | null;
  likes: number;
  comments: number;
  at: string;
  liked: boolean;
};
type Paper = { id: number; name: string; description: string | null; subscribers: number; owner: string; mine: boolean; subscribed: boolean; articles: number };
type Awards = {
  week_gold: number;
  min_likes: number;
  like_gold: Record<'10' | '25' | '50', number>;
  ends_at: string;
  last: { id: number | null; title: string; paper: string; likes: number; gold: number; author: string } | null;
  leader: { id: number; title: string; likes: number; author: string; paper: string } | null;
};
type PaperInfo = { paper: Paper | null; cost: number; min_level: number; cooldown_sec: number; my_level: number; next_article_at: string | null };

type Tab = 'top' | 'new' | 'state' | 'subs' | 'mine' | 'paper';
const tabLabels: Record<Exclude<Tab, 'paper'>, string> = { top: 'Öne çıkanlar', new: 'En yeni', state: 'Devletim', subs: 'Aboneliklerim', mine: 'Gazetem' };
const emptyText: Record<Tab, string> = {
  top: 'Son üç günde makale yok. İlk makaleyi sen yaz.',
  new: 'Henüz makale yok. İlk makaleyi sen yaz.',
  state: 'Devletinde henüz makale yazılmadı.',
  subs: 'Abone olduğun gazete yok. Beğendiğin bir makalenin gazetesine abone ol, yeni yazıları bildirim olarak al.',
  mine: 'Henüz makale yayımlamadın.',
  paper: 'Bu gazetede henüz makale yok.',
};

// Gazeteler: oyuncuların yazdığı makaleler, beğeniler ve abonelikler. Siyasetin sesi burada çıkar.
export default function Gazete() {
  const { paper: paperParam } = useLocalSearchParams<{ paper?: string }>();
  const [tab, setTab] = useState<Tab>(paperParam ? 'paper' : 'top');
  const [items, setItems] = useState<ArticleCard[] | null>(null);
  const [more, setMore] = useState(false);
  const [stateName, setStateName] = useState<string | null>(null);
  const [failed, setFailed] = useState(false);
  const [mine, setMine] = useState<PaperInfo | null>(null);
  const [viewed, setViewed] = useState<Paper | null>(null);
  const [awards, setAwards] = useState<Awards | null>(null);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);
  const notify = useCallback((text: string, tone: 'reward' | 'error') => setToast({ id: Date.now(), text, tone }), []);

  useEffect(() => {
    if (paperParam) setTab('paper');
  }, [paperParam]);

  const loadMine = useCallback(async () => {
    const { data } = await supabase.rpc('newspaper_info');
    if (data) setMine(data as PaperInfo);
  }, []);

  const load = useCallback(
    async (offset = 0) => {
      setFailed(false);
      if (offset === 0) setItems(null);
      let kind: string = tab;
      let paperId: number | null = null;
      if (tab === 'mine') {
        const { data } = await supabase.rpc('newspaper_info');
        const info = data as PaperInfo | null;
        setMine(info);
        if (!info?.paper) {
          setItems([]);
          return;
        }
        kind = 'paper';
        paperId = info.paper.id;
      } else if (tab === 'paper') {
        const { data } = await supabase.rpc('newspaper_info', { p_newspaper: Number(paperParam) });
        const p = (data as PaperInfo | null)?.paper ?? null;
        setViewed(p);
        kind = 'paper';
        paperId = Number(paperParam);
      }
      if (tab === 'top' && offset === 0) supabase.rpc('newspaper_awards').then(({ data: a }) => setAwards((a as Awards | null) ?? null));
      const { data, error } = await supabase.rpc('articles_feed', { p_kind: kind, p_newspaper: paperId, p_offset: offset });
      if (error) {
        setFailed(true);
        return;
      }
      const r = data as { items: ArticleCard[]; state: string | null };
      setStateName(r.state);
      setItems((prev) => (offset === 0 ? r.items : [...(prev ?? []), ...r.items]));
      setMore(r.items.length >= 20);
    },
    [tab, paperParam],
  );

  useFocusEffect(
    useCallback(() => {
      load(0);
    }, [load]),
  );

  async function toggleSub(p: Paper) {
    const { error } = await supabase.rpc('subscribe_newspaper', { p_newspaper: p.id, p_on: !p.subscribed });
    if (error) return notify(errorText(error), 'error');
    notify(p.subscribed ? t('{n} aboneliğin bitti', { n: p.name }) : t('{n} gazetesine abone oldun', { n: p.name }), 'reward');
    load(0);
  }

  const subtitle =
    tab === 'paper' && viewed
      ? t('{n} · {s} abone', { n: viewed.name, s: viewed.subscribers })
      : tab === 'state' && stateName
        ? t('{s} gündemi', { s: trName(stateName) })
        : t('Oyuncuların kaleminden');

  return (
    <View style={{ flex: 1 }}>
      <Screen section="sohbet" title={t('Gazete')} subtitle={subtitle}>
        <View style={styles.tabs}>
          {(['top', 'new', 'state', 'subs', 'mine'] as const).map((tb) => (
            <Pressable
              key={tb}
              accessibilityRole="tab"
              accessibilityState={{ selected: tab === tb }}
              onPress={() => setTab(tb)}
              style={[styles.tab, tab === tb && styles.tabActive]}>
              <Text style={[styles.tabText, tab === tb && { color: colors.money }]}>{t(tabLabels[tb])}</Text>
            </Pressable>
          ))}
          {tab === 'paper' && viewed ? (
            <View style={[styles.tab, styles.tabActive]} accessibilityRole="tab" accessibilityState={{ selected: true }}>
              <Text style={[styles.tabText, { color: colors.money }]} numberOfLines={1}>
                {viewed.name}
              </Text>
            </View>
          ) : null}
        </View>

        {tab === 'paper' && viewed ? (
          <Panel style={styles.paperHead}>
            <View style={{ flex: 1, gap: 2 }}>
              <Text style={styles.paperName}>{viewed.name}</Text>
              <Pressable accessibilityRole="link" onPress={() => router.navigate({ pathname: '/oyuncu/[nick]', params: { nick: viewed.owner } })}>
                <Text style={styles.muted}>
                  {t('Sahibi: {o}', { o: viewed.owner })} · {t('{s} abone', { s: viewed.subscribers })} · {t('{a} makale', { a: viewed.articles })}
                </Text>
              </Pressable>
              {viewed.description ? <Text style={styles.body}>{viewed.description}</Text> : null}
            </View>
            {!viewed.mine ? (
              <GameButton tone={viewed.subscribed ? 'xp' : 'friend'} label={viewed.subscribed ? t('Abonelikten çık') : t('Abone ol')} onPress={() => toggleSub(viewed)} />
            ) : null}
          </Panel>
        ) : null}

        {tab === 'top' && awards ? <AwardsPanel a={awards} /> : null}

        {tab === 'mine' ? <MyPaper info={mine} onChanged={() => load(0)} notify={notify} reloadInfo={loadMine} /> : null}

        {!items ? (
          <Loading failed={failed} onRetry={() => load(0)} color={colors.money} />
        ) : tab === 'mine' && !mine?.paper ? null : (
          <>
            {tab === 'mine' ? <Text style={styles.section}>{t('YAYIMLADIKLARIN')}</Text> : null}
            {items.length === 0 ? (
              <Panel>
                <Text style={styles.muted}>{t(emptyText[tab])}</Text>
              </Panel>
            ) : (
              <View style={styles.grid}>
                {items.map((a) => (
                  <ArticleTile key={a.id} a={a} />
                ))}
              </View>
            )}
            {more ? <GameButton tone="xp" label={t('Daha fazla')} onPress={() => load(items.length)} style={{ alignSelf: 'center', minWidth: 180 }} /> : null}
          </>
        )}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

export function ArticleTile({ a }: { a: ArticleCard }) {
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={t('{t}, {p} gazetesinden', { t: a.title, p: a.paper })}
      onPress={() => router.navigate({ pathname: '/makale/[id]', params: { id: String(a.id) } })}
      style={({ pressed }) => [styles.tile, pressed && { backgroundColor: colors.panelAlt }]}>
      <Text style={styles.tileTitle} numberOfLines={2}>
        {a.title}
      </Text>
      <Text style={styles.muted} numberOfLines={3}>
        {a.excerpt}
      </Text>
      <View style={{ flex: 1 }} />
      <View style={styles.rowBetween}>
        <Text style={styles.small} numberOfLines={1}>
          {a.paper} · {a.author} · {timeAgo(a.at)}
        </Text>
        <Text style={[styles.small, { color: a.liked ? colors.enemy : colors.muted, fontWeight: '800' }]}>
          ♥ {a.likes} · 💬 {a.comments}
        </Text>
      </View>
    </Pressable>
  );
}

// Haftanın makalesi: geçen haftanın kazananı, bu haftanın lideri ve beğeni ödülleri
function AwardsPanel({ a }: { a: Awards }) {
  const now = useNow();
  const open = (id: number) => router.navigate({ pathname: '/makale/[id]', params: { id: String(id) } });
  return (
    <Panel style={styles.awards}>
      <View style={{ flex: 1, gap: 4 }}>
        <Text style={[styles.bold, { color: colors.gold }]}>🏅 {t('Haftanın makalesi · {g} altın', { g: a.week_gold })}</Text>
        {a.leader ? (
          <Pressable accessibilityRole="link" onPress={() => open(a.leader!.id)} style={styles.awardLink}>
            <Text style={styles.muted} numberOfLines={1}>
              {t('Bu hafta önde: {t} · {u} · ♥ {l}', { t: a.leader.title, u: a.leader.author, l: a.leader.likes })}
            </Text>
          </Pressable>
        ) : (
          <Text style={styles.muted}>{t('Bu hafta henüz makale yok.')}</Text>
        )}
        {a.last?.id ? (
          <Pressable accessibilityRole="link" onPress={() => open(a.last!.id!)} style={styles.awardLink}>
            <Text style={styles.small} numberOfLines={1}>
              {t('Geçen haftanın kazananı: {t} · {u} (+{g} altın)', { t: a.last.title, u: a.last.author, g: a.last.gold })}
            </Text>
          </Pressable>
        ) : null}
      </View>
      <View style={{ alignItems: 'flex-end', gap: 4 }}>
        <Text style={styles.small}>{t('Bitimine {t}', { t: formatDuration(Math.max(0, new Date(a.ends_at).getTime() - now)) })}</Text>
        <Text style={styles.small}>{t('En az {n} beğeni gerekir', { n: a.min_likes })}</Text>
        <Text style={[styles.small, { color: colors.gold }]}>
          {t('Beğeni ödülü: 10 → {a} · 25 → {b} · 50 → {c} altın', { a: a.like_gold['10'], b: a.like_gold['25'], c: a.like_gold['50'] })}
        </Text>
      </View>
    </Panel>
  );
}

// "Gazetem" sekmesi: gazete yoksa kurma formu; varsa açıklama ve makale yazma formu
function MyPaper({ info, onChanged, notify, reloadInfo }: { info: PaperInfo | null; onChanged: () => void; notify: (t: string, tone: 'reward' | 'error') => void; reloadInfo: () => Promise<void> }) {
  const { player, refresh } = useGame();
  const now = useNow();
  const [name, setName] = useState('');
  const [desc, setDesc] = useState('');
  const [title, setTitle] = useState('');
  const [body, setBody] = useState('');
  const [busy, setBusy] = useState(false);

  useEffect(() => {
    setDesc(info?.paper?.description ?? '');
  }, [info?.paper?.description]);

  if (!info) return null;

  if (!info.paper) {
    const canAfford = (player?.money ?? 0) >= info.cost;
    async function create() {
      setBusy(true);
      const { error } = await supabase.rpc('create_newspaper', { p_name: name, p_description: desc || null });
      setBusy(false);
      if (error) return notify(errorText(error), 'error');
      notify(t('{n} gazeten kuruldu!', { n: name.trim() }), 'reward');
      setName('');
      await refresh();
      onChanged();
    }
    return (
      <View style={styles.cols}>
        <Panel style={{ flex: 1 }}>
          <PanelTitle>{t('Gazeteni kur')}</PanelTitle>
          <Text style={styles.muted}>
            {t('Kendi gazetende makale yayımla, oyuncuları abone et. Abonelerin her yeni yazında bildirim alır. Makale yazmak için en az {l}. seviye olmalısın.', { l: info.min_level })}
          </Text>
          <TextInput accessibilityLabel={t('Gazete adı')} value={name} onChangeText={setName} placeholder={t('Gazete adı')} placeholderTextColor={colors.faint} maxLength={40} style={styles.input} />
          <TextInput
            accessibilityLabel={t('Kısa açıklama')}
            value={desc}
            onChangeText={setDesc}
            placeholder={t('Kısa açıklama (isteğe bağlı)')}
            placeholderTextColor={colors.faint}
            maxLength={200}
            style={styles.input}
          />
          <GameButton
            tone="gold"
            label={t('Gazete kur · {m} para', { m: formatMoney(info.cost) })}
            onPress={create}
            disabled={busy || name.trim().length < 3 || !canAfford}
          />
          {!canAfford ? <Text style={[styles.small, { color: colors.enemy }]}>{t('Yeterli paran yok.')}</Text> : null}
        </Panel>
      </View>
    );
  }

  const p = info.paper;
  const nextAt = info.next_article_at ? new Date(info.next_article_at).getTime() : 0;
  const wait = Math.max(0, nextAt - now);
  const lowLevel = info.my_level < info.min_level;
  const ready = !lowLevel && wait === 0 && title.trim().length >= 3 && body.trim().length >= 20;

  async function saveDesc() {
    const { error } = await supabase.rpc('update_newspaper', { p_description: desc });
    notify(error ? errorText(error) : t('Açıklama kaydedildi'), error ? 'error' : 'reward');
    if (!error) reloadInfo();
  }

  async function publish() {
    setBusy(true);
    const { data, error } = await supabase.rpc('publish_article', { p_title: title, p_body: body });
    setBusy(false);
    if (error) return notify(errorText(error), 'error');
    setTitle('');
    setBody('');
    notify(t('Makalen yayımlandı'), 'reward');
    onChanged();
    router.navigate({ pathname: '/makale/[id]', params: { id: String(data) } });
  }

  return (
    <View style={styles.cols}>
      <Panel style={{ width: 260 }}>
        <PanelTitle>{p.name}</PanelTitle>
        <Text style={styles.muted}>
          {t('{s} abone', { s: p.subscribers })} · {t('{a} makale', { a: p.articles })}
        </Text>
        <TextInput
          accessibilityLabel={t('Kısa açıklama')}
          value={desc}
          onChangeText={setDesc}
          placeholder={t('Kısa açıklama (isteğe bağlı)')}
          placeholderTextColor={colors.faint}
          maxLength={200}
          multiline
          style={[styles.input, { minHeight: 64, textAlignVertical: 'top', paddingTop: 10 }]}
        />
        <GameButton tone="xp" label={t('Açıklamayı kaydet')} onPress={saveDesc} disabled={desc === (p.description ?? '')} />
      </Panel>
      <Panel style={{ flex: 1 }}>
        <PanelTitle right={<Text style={styles.small}>{body.length}/5000</Text>}>{t('Yeni makale')}</PanelTitle>
        <TextInput accessibilityLabel={t('Başlık')} value={title} onChangeText={setTitle} placeholder={t('Başlık')} placeholderTextColor={colors.faint} maxLength={80} style={styles.input} />
        <TextInput
          accessibilityLabel={t('Makale')}
          value={body}
          onChangeText={setBody}
          placeholder={t('Ne düşünüyorsun? Savaşlar, seçimler, kanunlar… (en az 20 karakter)')}
          placeholderTextColor={colors.faint}
          maxLength={5000}
          multiline
          style={[styles.input, { minHeight: 140, textAlignVertical: 'top', paddingTop: 10 }]}
        />
        {lowLevel ? (
          <Text style={[styles.small, { color: colors.enemy }]}>{t('Makale yazmak için en az {l}. seviye olmalısın.', { l: info.min_level })}</Text>
        ) : wait > 0 ? (
          <Text style={[styles.small, { color: colors.gold }]}>{t('Yeni makale için {t} bekle.', { t: formatDuration(wait) })}</Text>
        ) : null}
        <GameButton label={t('Yayımla')} onPress={publish} disabled={busy || !ready} />
        <Text style={styles.small}>{t('Makalen 10, 25 ve 50 beğenide altın kazandırır; haftanın en çok beğenilen makalesine ayrıca ödül var.')}</Text>
      </Panel>
    </View>
  );
}

const styles = StyleSheet.create({
  tabs: { flexDirection: 'row', gap: 6, flexWrap: 'wrap' },
  tab: {
    minHeight: 40,
    maxWidth: 220,
    paddingHorizontal: 14,
    borderRadius: radius.pill,
    borderWidth: 2,
    borderColor: colors.line,
    justifyContent: 'center',
  },
  tabActive: { borderColor: colors.money, backgroundColor: colors.panel },
  tabText: { color: colors.muted, fontWeight: '800', fontSize: 13 },
  cols: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  grid: { flexDirection: 'row', flexWrap: 'wrap', gap: 10 },
  tile: {
    width: '48.8%',
    minHeight: 132,
    backgroundColor: colors.panel,
    borderRadius: radius.md,
    padding: 12,
    gap: 4,
  },
  tileTitle: { color: colors.text, fontSize: 15, fontWeight: '800' },
  paperHead: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  awards: { flexDirection: 'row', alignItems: 'center', gap: 10, borderWidth: 1, borderColor: colors.gold },
  awardLink: { minHeight: 44, justifyContent: 'center' },
  paperName: { color: colors.text, fontSize: 18, fontWeight: '900' },
  section: { color: colors.muted, fontSize: 10.5, fontWeight: '800', letterSpacing: 0.5 },
  body: { color: colors.text, fontSize: 14 },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  rowBetween: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', gap: 6 },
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
