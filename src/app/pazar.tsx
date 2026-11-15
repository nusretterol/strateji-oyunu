import { useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { ActivityIndicator, Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { GameButton, Panel, PanelTitle, ProgressBar } from '@/components/ui';
import { formatAmount, formatGold } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import { resourceNames, resourceUnits, type Economy, type FactoryRow, type MyFactory, type ResourceKey } from '@/game/types';
import { resourceColors } from '@/game/resourceColors';
import { MarketTab } from '@/features/MarketTab';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

type Tab = 'fabrikalar' | 'benim' | 'depo' | 'pazar';
const tabs: { key: Tab; label: string }[] = [
  { key: 'fabrikalar', label: 'Bölge fabrikaları' },
  { key: 'benim', label: 'Fabrikalarım' },
  { key: 'depo', label: 'Depo' },
  { key: 'pazar', label: 'Pazar · döviz' },
];


function wageText(f: { resource: ResourceKey; per10_wage: number }) {
  return f.resource === 'gold'
    ? `+${formatGold(f.per10_wage)} altın`
    : `+${formatAmount(f.per10_wage)} para`;
}

export default function Ekonomi() {
  const { player, refresh } = useGame();
  const [tab, setTab] = useState<Tab>('fabrikalar');
  const [eco, setEco] = useState<Economy | null>(null);
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);
  const notify = useCallback((text: string, tone: 'reward' | 'error') => setToast({ id: Date.now(), text, tone }), []);

  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('economy_overview');
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    setEco(data as Economy);
  }, []);

  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );

  // Bir RPC çağırır, sonucu bildirir ve ekranı tazeler.
  async function act(fn: string, args: Record<string, unknown>, ok: (data: unknown) => string) {
    setBusy(true);
    const { data, error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return false;
    }
    setToast({ id: Date.now(), text: ok(data), tone: 'reward' });
    await Promise.all([load(), refresh()]);
    return true;
  }

  if (!player) return null;

  return (
    <View style={{ flex: 1 }}>
      <Screen section="pazar" title="Ekonomi" subtitle={eco ? `${eco.region.name} · fabrikalar ve kaynaklar` : 'Fabrikalar ve kaynaklar'}>
        <View style={styles.tabs} accessibilityRole="tablist">
          {tabs.map((t) => (
            <Pressable
              key={t.key}
              accessibilityRole="tab"
              accessibilityState={{ selected: tab === t.key }}
              onPress={() => setTab(t.key)}
              style={[styles.tab, tab === t.key && styles.tabActive]}>
              <Text style={[styles.tabText, tab === t.key && { color: colors.shop }]}>{t.label}</Text>
            </Pressable>
          ))}
        </View>

        {tab === 'pazar' ? (
          <MarketTab notify={notify} />
        ) : !eco ? (
          <ActivityIndicator color={colors.shop} style={{ marginTop: 30 }} />
        ) : tab === 'fabrikalar' ? (
          <RegionTab eco={eco} busy={busy} onJoin={(f) => act('join_factory', { p_factory: f.id }, () => `${f.name} fabrikasında işe girdin`)} />
        ) : tab === 'benim' ? (
          <MyTab eco={eco} busy={busy} act={act} />
        ) : (
          <StorageTab eco={eco} />
        )}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

function RegionTab({ eco, busy, onJoin }: { eco: Economy; busy: boolean; onJoin: (f: FactoryRow) => void }) {
  return (
    <View style={styles.cols}>
      <Panel style={{ width: 230 }}>
        <PanelTitle>Bölge kaynakları</PanelTitle>
        <Text style={styles.muted}>Rezerv her gün dolar. Endeks yüksekse üretim yüksek.</Text>
        {eco.resources.map((r) => (
          <View key={r.key} style={{ gap: 3, opacity: r.idx > 0 ? 1 : 0.45 }}>
            <View style={styles.rowBetween}>
              <Text style={[styles.bold, { color: resourceColors[r.key] }]}>{r.name}</Text>
              <Text style={styles.muted}>{r.idx > 0 ? `Endeks ${r.idx}` : 'Yok'}</Text>
            </View>
            {r.idx > 0 ? (
              <>
                <ProgressBar value={r.reserve_max > 0 ? r.reserve / r.reserve_max : 0} color={resourceColors[r.key]} height={6} />
                <Text style={styles.small}>
                  {formatAmount(r.reserve)} / {formatAmount(r.reserve_max)} {resourceUnits[r.key]}
                </Text>
              </>
            ) : null}
          </View>
        ))}
        <Text style={styles.small}>Devlet vergisi: üretimin %{eco.tax_pct}</Text>
      </Panel>

      <View style={{ flex: 1, gap: 8 }}>
        {eco.factories.length === 0 ? (
          <Panel>
            <Text style={styles.muted}>Bu bölgede fabrika yok.</Text>
          </Panel>
        ) : null}
        {eco.factories.map((f) => {
          const employed = eco.employed_factory_id === f.id;
          return (
            <Panel key={f.id} style={[styles.factory, employed && { borderColor: colors.friend }]}>
              <View style={[styles.resDot, { backgroundColor: resourceColors[f.resource] }]} />
              <View style={{ flex: 1, gap: 2 }}>
                <Text style={styles.bold} numberOfLines={1}>
                  {f.name}
                </Text>
                <Text style={styles.small} numberOfLines={1}>
                  {resourceNames[f.resource]} · Sv {f.level} · {f.is_state ? 'Devlet' : f.owner ?? '—'} · {f.workers} işçi · maaş %{f.wage_pct}
                </Text>
              </View>
              <View style={{ alignItems: 'flex-end', marginRight: 8 }}>
                <Text style={[styles.bold, { color: f.resource === 'gold' ? colors.gold : colors.money }]}>{wageText(f)}</Text>
                <Text style={styles.small}>10 enerji başına</Text>
              </View>
              {employed ? (
                <View style={styles.employed}>
                  <Text style={{ color: colors.friend, fontWeight: '800', fontSize: 12 }}>İşyerin</Text>
                </View>
              ) : (
                <GameButton label="İşe gir" onPress={() => onJoin(f)} disabled={busy} style={{ minWidth: 92 }} />
              )}
            </Panel>
          );
        })}
      </View>
    </View>
  );
}

function WageStepper({ value, onChange, max }: { value: number; onChange: (v: number) => void; max: number }) {
  return (
    <View style={styles.stepper}>
      <Pressable accessibilityRole="button" accessibilityLabel="Maaşı azalt" onPress={() => onChange(Math.max(0, value - 5))} style={styles.stepBtn}>
        <Text style={styles.stepText}>−</Text>
      </Pressable>
      <Text style={[styles.bold, { minWidth: 48, textAlign: 'center' }]}>%{value}</Text>
      <Pressable accessibilityRole="button" accessibilityLabel="Maaşı artır" onPress={() => onChange(Math.min(max, value + 5))} style={styles.stepBtn}>
        <Text style={styles.stepText}>+</Text>
      </Pressable>
    </View>
  );
}

type Act = (fn: string, args: Record<string, unknown>, ok: (data: unknown) => string) => Promise<boolean>;

function MyTab({ eco, busy, act }: { eco: Economy; busy: boolean; act: Act }) {
  const { player, config } = useGame();
  const available = eco.resources.filter((r) => r.idx > 0);
  const [resource, setResource] = useState<ResourceKey | null>(available[0]?.key ?? null);
  const [name, setName] = useState('');
  const maxWage = 100 - eco.tax_pct;
  const [wage, setWage] = useState(Math.min(50, maxWage));
  if (!player) return null;

  const buildMoney = config.factory_build_money ?? 250000;
  const buildGold = config.factory_build_gold ?? 10;
  const defaultName = resource ? `${player.nickname} ${resourceNames[resource]}` : '';
  const finalName = (name.trim() || defaultName).slice(0, 30);
  const canAfford = player.money >= buildMoney && player.gold >= buildGold;

  async function build() {
    if (!resource) return;
    const ok = await act('build_factory', { p_resource: resource, p_name: finalName, p_wage_pct: wage }, () => `${finalName} kuruldu`);
    if (ok) setName('');
  }

  return (
    <View style={styles.cols}>
      <Panel style={{ width: 290 }}>
        <PanelTitle>Fabrika kur · {eco.region.name}</PanelTitle>
        <Text style={styles.muted}>Kaynak seç</Text>
        <View style={styles.chips}>
          {available.map((r) => (
            <Pressable
              key={r.key}
              accessibilityRole="radio"
              accessibilityState={{ selected: resource === r.key }}
              onPress={() => setResource(r.key)}
              style={[styles.chip, resource === r.key && { borderColor: resourceColors[r.key], backgroundColor: colors.panelAlt }]}>
              <Text style={[styles.chipText, { color: resource === r.key ? resourceColors[r.key] : colors.muted }]}>
                {r.name} · {r.idx}
              </Text>
            </Pressable>
          ))}
        </View>
        <TextInput
          accessibilityLabel="Fabrika adı"
          value={name}
          onChangeText={setName}
          placeholder={defaultName}
          placeholderTextColor={colors.faint}
          maxLength={30}
          style={styles.input}
        />
        <View style={styles.rowBetween}>
          <Text style={styles.muted}>İşçi maaşı (üretimden pay)</Text>
          <WageStepper value={wage} onChange={setWage} max={maxWage} />
        </View>
        <Text style={styles.small}>
          Kalan %{maxWage - wage} sana kalır, %{eco.tax_pct} devlete gider. Yüksek maaş daha çok işçi çeker.
        </Text>
        <GameButton
          tone="gold"
          label={`Kur · ${formatAmount(buildMoney)} para + ${buildGold} altın`}
          onPress={build}
          disabled={busy || !resource || !canAfford}
        />
      </Panel>

      <View style={{ flex: 1, gap: 8 }}>
        {eco.my_factories.length === 0 ? (
          <Panel>
            <Text style={styles.bold}>Henüz fabrikan yok.</Text>
            <Text style={styles.muted}>
              Fabrika kurduğunda içinde çalışan herkesin üretiminden payını alırsın. Kaynaklar deponda birikir, Pazar sekmesinde satarsın.
            </Text>
          </Panel>
        ) : null}
        {eco.my_factories.length > 0 ? (
          <Text style={styles.muted}>
            Fabrika yalnızca içinde biri çalışınca üretir. Kendin çalışırsan hem maaşını hem sahip payını alırsın; başka oyuncuları çekmek için maaşı yüksek tut.
          </Text>
        ) : null}
        {eco.my_factories.map((f) => (
          <OwnFactory
            key={f.id}
            f={f}
            maxWage={maxWage}
            busy={busy}
            act={act}
            employed={eco.employed_factory_id === f.id}
            here={f.region === eco.region.name}
          />
        ))}
      </View>
    </View>
  );
}

function OwnFactory({
  f,
  maxWage,
  busy,
  act,
  employed,
  here,
}: {
  f: MyFactory;
  maxWage: number;
  busy: boolean;
  act: Act;
  employed: boolean;
  here: boolean;
}) {
  const { player, config } = useGame();
  const [wage, setWage] = useState(f.wage_pct);
  const upMoney = (config.factory_upgrade_money ?? 100000) * f.level * f.level;
  const upGold = (config.factory_upgrade_gold ?? 5) * f.level;
  const canUpgrade = !!player && player.money >= upMoney && player.gold >= upGold;
  return (
    <Panel style={[styles.factory, employed && { borderColor: colors.friend }]}>
      <View style={[styles.resDot, { backgroundColor: resourceColors[f.resource] }]} />
      <View style={{ flex: 1, gap: 2 }}>
        <Text style={styles.bold} numberOfLines={1}>
          {f.name}
        </Text>
        <Text style={styles.small}>
          {resourceNames[f.resource]} · {f.region} · Sv {f.level} · {f.workers} işçi
        </Text>
        {employed ? (
          <Text style={{ color: colors.friend, fontSize: 11, fontWeight: '800' }}>Burada çalışıyorsun</Text>
        ) : here ? (
          <Pressable
            accessibilityRole="button"
            disabled={busy}
            onPress={() => act('join_factory', { p_factory: f.id }, () => `${f.name} fabrikasında çalışıyorsun`)}
            style={{ minHeight: 32, justifyContent: 'center' }}>
            <Text style={{ color: colors.friend, fontSize: 12, fontWeight: '800' }}>Burada çalış ›</Text>
          </Pressable>
        ) : (
          <Text style={styles.small}>Çalışmak için {f.region}'a git</Text>
        )}
      </View>
      <WageStepper value={wage} onChange={setWage} max={maxWage} />
      {wage !== f.wage_pct ? (
        <GameButton
          tone="xp"
          label="Kaydet"
          onPress={() => act('set_factory_wage', { p_factory: f.id, p_wage_pct: wage }, () => `Maaş %${wage} oldu`)}
          disabled={busy}
        />
      ) : (
        <GameButton
          tone="gold"
          label={`Sv ${f.level + 1} · ${formatAmount(upMoney)} + ${formatGold(upGold)} altın`}
          onPress={() => act('upgrade_factory', { p_factory: f.id }, (lv) => `${f.name} ${lv}. seviyeye çıktı`)}
          disabled={busy || !canUpgrade}
        />
      )}
    </Panel>
  );
}

function StorageTab({ eco }: { eco: Economy }) {
  const value = (k: ResourceKey) => eco.resources.find((r) => r.key === k)?.unit_value ?? 0;
  return (
    <View style={styles.cols}>
      <Panel style={{ flex: 1 }}>
        <PanelTitle>Depo</PanelTitle>
        {eco.storage.length === 0 ? (
          <Text style={styles.muted}>Deponda kaynak yok. Fabrika kurduğunda üretimdeki payın ya da pazardan aldıkların buraya gelir.</Text>
        ) : (
          eco.storage.map((s) => (
            <View key={s.resource} style={[styles.rowBetween, styles.storageRow]}>
              <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>
                <View style={[styles.resDot, { backgroundColor: resourceColors[s.resource] }]} />
                <Text style={styles.bold}>{resourceNames[s.resource]}</Text>
              </View>
              <Text style={styles.bold}>
                {formatAmount(s.amount)} {resourceUnits[s.resource]}
              </Text>
              <Text style={styles.muted}>
                {value(s.resource) > 0 ? `≈ ${formatAmount(Math.floor(s.amount * value(s.resource)))} para` : 'Savaşta kullanılır'}
              </Text>
            </View>
          ))
        )}
      </Panel>
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flex: 1, flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  tabs: { flexDirection: 'row', gap: 6 },
  tab: {
    minHeight: 40,
    paddingHorizontal: 14,
    borderRadius: radius.pill,
    borderWidth: 2,
    borderColor: colors.line,
    justifyContent: 'center',
  },
  tabActive: { borderColor: colors.shop, backgroundColor: colors.panel },
  tabText: { color: colors.muted, fontWeight: '800', fontSize: 13 },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  rowBetween: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' },
  factory: { flexDirection: 'row', alignItems: 'center', gap: 10, borderWidth: 2, borderColor: 'transparent' },
  resDot: { width: 12, height: 12, borderRadius: 6 },
  employed: {
    minHeight: 44,
    minWidth: 92,
    borderRadius: 12,
    borderWidth: 2,
    borderColor: colors.friend,
    alignItems: 'center',
    justifyContent: 'center',
  },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  chip: { minHeight: 36, paddingHorizontal: 10, borderRadius: 10, borderWidth: 2, borderColor: colors.line, justifyContent: 'center' },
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
  stepper: { flexDirection: 'row', alignItems: 'center', gap: 2 },
  stepBtn: { width: 40, height: 40, borderRadius: 10, backgroundColor: colors.panelAlt, alignItems: 'center', justifyContent: 'center' },
  stepText: { color: colors.text, fontSize: 20, fontWeight: '800' },
  storageRow: { paddingVertical: 8, borderBottomWidth: 1, borderBottomColor: colors.line },
});
