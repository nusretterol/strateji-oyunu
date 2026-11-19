import { withMoney } from '@/components/Money';
import { router } from 'expo-router';
import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { ActivityIndicator, Pressable, ScrollView, StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { GameButton, Panel, ProgressBar } from '@/components/ui';
import { MapView } from '@/features/MapView';
import { RegionDonate } from '@/features/RegionDonate';
import { devColor, devLabel, devLevels } from '@/game/devScore';
import { formatAmount, formatMoney } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import { humanDuration } from '@/game/perkQuote';
import { resourceColors } from '@/game/resourceColors';
import { resourceNames, type RegionInfo } from '@/game/types';
import { formatDuration, useNow } from '@/game/useNow';
import { t, trName } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

const diploColors = { mine: colors.friend, ally: colors.gold, peace: colors.money, war: colors.enemy, other: colors.panelAlt } as const;
const diploLegend = [
  { key: 'mine', label: 'Devletim' },
  { key: 'ally', label: 'Müttefik' },
  { key: 'peace', label: 'Barış' },
  { key: 'war', label: 'Savaşta' },
  { key: 'other', label: 'Diğer' },
] as const;

export default function Harita() {
  const { player, region, config, refresh } = useGame();
  const now = useNow();
  const [ids, setIds] = useState<Record<string, number>>({});
  const [scores, setScores] = useState<Record<string, number>>({});
  const [regionState, setRegionState] = useState<Record<string, number | null>>({});
  const [states, setStates] = useState<{ id: number; name: string; color: string }[]>([]);
  const [warRegions, setWarRegions] = useState<string[]>([]);
  const [mode, setMode] = useState<'dev' | 'state' | 'diplo'>('dev');
  const [relations, setRelations] = useState<Record<number, 'ally' | 'peace' | 'war'>>({});
  const [myState, setMyState] = useState<number | null>(null);
  const homeRegionId = player?.home_region_id ?? null;
  const [selected, setSelected] = useState<string | null>(null);
  const [info, setInfo] = useState<RegionInfo | null>(null);
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);
  const arrivedRef = useRef(false);

  // İller, devletler ve savaş olan iller (sahiplik savaşla değişir, o yüzden tazelenebilir)
  const loadWorld = useCallback(async () => {
    const [{ data: regs }, { data: sts }, { data: wars }, { data: treaties }] = await Promise.all([
      supabase.from('regions').select('id,name,dev_score,state_id'),
      supabase.from('states').select('id,name,color'),
      supabase.from('wars').select('region_id,kind,attacker_state_id,defender_state_id').is('finished_at', null).not('region_id', 'is', null),
      supabase.from('treaties').select('kind,state_a,state_b').eq('status', 'active').gt('ends_at', new Date().toISOString()),
    ]);
    const rows = (regs ?? []) as { id: number; name: string; dev_score: number; state_id: number | null }[];
    setIds(Object.fromEntries(rows.map((r) => [r.name, r.id])));
    setScores(Object.fromEntries(rows.map((r) => [r.name, r.dev_score])));
    setRegionState(Object.fromEntries(rows.map((r) => [r.name, r.state_id])));
    setStates((sts ?? []) as { id: number; name: string; color: string }[]);
    const warIds = new Set(((wars ?? []) as { region_id: number }[]).map((w) => w.region_id));
    setWarRegions(rows.filter((r) => warIds.has(r.id)).map((r) => r.name));
    // Diplomasi modu: vatandaşı olunan devletin ilişkileri (savaş > ittifak > barış)
    const mine = rows.find((r) => r.id === homeRegionId)?.state_id ?? null;
    const rel: Record<number, 'ally' | 'peace' | 'war'> = {};
    if (mine) {
      for (const tr of (treaties ?? []) as { kind: 'peace' | 'alliance'; state_a: number; state_b: number }[]) {
        const other = tr.state_a === mine ? tr.state_b : tr.state_b === mine ? tr.state_a : null;
        if (other && rel[other] !== 'ally') rel[other] = tr.kind === 'alliance' ? 'ally' : 'peace';
      }
      for (const w of (wars ?? []) as { kind: string; attacker_state_id: number | null; defender_state_id: number | null }[]) {
        if (w.kind !== 'attack') continue;
        const other = w.attacker_state_id === mine ? w.defender_state_id : w.defender_state_id === mine ? w.attacker_state_id : null;
        if (other) rel[other] = 'war';
      }
    }
    setMyState(mine);
    setRelations(rel);
  }, [homeRegionId]);

  useEffect(() => {
    loadWorld();
  }, [loadWorld]);

  const fills = useMemo(() => {
    if (mode === 'dev') return Object.fromEntries(Object.entries(scores).map(([n, sc]) => [n, devColor(sc)]));
    if (mode === 'diplo') {
      return Object.fromEntries(
        Object.entries(regionState).map(([n, sid]) => [
          n,
          !sid ? colors.faint : sid === myState ? diploColors.mine : relations[sid] ? diploColors[relations[sid]] : diploColors.other,
        ]),
      );
    }
    const byId = Object.fromEntries(states.map((st) => [st.id, st.color]));
    return Object.fromEntries(Object.entries(regionState).map(([n, sid]) => [n, sid ? byId[sid] ?? colors.panelAlt : colors.faint]));
  }, [mode, scores, regionState, states, myState, relations]);

  const names = useMemo(() => Object.fromEntries(Object.entries(ids).map(([n, id]) => [id, n])), [ids]);
  const destination = player?.travel_to ? names[player.travel_to] ?? null : null;

  const loadInfo = useCallback(
    async (name: string) => {
      const id = ids[name];
      if (!id) return;
      setInfo(null);
      const { data, error } = await supabase.rpc('region_info', { p_region: id });
      if (error) {
        setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
        return;
      }
      setInfo(data as RegionInfo);
    },
    [ids],
  );

  // İlk açılışta bulunduğun il seçili gelir.
  useEffect(() => {
    if (!selected && region && ids[region.name]) {
      setSelected(region.name);
      loadInfo(region.name);
    }
  }, [region, ids, selected, loadInfo]);

  // Yolculuk bitince oyuncu durumunu tazele.
  const arrivesAt = player?.travel_arrives_at ? new Date(player.travel_arrives_at).getTime() : 0;
  useEffect(() => {
    if (arrivesAt && now >= arrivesAt && !arrivedRef.current) {
      arrivedRef.current = true;
      refresh().then(() => {
        arrivedRef.current = false;
        if (selected) loadInfo(selected);
      });
    }
  }, [now, arrivesAt, refresh, selected, loadInfo]);

  if (!player) return null;

  function select(name: string) {
    setSelected(name);
    loadInfo(name);
  }

  async function run(fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) {
    setBusy(true);
    const { data, error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    setToast({ id: Date.now(), text: ok(data), tone: 'reward' });
    await Promise.all([refresh(), loadWorld()]);
    if (selected) loadInfo(selected);
  }

  async function startWar(fn: 'declare_war' | 'start_revolution', args: Record<string, unknown>, ok: string) {
    setBusy(true);
    const { data, error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    await refresh();
    router.navigate({ pathname: '/savas', params: { war: String(data) } });
    setToast({ id: Date.now(), text: ok, tone: 'reward' });
  }

  const traveling = !!player.travel_to && arrivesAt > now;
  const travelLeft = arrivesAt - now;
  const travelTotal = player.travel_started_at ? arrivesAt - new Date(player.travel_started_at).getTime() : 1;
  const rushCost = Math.max(1, Math.ceil(travelLeft / 600_000)) * (config.travel_rush_gold_per_10min ?? 1);
  const here = info && region && info.id === region.id;

  return (
    <View style={{ flex: 1 }}>
      <Screen
        section="harita"
        title={t('Harita')}
        subtitle={traveling ? t('Yolda → {d}', { d: destination ?? '' }) : region ? t('Buradasın: {r}', { r: region.name }) : ''}
        scroll={false}>
        <View style={styles.cols}>
          <View style={{ flex: 1, gap: 4 }}>
            <View style={styles.legend}>
              {(['dev', 'state', 'diplo'] as const).map((m) => (
                <Pressable
                  key={m}
                  accessibilityRole="tab"
                  accessibilityState={{ selected: mode === m }}
                  onPress={() => setMode(m)}
                  style={[styles.mode, mode === m && styles.modeActive]}>
                  <Text style={[styles.modeText, mode === m && { color: colors.money }]}>{m === 'dev' ? t('Gelişmişlik') : m === 'state' ? t('Devletler') : t('Diplomasi')}</Text>
                </Pressable>
              ))}
              {mode === 'dev'
                ? devLevels.map((l) => (
                    <View key={l.score} style={styles.legendItem}>
                      <View style={[styles.legendSwatch, { backgroundColor: l.color }]}>
                        <Text style={styles.legendNum}>{l.score}</Text>
                      </View>
                      <Text style={styles.small}>{t(l.label)}</Text>
                    </View>
                  ))
                : mode === 'diplo'
                ? diploLegend.map((l) => (
                    <View key={l.key} style={styles.legendItem}>
                      <View style={[styles.legendSwatch, { backgroundColor: diploColors[l.key] }]} />
                      <Text style={styles.small}>{t(l.label)}</Text>
                    </View>
                  ))
                : states.map((st) => (
                    <View key={st.id} style={styles.legendItem}>
                      <View style={[styles.legendSwatch, { backgroundColor: st.color }]} />
                      <Text style={styles.small}>{trName(st.name)}</Text>
                    </View>
                  ))}
            </View>
            <MapView
              current={region?.name ?? null}
              selected={selected}
              destination={destination}
              fills={fills}
              marked={warRegions}
              onSelect={select}
            />
            <Text style={styles.attrib}>{t('İki parmakla yakınlaştır, il adları görünsün · Harita verisi © OpenStreetMap katkıcıları')}</Text>
          </View>

          <ScrollView style={{ width: 250, flexGrow: 0 }} contentContainerStyle={{ gap: 10 }}>
            {traveling ? (
              <Panel style={{ borderWidth: 2, borderColor: colors.money }}>
                <Text style={styles.bold}>{t('Yolda → {d}', { d: destination ?? '' })}</Text>
                <View style={styles.rowBetween}>
                  <Text style={styles.muted}>{t('Varış')}</Text>
                  <Text style={[styles.bold, { color: colors.money }]}>{formatDuration(travelLeft)}</Text>
                </View>
                <ProgressBar value={1 - travelLeft / travelTotal} color={colors.money} />
                <GameButton
                  tone="gold"
                  label={t('Altınla hemen var · {g} altın', { g: rushCost })}
                  onPress={() => run('rush_travel', {}, (d) => t('Vardın · −{g} altın', { g: String(d) }))}
                  disabled={busy || player.gold < rushCost}
                />
              </Panel>
            ) : null}

            {!info ? (
              <Panel>
                <ActivityIndicator color={colors.money} />
              </Panel>
            ) : (
              <Panel>
                <View style={styles.rowBetween}>
                  <Text style={styles.title}>{info.name}</Text>
                  <View style={[styles.scoreBadge, { backgroundColor: devColor(scores[info.name]) }]}>
                    <Text style={styles.legendNum}>{scores[info.name] ?? '–'}</Text>
                  </View>
                </View>
                <Text style={[styles.small, { color: devColor(scores[info.name]) }]}>{devLabel(scores[info.name])}</Text>
                <Pressable
                  accessibilityRole="link"
                  disabled={!regionState[info.name]}
                  onPress={() => router.navigate({ pathname: '/devlet/[id]', params: { id: String(regionState[info.name]) } })}
                  style={{ minHeight: 44, justifyContent: 'center' }}>
                  <Text style={[styles.muted, regionState[info.name] ? { color: colors.gold } : null]}>
                    {info.state ? trName(info.state) : t('Devletsiz')}
                    {info.is_capital ? ` · ${t('Başkent')}` : ''}
                    {regionState[info.name] ? ' ›' : ''}
                  </Text>
                </Pressable>

                <Pressable
                  accessibilityRole="link"
                  onPress={() => router.navigate({ pathname: '/bolge/[id]', params: { id: String(info.id) } })}
                  style={{ minHeight: 40, justifyContent: 'center' }}>
                  <Text style={{ color: colors.gold, fontWeight: '800', fontSize: 13 }}>{t('İl sayfası ve detaylar ›')}</Text>
                </Pressable>
                <View style={styles.grid}>
                  <Index label={t('Sağlık')} v={info.indexes.health} />
                  <Index label={t('Eğitim')} v={info.indexes.education} />
                  <Index label={t('Askeri')} v={info.indexes.military} />
                  <Index label={t('Kalkınma')} v={info.indexes.development} />
                </View>

                <Text style={styles.small}>{t('Kaynaklar (endeks)')}</Text>
                <View style={styles.chips}>
                  {info.resources
                    .filter((r) => r.idx > 0)
                    .map((r) => (
                      <View key={r.key} style={[styles.chip, { borderColor: resourceColors[r.key] }]}>
                        <Text style={[styles.chipText, { color: resourceColors[r.key] }]}>
                          {resourceNames[r.key]} {r.idx}
                        </Text>
                      </View>
                    ))}
                </View>

                <Text style={styles.small}>
                  {t('{f} fabrika · {p} oyuncu burada · {r} ikamet', { f: info.factories, p: info.present, r: info.residents })}
                </Text>
                <Text style={styles.small} numberOfLines={2}>
                  {t('Komşular:')} {info.neighbors.join(', ')}
                </Text>

                <RegionDonate regionId={info.id} governor={info.governor} autonomy={info.autonomy} budget={info.budget} busy={busy} run={run} />

                {info.war_id ? (
                  <GameButton
                    tone="enemy"
                    label={t('Bu ilde savaş var · Savaşa git')}
                    onPress={() => router.navigate({ pathname: '/savas', params: { war: String(info.war_id) } })}
                  />
                ) : null}
                {info.can_attack ? (
                  <GameButton
                    tone="enemy"
                    label={t('Savaş kanunu öner')}
                    onPress={() =>
                      run('propose_law', { p_kind: 'war', p_params: { region_id: info.id } }, () => t('Savaş kanunu önerildi · Siyaset sekmesinde oyla'))
                    }
                    disabled={busy}
                  />
                ) : null}
                {info.can_revolt ? (
                  <GameButton
                    tone="gold"
                    label={t('Devrim başlat · {g} altın', { g: formatAmount(config.revolution_gold ?? 50) })}
                    onPress={() => startWar('start_revolution', {}, t('{r} devrimi başladı', { r: info.name }))}
                    disabled={busy || player.gold < (config.revolution_gold ?? 50)}
                  />
                ) : null}
                {here ? (
                  <>
                    <View style={styles.hereBox}>
                      <Text style={{ color: colors.friend, fontWeight: '800' }}>
                        {t('Buradasın')}
                        {player.home_region_id === info.id ? ` · ${t('ikametin burası')}` : ''}
                      </Text>
                    </View>
                    {player.home_region_id !== info.id ? (
                      <GameButton
                        tone="xp"
                        label={t('Burada ikamet et ({s} vatandaşı ol)', { s: info.state ? trName(info.state) : t('devletsiz') })}
                        onPress={() => run('change_residence', {}, () => t('Artık {r} ikametlisin', { r: info.name }))}
                        disabled={busy}
                      />
                    ) : null}
                  </>
                ) : (
                  <>
                    <View style={styles.rowBetween}>
                      <Text style={styles.muted}>{formatAmount(info.travel.km)} km</Text>
                      <Text style={styles.muted}>{humanDuration(info.travel.seconds)}</Text>
                    </View>
                    {info.travel.blocked ? (
                      <Text style={[styles.small, { color: colors.enemy }]}>{t('Bu devletin sınırları kapalı; yalnız vatandaşları girebilir.')}</Text>
                    ) : info.travel.fee ? (
                      <Text style={styles.small}>{withMoney(t('Seyahat ücreti dahil: {f} para (devlet bütçesine)', { f: formatMoney(info.travel.fee) }))}</Text>
                    ) : null}
                    <GameButton
                      tone="friend"
                      label={t('Git · {m} para', { m: formatMoney(info.travel.money) })}
                      onPress={() => run('travel', { p_region: info.id }, () => t('{r} yolundasın', { r: info.name }))}
                      disabled={busy || traveling || !!info.travel.blocked || player.money < info.travel.money}
                    />
                  </>
                )}
              </Panel>
            )}
          </ScrollView>
        </View>
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

function Index({ label, v }: { label: string; v: number }) {
  return (
    <View style={styles.idx}>
      <Text style={styles.small}>{label}</Text>
      <Text style={styles.bold}>{v}</Text>
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flex: 1, flexDirection: 'row', gap: 10 },
  title: { color: colors.text, fontSize: 18, fontWeight: '800' },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  attrib: { color: colors.faint, fontSize: 10 },
  legend: { flexDirection: 'row', flexWrap: 'wrap', gap: 10, alignItems: 'center' },
  mode: { minHeight: 32, paddingHorizontal: 10, borderRadius: 999, borderWidth: 2, borderColor: colors.line, justifyContent: 'center' },
  modeActive: { borderColor: colors.money, backgroundColor: colors.panel },
  modeText: { color: colors.muted, fontSize: 12, fontWeight: '800' },
  legendItem: { flexDirection: 'row', alignItems: 'center', gap: 4 },
  legendSwatch: { width: 18, height: 18, borderRadius: 5, alignItems: 'center', justifyContent: 'center' },
  legendNum: { color: colors.bg, fontSize: 11, fontWeight: '900' },
  scoreBadge: { width: 30, height: 30, borderRadius: 8, alignItems: 'center', justifyContent: 'center' },
  rowBetween: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' },
  grid: { flexDirection: 'row', gap: 4 },
  idx: { flex: 1, backgroundColor: colors.panelAlt, borderRadius: 8, paddingVertical: 4, alignItems: 'center' },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: 4 },
  chip: { borderWidth: 1.5, borderRadius: 8, paddingHorizontal: 6, paddingVertical: 2 },
  chipText: { fontSize: 11, fontWeight: '800' },
  hereBox: {
    minHeight: 44,
    borderRadius: 12,
    borderWidth: 2,
    borderColor: colors.friend,
    alignItems: 'center',
    justifyContent: 'center',
  },
});
