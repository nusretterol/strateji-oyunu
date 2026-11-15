import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { ActivityIndicator, ScrollView, StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { GameButton, Panel, ProgressBar } from '@/components/ui';
import { MapView } from '@/features/MapView';
import { devColor, devLabel, devLevels } from '@/game/devScore';
import { formatAmount } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import { humanDuration } from '@/game/perkQuote';
import { resourceColors } from '@/game/resourceColors';
import { resourceNames, type RegionInfo } from '@/game/types';
import { formatDuration, useNow } from '@/game/useNow';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

export default function Harita() {
  const { player, region, config, refresh } = useGame();
  const now = useNow();
  const [ids, setIds] = useState<Record<string, number>>({});
  const [scores, setScores] = useState<Record<string, number>>({});
  const [selected, setSelected] = useState<string | null>(null);
  const [info, setInfo] = useState<RegionInfo | null>(null);
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);
  const arrivedRef = useRef(false);

  // İl adı → veritabanı kimliği
  useEffect(() => {
    supabase
      .from('regions')
      .select('id,name,dev_score')
      .then(({ data }) => {
        const rows = (data ?? []) as { id: number; name: string; dev_score: number }[];
        setIds(Object.fromEntries(rows.map((r) => [r.name, r.id])));
        setScores(Object.fromEntries(rows.map((r) => [r.name, r.dev_score])));
      });
  }, []);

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
    await refresh();
    if (selected) loadInfo(selected);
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
        title="Harita"
        subtitle={traveling ? `Yolda → ${destination ?? ''}` : region ? `Buradasın: ${region.name}` : ''}
        scroll={false}>
        <View style={styles.cols}>
          <View style={{ flex: 1, gap: 4 }}>
            <View style={styles.legend} accessibilityLabel="Gelişmişlik renkleri">
              {devLevels.map((l) => (
                <View key={l.score} style={styles.legendItem}>
                  <View style={[styles.legendSwatch, { backgroundColor: l.color }]}>
                    <Text style={styles.legendNum}>{l.score}</Text>
                  </View>
                  <Text style={styles.small}>{l.label}</Text>
                </View>
              ))}
            </View>
            <MapView
              current={region?.name ?? null}
              selected={selected}
              destination={destination}
              scores={scores}
              onSelect={select}
            />
            <Text style={styles.attrib}>İki parmakla yakınlaştır, il adları görünsün · Harita verisi © OpenStreetMap katkıcıları</Text>
          </View>

          <ScrollView style={{ width: 250, flexGrow: 0 }} contentContainerStyle={{ gap: 10 }}>
            {traveling ? (
              <Panel style={{ borderWidth: 2, borderColor: colors.money }}>
                <Text style={styles.bold}>Yolda → {destination}</Text>
                <View style={styles.rowBetween}>
                  <Text style={styles.muted}>Varış</Text>
                  <Text style={[styles.bold, { color: colors.money }]}>{formatDuration(travelLeft)}</Text>
                </View>
                <ProgressBar value={1 - travelLeft / travelTotal} color={colors.money} />
                <GameButton
                  tone="gold"
                  label={`Altınla hemen var · ${rushCost} altın`}
                  onPress={() => run('rush_travel', {}, (d) => `Vardın · −${d} altın`)}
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
                <Text style={styles.muted}>
                  {info.state ?? 'Devletsiz'}
                  {info.is_capital ? ' · Başkent' : ''}
                </Text>

                <View style={styles.grid}>
                  <Index label="Sağlık" v={info.indexes.health} />
                  <Index label="Eğitim" v={info.indexes.education} />
                  <Index label="Askeri" v={info.indexes.military} />
                  <Index label="Kalkınma" v={info.indexes.development} />
                </View>

                <Text style={styles.small}>Kaynaklar (endeks)</Text>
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
                  {info.factories} fabrika · {info.present} oyuncu burada · {info.residents} ikamet
                </Text>
                <Text style={styles.small} numberOfLines={2}>
                  Komşular: {info.neighbors.join(', ')}
                </Text>

                {here ? (
                  <View style={styles.hereBox}>
                    <Text style={{ color: colors.friend, fontWeight: '800' }}>Buradasın</Text>
                  </View>
                ) : (
                  <>
                    <View style={styles.rowBetween}>
                      <Text style={styles.muted}>{formatAmount(info.travel.km)} km</Text>
                      <Text style={styles.muted}>{humanDuration(info.travel.seconds)}</Text>
                    </View>
                    <GameButton
                      tone="friend"
                      label={`Git · ${formatAmount(info.travel.money)} para`}
                      onPress={() => run('travel', { p_region: info.id }, () => `${info.name} yolundasın`)}
                      disabled={busy || traveling || player.money < info.travel.money}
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
