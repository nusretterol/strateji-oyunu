import { router, useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { SelectField } from '@/components/SelectField';
import { GameButton, Loading, Panel, PanelTitle } from '@/components/ui';
import { formatDuration } from '@/game/useNow';
import { t, trName } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

type Kind = 'peace' | 'alliance';
type StateRef = { id: number; name: string; color: string };
type Treaty = {
  id: number;
  kind: Kind;
  status: 'proposed' | 'active';
  direction: 'in' | 'out';
  other: StateRef;
  proposed_at: string;
  ends_at: string | null;
  expires_at: string;
  pending_law: boolean;
};
type Diplomacy = {
  state_id: number | null;
  can_legislate: boolean;
  peace_days: number;
  alliance_days: number;
  offer_days: number;
  alliance_bonus: number;
  mine: Treaty[];
  states: (StateRef & { managed: boolean; neighbor: boolean })[];
  world: { kind: Kind; a: string; b: string; a_color: string; b_color: string; ends_at: string }[];
};
type Run = (fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) => Promise<boolean>;

const kindLabel: Record<Kind, string> = { peace: 'Barış antlaşması', alliance: 'Askeri ittifak' };
const kindColor: Record<Kind, string> = { peace: colors.friend, alliance: colors.gold };

// Diplomasi: antlaşmalar meclis kanunuyla önerilir, karşı devletin meclisi kanunla kabul eder.
export function DiplomacyTab({ busy, now, run }: { busy: boolean; now: number; run: Run }) {
  const [data, setData] = useState<Diplomacy | null>(null);
  const [failed, setFailed] = useState(false);
  const [target, setTarget] = useState<number | null>(null);
  const [kind, setKind] = useState<Kind>('peace');

  const load = useCallback(async () => {
    const { data: d, error } = await supabase.rpc('diplomacy_overview');
    setFailed(!!error);
    if (!error) setData(d as Diplomacy);
  }, []);
  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );

  if (!data) return <Loading failed={failed} onRetry={load} color={colors.gold} />;

  const lawDone = (s: unknown) => (s ? t('Kanun önerildi, meclis oylayacak') : t('Kanun önerildi'));
  async function propose(kindKey: string, params: Record<string, unknown>) {
    if (await run('propose_law', { p_kind: kindKey, p_params: params }, lawDone)) load();
  }

  const active = data.mine.filter((x) => x.status === 'active');
  const incoming = data.mine.filter((x) => x.status === 'proposed' && x.direction === 'in');
  const outgoing = data.mine.filter((x) => x.status === 'proposed' && x.direction === 'out');
  const left = (iso: string | null) => formatDuration(Math.max(0, new Date(iso ?? 0).getTime() - now));

  return (
    <View style={styles.cols}>
      <View style={{ flex: 1, gap: 10 }}>
        <Panel>
          <PanelTitle right={<Text style={styles.small}>{active.length}</Text>}>{t('Antlaşmalarımız')}</PanelTitle>
          {active.length === 0 ? <Text style={styles.small}>{t('Yürürlükte antlaşmamız yok.')}</Text> : null}
          {active.map((x) => (
            <View key={x.id} style={[styles.card, { borderColor: kindColor[x.kind] }]}>
              <View style={styles.rowBetween}>
                <View style={[styles.dot, { backgroundColor: x.other.color }]} />
                <Pressable accessibilityRole="link" onPress={() => router.navigate({ pathname: '/devlet/[id]', params: { id: String(x.other.id) } })} style={{ flex: 1, minHeight: 44, justifyContent: 'center' }}>
                  <Text style={styles.bold} numberOfLines={1}>
                    {trName(x.other.name)} ›
                  </Text>
                </Pressable>
                <Text style={[styles.small, { color: kindColor[x.kind], fontWeight: '800' }]}>{t(kindLabel[x.kind])}</Text>
              </View>
              <Text style={styles.small}>{t('Bitimine {t}', { t: left(x.ends_at) })}</Text>
              {data.can_legislate ? (
                <GameButton tone="enemy" label={x.pending_law ? t('Fesih oylamada') : t('Feshi öner')} onPress={() => propose('treaty_end', { treaty_id: x.id })} disabled={busy || x.pending_law} />
              ) : null}
            </View>
          ))}
        </Panel>

        <Panel>
          <PanelTitle right={<Text style={styles.small}>{incoming.length + outgoing.length}</Text>}>{t('Öneriler')}</PanelTitle>
          {incoming.length + outgoing.length === 0 ? <Text style={styles.small}>{t('Bekleyen öneri yok.')}</Text> : null}
          {incoming.map((x) => (
            <View key={x.id} style={[styles.card, { borderColor: colors.gold }]}>
              <Text style={styles.bold}>
                {x.kind === 'peace' ? t('{s} barış antlaşması öneriyor', { s: trName(x.other.name) }) : t('{s} askeri ittifak öneriyor', { s: trName(x.other.name) })}
              </Text>
              <Text style={styles.small}>{t('Öneri {t} sonra düşer', { t: left(x.expires_at) })}</Text>
              {data.can_legislate ? (
                <GameButton tone="gold" label={x.pending_law ? t('Kabul oylamada') : t('Kabulü öner')} onPress={() => propose('treaty_accept', { treaty_id: x.id })} disabled={busy || x.pending_law} />
              ) : (
                <Text style={styles.small}>{t('Milletvekilleri ve başkan kabul kanunu önerebilir.')}</Text>
              )}
            </View>
          ))}
          {outgoing.map((x) => (
            <View key={x.id} style={styles.card}>
              <Text style={styles.bold}>{t('{s} yanıtı bekleniyor: {k}', { s: trName(x.other.name), k: t(kindLabel[x.kind]) })}</Text>
              <Text style={styles.small}>{t('Öneri {t} sonra düşer', { t: left(x.expires_at) })}</Text>
            </View>
          ))}
        </Panel>
      </View>

      <View style={{ flex: 1, gap: 10 }}>
        {data.can_legislate ? (
          <Panel>
            <PanelTitle>{t('Antlaşma öner')}</PanelTitle>
            <SelectField
              label={t('Devlet')}
              value={target}
              placeholder={t('Devlet seç')}
              options={data.states.map((s) => ({
                key: s.id,
                label: trName(s.name),
                color: s.color,
                sub: !s.managed ? t('yönetimi yok') : s.neighbor ? t('komşu') : undefined,
              }))}
              onChange={setTarget}
            />
            <View style={styles.chips} accessibilityRole="radiogroup">
              {(['peace', 'alliance'] as const).map((k) => (
                <Pressable
                  key={k}
                  accessibilityRole="radio"
                  accessibilityState={{ selected: kind === k }}
                  onPress={() => setKind(k)}
                  style={[styles.chip, kind === k && { borderColor: kindColor[k], backgroundColor: colors.panelAlt }]}>
                  <Text style={[styles.chipText, { color: kind === k ? kindColor[k] : colors.muted }]}>{t(kindLabel[k])}</Text>
                </Pressable>
              ))}
            </View>
            <Text style={styles.muted}>
              {kind === 'peace'
                ? t('{d} gün boyunca iki devlet birbirine savaş ilan edemez.', { d: data.peace_days })
                : t('{d} gün saldırmazlık; müttefik tarafında savaşan %{b} fazla hasar verir, müttefikin iline saldırılınca vatandaşlar haber alır.', {
                    d: data.alliance_days,
                    b: Math.round(data.alliance_bonus * 100),
                  })}
            </Text>
            <GameButton
              tone="gold"
              label={t('Kanun olarak öner')}
              onPress={() => target !== null && propose('treaty', { state_id: target, type: kind })}
              disabled={busy || target === null || !data.states.find((s) => s.id === target)?.managed}
            />
            <Text style={styles.small}>{t('Meclisin kabul ederse öneri karşı devlete gider; {d} gün içinde onların meclisi kabul etmezse düşer.', { d: data.offer_days })}</Text>
          </Panel>
        ) : (
          <Panel>
            <Text style={styles.muted}>{t('Antlaşmaları milletvekilleri ve başkan kanun olarak önerir. Seçimlere katılıp meclise gir.')}</Text>
          </Panel>
        )}

        <Panel>
          <PanelTitle>{t('Dünyadaki antlaşmalar')}</PanelTitle>
          {data.world.length === 0 ? <Text style={styles.small}>{t('Henüz yürürlükte antlaşma yok.')}</Text> : null}
          {data.world.map((w, i) => (
            <View key={i} style={[styles.rowBetween, { minHeight: 30 }]}>
              <Text style={styles.muted} numberOfLines={1}>
                <Text style={{ color: w.a_color, fontWeight: '800' }}>{trName(w.a)}</Text> · <Text style={{ color: w.b_color, fontWeight: '800' }}>{trName(w.b)}</Text>
              </Text>
              <Text style={[styles.small, { color: kindColor[w.kind] }]}>{t(kindLabel[w.kind])}</Text>
            </View>
          ))}
        </Panel>
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  card: { backgroundColor: colors.panelAlt, borderRadius: 12, padding: 10, gap: 6, borderWidth: 1, borderColor: colors.line },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  rowBetween: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', gap: 6 },
  dot: { width: 12, height: 12, borderRadius: 6 },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  chip: { minHeight: 44, paddingHorizontal: 12, borderRadius: 10, borderWidth: 2, borderColor: colors.line, justifyContent: 'center' },
  chipText: { fontSize: 12, fontWeight: '800' },
});
