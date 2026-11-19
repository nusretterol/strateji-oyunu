import { useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { ActivityIndicator, Alert, Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { GameButton, Panel, PanelTitle } from '@/components/ui';
import { formatAmount, formatGold, formatGoldInt } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

type Overview = {
  my_role: 'moderator' | 'admin';
  stats: { players: number; online_15m: number; active_24h: number; money: number; gold: number; banned: number };
  reports: { report_id: number; message_id: number; body: string; channel: string; author: string; count: number; reasons: string[] | null }[];
  actions: { at: string; action: string; details: Record<string, unknown> | null; admin: string | null; target: string | null }[];
  config: { key: string; value: number; note: string | null }[];
};
type DmReport = {
  report_id: number;
  message_id: number;
  author: string;
  reporter: string;
  body: string;
  at: string;
  reason: string | null;
  context: { body: string; at: string }[];
};
type ContentReport = {
  report_id: number;
  kind: 'article' | 'comment';
  target_id: number;
  count: number;
  author: string | null;
  title: string | null;
  body: string | null;
  reasons: string[] | null;
};
type Feedback = { id: number; kind: 'bug' | 'idea' | 'other'; body: string; app_info: string | null; at: string; nickname: string | null };
type ClientError = {
  id: number;
  message: string;
  stack: string | null;
  context: { screen?: string; platform?: string; version?: string; update?: string; fatal?: boolean };
  count: number;
  players: number;
  last_seen: string;
  first_player: string | null;
};
type PlayerFile = {
  nickname: string;
  is_bot?: boolean;
  role: string;
  level: number;
  money: number;
  gold: number;
  energy: number;
  created_at: string;
  muted_until: string | null;
  banned_until: string | null;
  ban_reason: string | null;
  region: string;
  last_seen: string | null;
  reports_against: number;
  ledger: { at: string; currency: string; amount: number; reason: string; balance: number }[];
  linked: { nickname: string; same: 'ip' | 'cihaz' }[];
};

type Tab = 'genel' | 'oyuncu' | 'ayarlar';
const actionNames: Record<string, string> = {
  delete_message: 'mesaj sildi',
  dismiss_report: 'şikayeti kapattı',
  delete_dm: 'özel mesaj sildi',
  account_deleted: 'hesabını sildi (oyuncu)',
  apply_preset: 'ayar paketi uyguladı',
  season_reset: 'sezonu sıfırladı',
  announcement: 'duyuru yayımladı',
  create_event: 'etkinlik başlattı',
  end_event: 'etkinliği bitirdi',
  delete_article: 'makale sildi',
  delete_comment: 'yorum sildi',
  dismiss_content_report: 'yazı şikayetini kapattı',
  dismiss_dm_report: 'özel mesaj şikayetini kapattı',
  mute: 'susturdu',
  unmute: 'susturmayı kaldırdı',
  ban: 'banladı',
  unban: 'banı kaldırdı',
  grant_balance: 'bakiye verdi',
  refill_energy: 'enerji doldurdu',
  set_role: 'rol verdi',
  set_config: 'ayar değiştirdi',
};

function dt(iso: string | null) {
  if (!iso) return '—';
  return new Date(iso).toLocaleString('tr-TR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' });
}

export default function Yonetim() {
  const { player, refresh } = useGame();
  const [tab, setTab] = useState<Tab>('genel');
  const [data, setData] = useState<Overview | null>(null);
  const [dmReports, setDmReports] = useState<DmReport[]>([]);
  const [contentReports, setContentReports] = useState<ContentReport[]>([]);
  const [feedback, setFeedback] = useState<Feedback[]>([]);
  const [clientErrors, setClientErrors] = useState<ClientError[]>([]);
  const [preset, setPreset] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);

  const load = useCallback(async () => {
    const [{ data: d, error }, dm, cr, fb, ce, pr] = await Promise.all([supabase.rpc('mod_overview'), supabase.rpc('mod_dm_reports'), supabase.rpc('mod_content_reports'), supabase.rpc('mod_feedback'), supabase.rpc('mod_client_errors'), supabase.rpc('admin_current_preset')]);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    setData(d as Overview);
    setDmReports((dm.data as DmReport[] | null) ?? []);
    setContentReports((cr.data as ContentReport[] | null) ?? []);
    setFeedback((fb.data as Feedback[] | null) ?? []);
    setClientErrors((ce.data as ClientError[] | null) ?? []);
    setPreset((pr.data as string | null) ?? null);
  }, []);

  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );

  const run = useCallback(
    async (fn: string, args: Record<string, unknown>, ok: string) => {
      setBusy(true);
      const { error } = await supabase.rpc(fn, args);
      setBusy(false);
      setToast({ id: Date.now(), text: error ? errorText(error) : ok, tone: error ? 'error' : 'reward' });
      if (!error) await Promise.all([load(), refresh()]);
      return !error;
    },
    [load, refresh],
  );

  if (!player || (player.role !== 'admin' && player.role !== 'moderator')) {
    return (
      <Screen section="yonetim" title="Yönetim" subtitle="Yetki gerekli">
        <Panel>
          <Text style={styles.muted}>Bu ekran yalnız yöneticiler içindir.</Text>
        </Panel>
      </Screen>
    );
  }
  const admin = player.role === 'admin';
  const tabs: Tab[] = admin ? ['genel', 'oyuncu', 'ayarlar'] : ['genel', 'oyuncu'];

  return (
    <View style={{ flex: 1 }}>
      <Screen section="yonetim" title="Yönetim" subtitle={admin ? 'Yönetici' : 'Moderatör'}>
        <View style={styles.tabs}>
          {tabs.map((t) => (
            <Pressable
              key={t}
              accessibilityRole="tab"
              accessibilityState={{ selected: tab === t }}
              onPress={() => setTab(t)}
              style={[styles.tab, tab === t && styles.tabActive]}>
              <Text style={[styles.tabText, tab === t && { color: colors.enemy }]}>
                {t === 'genel' ? `Genel${data && data.reports.length + dmReports.length + contentReports.length ? ` · ${data.reports.length + dmReports.length + contentReports.length} şikayet` : ''}` : t === 'oyuncu' ? 'Oyuncu' : 'Oyun ayarları'}
              </Text>
            </Pressable>
          ))}
        </View>
        {!data ? (
          <ActivityIndicator color={colors.enemy} />
        ) : tab === 'genel' ? (
          <General data={data} dmReports={dmReports} contentReports={contentReports} feedback={feedback} clientErrors={clientErrors} busy={busy} run={run} />
        ) : tab === 'oyuncu' ? (
          <PlayerTab admin={admin} busy={busy} run={run} notify={(t, tone) => setToast({ id: Date.now(), text: t, tone })} />
        ) : (
          <ConfigTab data={data} busy={busy} run={run} preset={preset} />
        )}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

type Run = (fn: string, args: Record<string, unknown>, ok: string) => Promise<boolean>;

// Süreli etkinlik: XP / maaş / savaş hasarı çarpanı; oyunculara otomatik duyurulur
function EventForm({ busy, run }: { busy: boolean; run: Run }) {
  const [kind, setKind] = useState<'xp' | 'wage' | 'damage'>('xp');
  const [mult, setMult] = useState('2');
  const [hours, setHours] = useState('48');
  const [startIn, setStartIn] = useState('0');
  const kinds = [
    { key: 'xp', label: 'XP' },
    { key: 'wage', label: 'Maaş' },
    { key: 'damage', label: 'Savaş hasarı' },
  ] as const;
  return (
    <Panel>
      <PanelTitle>Etkinlik başlat</PanelTitle>
      <View style={{ flexDirection: 'row', gap: 6 }}>
        {kinds.map((k) => (
          <Pressable
            key={k.key}
            accessibilityRole="radio"
            accessibilityState={{ selected: kind === k.key }}
            onPress={() => setKind(k.key)}
            style={[styles.tab, kind === k.key && styles.tabActive]}>
            <Text style={[styles.tabText, kind === k.key && { color: colors.enemy }]}>{k.label}</Text>
          </Pressable>
        ))}
      </View>
      <View style={{ flexDirection: 'row', gap: 6, alignItems: 'center' }}>
        <Text style={styles.small}>Çarpan</Text>
        <TextInput accessibilityLabel="Çarpan" value={mult} onChangeText={setMult} keyboardType="decimal-pad" style={[styles.input, { width: 60 }]} />
        <Text style={styles.small}>Süre (saat)</Text>
        <TextInput accessibilityLabel="Süre" value={hours} onChangeText={setHours} keyboardType="number-pad" style={[styles.input, { width: 60 }]} />
        <Text style={styles.small}>Kaç saat sonra</Text>
        <TextInput accessibilityLabel="Başlangıç" value={startIn} onChangeText={setStartIn} keyboardType="number-pad" style={[styles.input, { width: 60 }]} />
      </View>
      <GameButton
        tone="gold"
        label="Etkinliği başlat ve duyur"
        onPress={() =>
          run('admin_create_event', { p_kind: kind, p_multiplier: Number(mult.replace(',', '.')), p_hours: Number(hours), p_start_in_hours: Number(startIn) || 0 }, 'Etkinlik başladı ve duyuruldu')
        }
        disabled={busy || !(Number(mult.replace(',', '.')) > 1) || !(Number(hours) >= 1)}
      />
    </Panel>
  );
}

// Yönetici duyurusu: oyuncular açılışta görür (güncelleme notları da buradan)
function AnnouncementForm({ busy, run }: { busy: boolean; run: Run }) {
  const [title, setTitle] = useState('');
  const [body, setBody] = useState('');
  const [days, setDays] = useState('7');
  return (
    <Panel>
      <PanelTitle>Duyuru yayımla</PanelTitle>
      <TextInput accessibilityLabel="Duyuru başlığı" value={title} onChangeText={setTitle} placeholder="Başlık (ör. Yeni güncelleme)" placeholderTextColor={colors.faint} maxLength={80} style={styles.input} />
      <TextInput
        accessibilityLabel="Duyuru metni"
        value={body}
        onChangeText={setBody}
        placeholder="Metin: yenilikler, etkinlik, bakım saati…"
        placeholderTextColor={colors.faint}
        maxLength={1500}
        multiline
        style={[styles.input, { minHeight: 90, textAlignVertical: 'top', paddingTop: 10 }]}
      />
      <View style={{ flexDirection: 'row', gap: 6, alignItems: 'center' }}>
        <Text style={styles.small}>Kaç gün görünsün (0 = süresiz):</Text>
        <TextInput accessibilityLabel="Gün" value={days} onChangeText={setDays} keyboardType="number-pad" style={[styles.input, { width: 70 }]} />
        <GameButton
          tone="gold"
          label="Yayımla"
          onPress={() =>
            run('admin_post_announcement', { p_title: title, p_body: body, p_days: Number(days) || null }, 'Duyuru yayımlandı').then((ok) => {
              if (ok) {
                setTitle('');
                setBody('');
              }
            })
          }
          disabled={busy || title.trim().length < 2 || body.trim().length < 2}
          style={{ flex: 1 }}
        />
      </View>
    </Panel>
  );
}

function General({ data, dmReports, contentReports, feedback, clientErrors, busy, run }: { data: Overview; dmReports: DmReport[]; contentReports: ContentReport[]; feedback: Feedback[]; clientErrors: ClientError[]; busy: boolean; run: Run }) {
  const s = data.stats;
  return (
    <View style={styles.cols}>
      <View style={{ width: 230, gap: 10 }}>
        <Panel>
          <PanelTitle>Durum</PanelTitle>
          <Row label="Oyuncu" value={formatGold(s.players)} />
          <Row label="Şu an çevrimiçi (15 dk)" value={formatGold(s.online_15m)} />
          <Row label="Son 24 saat aktif" value={formatGold(s.active_24h)} />
          <Row label="Toplam para" value={formatAmount(s.money)} />
          <Row label="Toplam altın" value={formatGoldInt(s.gold)} />
          <Row label="Banlı" value={formatGold(s.banned)} />
        </Panel>
      </View>
      <View style={{ flex: 1, gap: 10 }}>
        <Panel>
          <PanelTitle>Şikayet edilen mesajlar</PanelTitle>
          {data.reports.length === 0 ? <Text style={styles.small}>Açık şikayet yok.</Text> : null}
          {data.reports.map((r) => (
            <View key={r.message_id} style={styles.card}>
              <Text style={styles.bold}>
                {r.author} <Text style={styles.small}>· {r.channel} · {r.count} şikayet</Text>
              </Text>
              <Text style={styles.body}>{r.body}</Text>
              <View style={{ flexDirection: 'row', gap: 6, flexWrap: 'wrap' }}>
                <GameButton tone="enemy" label="Sil" onPress={() => run('mod_delete_message', { p_message: r.message_id }, 'Mesaj silindi')} disabled={busy} />
                <GameButton
                  tone="gold"
                  label="Sil + 24 saat sustur"
                  onPress={async () => {
                    if (await run('mod_mute', { p_nickname: r.author, p_minutes: 1440, p_reason: 'şikayet' }, `${r.author} susturuldu`)) {
                      await run('mod_delete_message', { p_message: r.message_id }, 'Mesaj silindi, oyuncu susturuldu');
                    }
                  }}
                  disabled={busy}
                />
                <GameButton tone="xp" label="Sorun yok" onPress={() => run('mod_resolve_report', { p_report: r.report_id }, 'Şikayet kapatıldı')} disabled={busy} />
              </View>
            </View>
          ))}
        </Panel>
        <Panel>
          <PanelTitle>Şikayet edilen özel mesajlar</PanelTitle>
          <Text style={styles.small}>Yalnızca şikayet edilen mesaj ve aynı kişinin şikayetçiye attığı önceki 3 mesaj görünür.</Text>
          {dmReports.length === 0 ? <Text style={styles.small}>Açık şikayet yok.</Text> : null}
          {dmReports.map((r) => (
            <View key={r.report_id} style={styles.card}>
              <Text style={styles.bold}>
                {r.author} <Text style={styles.small}>→ {r.reporter} · {dt(r.at)}{r.reason ? ` · “${r.reason}”` : ''}</Text>
              </Text>
              {r.context.map((c, i) => (
                <Text key={i} style={styles.small}>
                  {dt(c.at)} · {c.body}
                </Text>
              ))}
              <Text style={styles.body}>{r.body}</Text>
              <View style={{ flexDirection: 'row', gap: 6, flexWrap: 'wrap' }}>
                <GameButton tone="enemy" label="Sil" onPress={() => run('mod_resolve_dm_report', { p_report: r.report_id, p_delete: true }, 'Mesaj silindi')} disabled={busy} />
                <GameButton
                  tone="gold"
                  label="Sil + 24 saat sustur"
                  onPress={async () => {
                    if (await run('mod_mute', { p_nickname: r.author, p_minutes: 1440, p_reason: 'özel mesaj şikayeti' }, `${r.author} susturuldu`)) {
                      await run('mod_resolve_dm_report', { p_report: r.report_id, p_delete: true }, 'Mesaj silindi, oyuncu susturuldu');
                    }
                  }}
                  disabled={busy}
                />
                <GameButton tone="xp" label="Sorun yok" onPress={() => run('mod_resolve_dm_report', { p_report: r.report_id, p_delete: false }, 'Şikayet kapatıldı')} disabled={busy} />
              </View>
            </View>
          ))}
        </Panel>
        <Panel>
          <PanelTitle>Şikayet edilen makale ve yorumlar</PanelTitle>
          {contentReports.length === 0 ? <Text style={styles.small}>Açık şikayet yok.</Text> : null}
          {contentReports.map((r) => (
            <View key={`${r.kind}-${r.target_id}`} style={styles.card}>
              <Text style={styles.bold}>
                {r.author ?? '—'} <Text style={styles.small}>· {r.kind === 'article' ? 'makale' : 'yorum'} · {r.count} şikayet{r.reasons?.length ? ` · ${r.reasons.join(', ')}` : ''}</Text>
              </Text>
              {r.title ? <Text style={styles.bold}>{r.title}</Text> : null}
              <Text style={styles.body} numberOfLines={8}>
                {r.body}
              </Text>
              <View style={{ flexDirection: 'row', gap: 6, flexWrap: 'wrap' }}>
                <GameButton tone="enemy" label="Sil" onPress={() => run('mod_resolve_content_report', { p_report: r.report_id, p_delete: true }, 'Silindi')} disabled={busy} />
                {r.author ? (
                  <GameButton
                    tone="gold"
                    label="Sil + 24 saat sustur"
                    onPress={async () => {
                      if (await run('mod_mute', { p_nickname: r.author, p_minutes: 1440, p_reason: 'gazete şikayeti' }, `${r.author} susturuldu`)) {
                        await run('mod_resolve_content_report', { p_report: r.report_id, p_delete: true }, 'Silindi, oyuncu susturuldu');
                      }
                    }}
                    disabled={busy}
                  />
                ) : null}
                <GameButton tone="xp" label="Sorun yok" onPress={() => run('mod_resolve_content_report', { p_report: r.report_id, p_delete: false }, 'Şikayet kapatıldı')} disabled={busy} />
              </View>
            </View>
          ))}
        </Panel>
        {data.my_role === 'admin' ? <AnnouncementForm busy={busy} run={run} /> : null}
        {data.my_role === 'admin' ? <EventForm busy={busy} run={run} /> : null}
        <Panel>
          <PanelTitle>Uygulama hataları</PanelTitle>
          {clientErrors.length === 0 ? <Text style={styles.small}>Açık hata yok.</Text> : null}
          {clientErrors.map((e) => (
            <View key={e.id} style={styles.card}>
              <Text style={[styles.bold, e.context.fatal && { color: colors.enemy }]} numberOfLines={3}>
                {e.context.fatal ? '💥 ' : ''}
                {e.message}
              </Text>
              <Text style={styles.small}>
                {e.count} kez · {e.players} oyuncu · son {dt(e.last_seen)} · {e.context.screen ?? '—'} · {e.context.platform ?? ''} {e.context.version ?? ''} · ilk: {e.first_player ?? '—'}
              </Text>
              {e.stack ? (
                <Text style={[styles.small, { fontFamily: 'monospace' }]} numberOfLines={6} selectable>
                  {e.stack}
                </Text>
              ) : null}
              <GameButton tone="xp" label="Çözüldü" onPress={() => run('mod_resolve_client_error', { p_id: e.id }, 'Hata kapatıldı')} disabled={busy} />
            </View>
          ))}
        </Panel>
        <Panel>
          <PanelTitle>Geri bildirimler</PanelTitle>
          {feedback.length === 0 ? <Text style={styles.small}>Okunmamış geri bildirim yok.</Text> : null}
          {feedback.map((f) => (
            <View key={f.id} style={styles.card}>
              <Text style={styles.bold}>
                {f.kind === 'bug' ? '🐞 Hata' : f.kind === 'idea' ? '💡 Öneri' : '💬 Diğer'}{' '}
                <Text style={styles.small}>
                  · {f.nickname ?? 'silinmiş oyuncu'} · {dt(f.at)}
                  {f.app_info ? ` · ${f.app_info}` : ''}
                </Text>
              </Text>
              <Text style={styles.body}>{f.body}</Text>
              <GameButton tone="xp" label="Okundu" onPress={() => run('mod_resolve_feedback', { p_id: f.id }, 'Geri bildirim kapatıldı')} disabled={busy} />
            </View>
          ))}
        </Panel>
        <Panel>
          <PanelTitle>Son yönetim işlemleri</PanelTitle>
          {data.actions.length === 0 ? <Text style={styles.small}>Henüz işlem yok.</Text> : null}
          {data.actions.map((a, i) => (
            <Text key={i} style={styles.small} numberOfLines={2}>
              {dt(a.at)} · {a.admin ?? '—'} {actionNames[a.action] ?? a.action}
              {a.target ? ` → ${a.target}` : ''}
              {a.details ? ` · ${JSON.stringify(a.details)}` : ''}
            </Text>
          ))}
        </Panel>
      </View>
    </View>
  );
}

function PlayerTab({ admin, busy, run, notify }: { admin: boolean; busy: boolean; run: Run; notify: (t: string, tone: 'reward' | 'error') => void }) {
  const [nick, setNick] = useState('');
  const [p, setP] = useState<PlayerFile | null>(null);
  const [money, setMoney] = useState('');
  const [gold, setGold] = useState('');
  const [reason, setReason] = useState('');

  const search = useCallback(
    async (n?: string) => {
      const q = (n ?? nick).trim();
      if (!q) return;
      const { data, error } = await supabase.rpc('admin_player', { p_nickname: q });
      if (error) {
        notify(errorText(error), 'error');
        setP(null);
        return;
      }
      setP(data as PlayerFile);
    },
    [nick, notify],
  );

  async function act(fn: string, args: Record<string, unknown>, ok: string) {
    if (await run(fn, args, ok)) await search(p?.nickname);
  }

  function confirmBan(hours: number, label: string) {
    if (!p) return;
    Alert.alert(`${p.nickname}: ${label}`, 'Oyuncu oyuna giremez ve açık oturumları kapanır.', [
      { text: 'Vazgeç', style: 'cancel' },
      { text: label, style: 'destructive', onPress: () => act('admin_ban', { p_nickname: p.nickname, p_hours: hours, p_reason: reason || null }, `${p.nickname} banlandı`) },
    ]);
  }

  const num = (s: string) => Number(s.replace(/\s/g, '').replace(',', '.'));

  return (
    <View style={styles.cols}>
      <View style={{ width: 260, gap: 10 }}>
        <Panel>
          <PanelTitle>Oyuncu ara</PanelTitle>
          <TextInput
            accessibilityLabel="Oyuncu adı"
            value={nick}
            onChangeText={setNick}
            placeholder="Oyuncu adı"
            placeholderTextColor={colors.faint}
            autoCapitalize="none"
            onSubmitEditing={() => search()}
            style={styles.input}
          />
          <GameButton label="Ara" onPress={() => search()} disabled={busy || nick.trim().length < 3} />
        </Panel>
        {p ? (
          <Panel>
            <Text style={styles.title}>{p.nickname}</Text>
            {p.is_bot ? <Row label="Tür" value="Bot (otomatik oyuncu)" /> : null}
            <Row label="Rol" value={p.role} />
            <Row label="Seviye" value={String(p.level)} />
            <Row label="Para" value={formatGold(p.money)} />
            <Row label="Altın" value={formatGold(p.gold)} />
            <Row label="Enerji" value={String(p.energy)} />
            <Row label="Konum" value={p.region} />
            <Row label="Kayıt" value={dt(p.created_at)} />
            <Row label="Son görülme" value={dt(p.last_seen)} />
            <Row label="Hakkında şikayet" value={String(p.reports_against)} />
            {p.muted_until && new Date(p.muted_until) > new Date() ? <Row label="Susturuldu" value={dt(p.muted_until)} color={colors.gold} /> : null}
            {p.banned_until && new Date(p.banned_until) > new Date() ? (
              <Row label="Banlı" value={`${dt(p.banned_until)}${p.ban_reason ? ` · ${p.ban_reason}` : ''}`} color={colors.enemy} />
            ) : null}
            <Text style={styles.small}>Bağlantılı hesaplar (aynı IP ya da cihaz)</Text>
            {p.linked.length === 0 ? <Text style={styles.small}>Yok</Text> : null}
            {p.linked.map((l) => (
              <Pressable key={l.nickname} accessibilityRole="button" onPress={() => { setNick(l.nickname); search(l.nickname); }}>
                <Text style={[styles.bold, { color: l.same === 'cihaz' ? colors.enemy : colors.gold }]}>
                  {l.nickname} · aynı {l.same}
                </Text>
              </Pressable>
            ))}
          </Panel>
        ) : null}
      </View>

      {p ? (
        <View style={{ flex: 1, gap: 10 }}>
          <Panel>
            <PanelTitle>İşlemler</PanelTitle>
            <TextInput
              accessibilityLabel="Sebep"
              value={reason}
              onChangeText={setReason}
              placeholder="Sebep (kayda geçer)"
              placeholderTextColor={colors.faint}
              style={styles.input}
            />
            <Text style={styles.small}>Sohbet</Text>
            <View style={styles.btnRow}>
              <GameButton tone="gold" label="1 saat sustur" onPress={() => act('mod_mute', { p_nickname: p.nickname, p_minutes: 60, p_reason: reason || null }, 'Susturuldu')} disabled={busy} />
              <GameButton tone="gold" label="24 saat" onPress={() => act('mod_mute', { p_nickname: p.nickname, p_minutes: 1440, p_reason: reason || null }, 'Susturuldu')} disabled={busy} />
              <GameButton tone="gold" label="7 gün" onPress={() => act('mod_mute', { p_nickname: p.nickname, p_minutes: 10080, p_reason: reason || null }, 'Susturuldu')} disabled={busy} />
              <GameButton tone="xp" label="Kaldır" onPress={() => act('mod_mute', { p_nickname: p.nickname, p_minutes: 0 }, 'Susturma kaldırıldı')} disabled={busy} />
            </View>
            {admin ? (
              <>
                <Text style={styles.small}>Hesap</Text>
                <View style={styles.btnRow}>
                  <GameButton tone="enemy" label="1 gün ban" onPress={() => confirmBan(24, '1 gün ban')} disabled={busy} />
                  <GameButton tone="enemy" label="7 gün ban" onPress={() => confirmBan(168, '7 gün ban')} disabled={busy} />
                  <GameButton tone="enemy" label="Süresiz ban" onPress={() => confirmBan(-1, 'Süresiz ban')} disabled={busy} />
                  <GameButton tone="xp" label="Banı kaldır" onPress={() => act('admin_ban', { p_nickname: p.nickname, p_hours: 0 }, 'Ban kaldırıldı')} disabled={busy} />
                </View>
                <Text style={styles.small}>Bakiye (eksi değer düşer) · enerji · rol</Text>
                <View style={styles.btnRow}>
                  <TextInput accessibilityLabel="Para" value={money} onChangeText={setMoney} placeholder="Para" keyboardType="numbers-and-punctuation" placeholderTextColor={colors.faint} style={[styles.input, { flex: 1 }]} />
                  <TextInput accessibilityLabel="Altın" value={gold} onChangeText={setGold} placeholder="Altın" keyboardType="numbers-and-punctuation" placeholderTextColor={colors.faint} style={[styles.input, { flex: 1 }]} />
                  <GameButton
                    tone="gold"
                    label="Uygula"
                    onPress={() =>
                      act(
                        'admin_grant_balance',
                        { p_nickname: p.nickname, p_money: Math.trunc(num(money) || 0), p_gold: num(gold) || 0, p_reason: reason || 'destek' },
                        'Bakiye güncellendi',
                      ).then(() => {
                        setMoney('');
                        setGold('');
                      })
                    }
                    disabled={busy || (!(num(money) || 0) && !(num(gold) || 0))}
                  />
                </View>
                <View style={styles.btnRow}>
                  <GameButton label="Enerjiyi doldur" onPress={() => act('admin_refill', { p_nickname: p.nickname }, 'Enerji dolduruldu')} disabled={busy} />
                  {(['player', 'moderator', 'admin'] as const).map((r) => (
                    <GameButton
                      key={r}
                      tone={p.role === r ? 'friend' : 'xp'}
                      label={r === 'player' ? 'Oyuncu' : r === 'moderator' ? 'Moderatör' : 'Yönetici'}
                      onPress={() => act('admin_set_role', { p_nickname: p.nickname, p_role: r }, 'Rol değişti')}
                      disabled={busy || p.role === r}
                    />
                  ))}
                </View>
              </>
            ) : null}
          </Panel>
          <Panel>
            <PanelTitle>Son 20 hareket (defter)</PanelTitle>
            {p.ledger.map((l, i) => (
              <Text key={i} style={styles.small} numberOfLines={1}>
                {dt(l.at)} · {l.reason} · {Number(l.amount) > 0 ? '+' : ''}
                {formatGold(l.amount)} {l.currency} → {formatGold(l.balance)}
              </Text>
            ))}
          </Panel>
        </View>
      ) : null}
    </View>
  );
}

function ConfigTab({ data, busy, run, preset }: { data: Overview; busy: boolean; run: Run; preset: string | null }) {
  const [edit, setEdit] = useState<Record<string, string>>({});
  const [filter, setFilter] = useState('');
  const rows = data.config.filter((c) => !filter || c.key.includes(filter.toLowerCase()) || (c.note ?? '').toLowerCase().includes(filter.toLowerCase()));
  return (
    <>
    <Panel>
      <PanelTitle right={<Text style={[styles.small, { color: preset === 'beta' ? colors.gold : colors.friend }]}>{preset === 'beta' ? 'Şu an: beta' : preset === 'launch' ? 'Şu an: açılış' : 'Şu an: özel'}</Text>}>
        Tempo paketi
      </PanelTitle>
      <Text style={styles.small}>Beta: savaş 2 sa, oylama 6 sa, meclis 2 günde bir, başkanlık 4 günde bir. Açılış: savaş 6 sa, oylama 1 gün, meclis 7 günde bir, başkanlık 14 günde bir.</Text>
      <View style={{ flexDirection: 'row', gap: 6 }}>
        <GameButton
          tone="gold"
          label="Beta temposu"
          onPress={() => Alert.alert('Beta temposu uygulansın mı?', 'Yeni başlayan savaş ve seçimler kısa sürer.', [
            { text: 'Vazgeç', style: 'cancel' },
            { text: 'Uygula', onPress: () => run('admin_apply_preset', { p_preset: 'beta' }, 'Beta temposu uygulandı') },
          ])}
          disabled={busy || preset === 'beta'}
          style={{ flex: 1 }}
        />
        <GameButton
          label="Açılış ayarları"
          onPress={() => Alert.alert('Açılış ayarları uygulansın mı?', 'Gerçek oyun temposuna dönülür.', [
            { text: 'Vazgeç', style: 'cancel' },
            { text: 'Uygula', onPress: () => run('admin_apply_preset', { p_preset: 'launch' }, 'Açılış ayarları uygulandı') },
          ])}
          disabled={busy || preset === 'launch'}
          style={{ flex: 1 }}
        />
      </View>
    </Panel>
    <Panel>
      <PanelTitle>Oyun ayarları</PanelTitle>
      <Text style={styles.small}>Değişiklik hemen geçerli olur ve kayda geçer. "TEST" yazanlar yayından önce gerçek değerlerine döndürülmeli.</Text>
      <TextInput accessibilityLabel="Ayar ara" value={filter} onChangeText={setFilter} placeholder="Ara (ör. war, perk, test)" placeholderTextColor={colors.faint} autoCapitalize="none" style={styles.input} />
      {rows.map((c) => {
        const v = edit[c.key];
        const changed = v !== undefined && v !== String(c.value);
        return (
          <View key={c.key} style={styles.cfgRow}>
            <View style={{ flex: 1 }}>
              <Text style={[styles.bold, (c.note ?? '').includes('TEST') && { color: colors.gold }]}>{c.key}</Text>
              {c.note ? (
                <Text style={styles.small} numberOfLines={2}>
                  {c.note}
                </Text>
              ) : null}
            </View>
            <TextInput
              accessibilityLabel={c.key}
              value={v ?? String(c.value)}
              onChangeText={(t) => setEdit((e) => ({ ...e, [c.key]: t }))}
              keyboardType="numbers-and-punctuation"
              style={[styles.input, { width: 110 }]}
            />
            <GameButton
              tone="gold"
              label="Kaydet"
              onPress={() =>
                run('admin_set_config', { p_key: c.key, p_value: Number((v ?? '').replace(',', '.')) }, `${c.key} = ${v}`).then((ok) => {
                  if (ok) setEdit((e) => ({ ...e, [c.key]: undefined as unknown as string }));
                })
              }
              disabled={busy || !changed || !Number.isFinite(Number((v ?? '').replace(',', '.')))}
            />
          </View>
        );
      })}
    </Panel>
    </>
  );
}

function Row({ label, value, color }: { label: string; value: string; color?: string }) {
  return (
    <View style={styles.row}>
      <Text style={styles.muted}>{label}</Text>
      <Text style={[styles.bold, color ? { color } : null]} numberOfLines={1}>
        {value}
      </Text>
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  tabs: { flexDirection: 'row', gap: 6 },
  tab: { minHeight: 40, paddingHorizontal: 14, borderRadius: radius.pill, borderWidth: 2, borderColor: colors.line, justifyContent: 'center' },
  tabActive: { borderColor: colors.enemy, backgroundColor: colors.panel },
  tabText: { color: colors.muted, fontWeight: '800', fontSize: 13 },
  title: { color: colors.text, fontSize: 18, fontWeight: '800' },
  bold: { color: colors.text, fontSize: 13, fontWeight: '700', flexShrink: 1 },
  body: { color: colors.text, fontSize: 14 },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  row: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', gap: 10, minHeight: 24 },
  card: { backgroundColor: colors.panelAlt, borderRadius: 12, padding: 10, gap: 6 },
  btnRow: { flexDirection: 'row', gap: 6, flexWrap: 'wrap', alignItems: 'center' },
  input: { minHeight: 44, borderRadius: 10, backgroundColor: colors.bg, borderWidth: 1, borderColor: colors.line, color: colors.text, paddingHorizontal: 12, fontSize: 14 },
  cfgRow: { flexDirection: 'row', alignItems: 'center', gap: 8, borderBottomWidth: 1, borderBottomColor: colors.line, paddingVertical: 6 },
});
