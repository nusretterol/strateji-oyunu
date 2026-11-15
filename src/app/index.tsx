import { router, useFocusEffect } from 'expo-router';
import { useCallback, useEffect, useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { QuestsPanel, type Quests } from '@/features/QuestsPanel';
import { GameButton, Panel, PanelTitle, ProgressBar } from '@/components/ui';
import { formatAmount, formatGold } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import { perkNames, resourceNames, resourceUnits, type ResourceKey } from '@/game/types';
import { formatDuration, useNow } from '@/game/useNow';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

export default function AnaUs() {
  const { player, perk, region, config, refresh, signOut } = useGame();
  const now = useNow();
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);
  const [workplace, setWorkplace] = useState<{ name: string; resource: ResourceKey; region_id: number } | null>(null);
  const factoryId = player?.factory_id ?? null;
  const [quests, setQuests] = useState<Quests | null>(null);

  const loadQuests = useCallback(async () => {
    const { data } = await supabase.rpc('quests_overview');
    if (data) setQuests(data as Quests);
  }, []);

  useFocusEffect(
    useCallback(() => {
      loadQuests();
    }, [loadQuests]),
  );

  // Görev ve rehber ödülleri için ortak çağrı
  const act = useCallback(
    async (fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) => {
      setBusy(true);
      const { data, error } = await supabase.rpc(fn, args);
      setBusy(false);
      if (error) {
        setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
        return;
      }
      setToast({ id: Date.now(), text: ok(data), tone: 'reward' });
      await Promise.all([refresh(), loadQuests()]);
    },
    [refresh, loadQuests],
  );

  useEffect(() => {
    if (!factoryId) {
      setWorkplace(null);
      return;
    }
    supabase
      .from('factories')
      .select('name,resource,region_id')
      .eq('id', factoryId)
      .single()
      .then(({ data }) => setWorkplace((data as typeof workplace) ?? null));
  }, [factoryId]);

  if (!player) return null;
  const xpNeed = player.level * (config.xp_per_level ?? 100);
  const workEnergy = config.work_energy ?? 10;

  const allEnergy = Math.floor(player.energy / workEnergy) * workEnergy;

  async function work(energy: number) {
    setBusy(true);
    const { data, error } = await supabase.rpc('work', { p_energy: energy });
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    const r = data as { wage_money: number; wage_gold: number; xp: number };
    const pay = Number(r.wage_gold) > 0 ? `+${formatGold(r.wage_gold)} altın` : `+${formatAmount(r.wage_money)} para`;
    setToast({ id: Date.now(), text: `${pay} · +${r.xp} XP`, tone: 'reward' });
    await Promise.all([refresh(), loadQuests()]);
  }

  async function rush() {
    setBusy(true);
    const { data, error } = await supabase.rpc('rush_perk');
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    setToast({ id: Date.now(), text: `Perk tamamlandı · −${data} altın`, tone: 'reward' });
    await refresh();
  }

  const perkLeft = perk ? new Date(perk.ends_at).getTime() - now : 0;
  const perkTotal = perk ? new Date(perk.ends_at).getTime() - new Date(perk.started_at).getTime() : 1;
  const rushCost = Math.max(1, Math.ceil(perkLeft / 600000)) * (config.perk_rush_gold_per_10min ?? 1);

  return (
    <View style={{ flex: 1 }}>
      <Screen section="index" title="Ana üs" subtitle={region ? `${region.name} · Türkiye` : ''}>
        <View style={styles.cols}>
          <Panel style={{ width: 210 }}>
            <Text style={styles.name}>{player.nickname}</Text>
            <Text style={styles.muted}>Seviye {player.level}</Text>
            <ProgressBar value={player.xp / xpNeed} color={colors.xp} height={10} />
            <Text style={styles.muted}>
              {formatAmount(player.xp)} / {formatAmount(xpNeed)} XP
            </Text>
            <View style={styles.stats}>
              <Stat label="Güç" value={player.strength} />
              <Stat label="Eğitim" value={player.education} />
              <Stat label="Dayanık." value={player.endurance} />
            </View>
            <Pressable accessibilityRole="button" onPress={signOut} style={{ marginTop: 'auto', minHeight: 44, justifyContent: 'center' }}>
              <Text style={{ color: colors.faint, fontSize: 12 }}>Çıkış yap</Text>
            </Pressable>
          </Panel>

          <Panel style={{ flex: 1 }}>
            <PanelTitle>Perk eğitimi</PanelTitle>
            {perk && perkLeft > 0 ? (
              <>
                <View style={styles.rowBetween}>
                  <Text style={styles.bold}>
                    {perkNames[perk.perk]} → {perk.target_level}
                  </Text>
                  <Text style={[styles.bold, { color: colors.xp }]}>{formatDuration(perkLeft)}</Text>
                </View>
                <ProgressBar value={1 - perkLeft / perkTotal} color={colors.xp} />
                <GameButton tone="gold" label={`Altınla bitir · ${rushCost} altın`} onPress={rush} disabled={busy} />
              </>
            ) : perk ? (
              <GameButton tone="xp" label="Eğitim bitti · Topla" onPress={refresh} />
            ) : (
              <Pressable accessibilityRole="button" onPress={() => router.navigate('/perkler')} style={styles.empty}>
                <Text style={styles.muted}>Şu an eğitim yok.</Text>
                <Text style={[styles.bold, { color: colors.xp }]}>Perk başlat ›</Text>
              </Pressable>
            )}
            <View style={{ flex: 1 }} />
            {workplace ? (
              <Pressable accessibilityRole="button" onPress={() => router.navigate('/pazar')}>
                <Text style={styles.muted}>
                  İşyerin: <Text style={styles.bold}>{workplace.name}</Text> · {resourceNames[workplace.resource]} ({resourceUnits[workplace.resource]})
                  {workplace.region_id !== player.region_id ? ' · başka bölgede, yeni iş bul' : ''} ›
                </Text>
              </Pressable>
            ) : (
              <Pressable accessibilityRole="button" onPress={() => router.navigate('/pazar')} style={styles.empty}>
                <Text style={styles.muted}>Bir fabrikada çalışmıyorsun.</Text>
                <Text style={[styles.bold, { color: colors.shop }]}>Fabrika seç ›</Text>
              </Pressable>
            )}
            <View style={{ flexDirection: 'row', gap: 8 }}>
              <GameButton
                style={{ flex: 1 }}
                label={busy ? '…' : `Çalış · ${workEnergy} enerji`}
                onPress={() => work(workEnergy)}
                disabled={busy || !workplace || player.energy < workEnergy}
              />
              <GameButton
                style={{ flex: 1 }}
                tone="xp"
                label={`Tümü · ${allEnergy} enerji`}
                onPress={() => work(allEnergy)}
                disabled={busy || !workplace || allEnergy < workEnergy * 2}
              />
            </View>
          </Panel>

          <QuestsPanel data={quests} busy={busy} act={act} now={now} />
        </View>
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

function Stat({ label, value }: { label: string; value: number }) {
  return (
    <View style={styles.stat}>
      <Text style={styles.statLabel}>{label}</Text>
      <Text style={styles.statValue}>{value}</Text>
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flex: 1, flexDirection: 'row', gap: 10 },
  name: { color: colors.text, fontSize: 18, fontWeight: '800' },
  muted: { color: colors.muted, fontSize: 12 },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  rowBetween: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' },
  stats: { flexDirection: 'row', gap: 6 },
  stat: { flex: 1, backgroundColor: colors.panelAlt, borderRadius: 10, paddingVertical: 6, alignItems: 'center' },
  statLabel: { color: colors.muted, fontSize: 10.5, fontWeight: '600' },
  statValue: { color: colors.text, fontSize: 18, fontWeight: '800' },
  empty: { minHeight: 56, borderRadius: 12, backgroundColor: colors.panelAlt, padding: 10, gap: 2, justifyContent: 'center' },
});
