import { withMoney } from '@/components/Money';
import { useFocusEffect, useLocalSearchParams } from 'expo-router';
import { useCallback, useState } from 'react';
import { ActivityIndicator, Pressable, ScrollView, StyleSheet, Text, TextInput, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { GameButton, Loading, Panel, PanelTitle, ProgressBar } from '@/components/ui';
import { formatAmount, formatGold, formatGoldInt, formatMoney } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import { resourceNames, resourceUnits, type Economy, type FactoryRow, type MyFactory, type ResourceKey } from '@/game/types';
import { resourceColors } from '@/game/resourceColors';
import { AuctionsTab } from '@/features/AuctionsTab';
import { MarketTab } from '@/features/MarketTab';
import { StateMarketTab } from '@/features/StateMarketTab';
import { StoragePanel } from '@/features/StoragePanel';
import { formatDuration, useNow } from '@/game/useNow';
import { t, trName } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

type Tab = 'fabrikalar' | 'benim' | 'depo' | 'pazar' | 'devlet' | 'ihale';
const tabs: { key: Tab; label: string }[] = [
  { key: 'fabrikalar', label: 'Bölge fabrikaları' },
  { key: 'benim', label: 'Fabrikalarım' },
  { key: 'depo', label: 'Depo' },
  { key: 'pazar', label: 'Pazar · döviz' },
  { key: 'devlet', label: 'Devlet pazarı' },
  { key: 'ihale', label: 'Açık artırma' },
];


function wageText(f: { resource: ResourceKey; per10_wage: number }) {
  return f.resource === 'gold'
    ? `+${formatGoldInt(f.per10_wage)} ${t('altın')}`
    : `+${formatMoney(f.per10_wage)}`;
}

export default function Ekonomi() {
  const { player, refresh } = useGame();
  // Bildirimden gelince (ör. ihale) ilgili sekme açılır
  const { tab: initialTab } = useLocalSearchParams<{ tab?: Tab }>();
  const [tab, setTab] = useState<Tab>(initialTab && tabs.some((x) => x.key === initialTab) ? initialTab : 'fabrikalar');
  const [eco, setEco] = useState<Economy | null>(null);
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);
  const notify = useCallback((text: string, tone: 'reward' | 'error') => setToast({ id: Date.now(), text, tone }), []);

  const [failed, setFailed] = useState(false);
  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('economy_overview');
    setFailed(!!error);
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
      <Screen section="pazar" title={t('Ekonomi')} subtitle={eco ? `${eco.region.name} · ${t('fabrikalar ve kaynaklar')}` : t('Fabrikalar ve kaynaklar')}>
        <ScrollView horizontal showsHorizontalScrollIndicator={false} style={{ flexGrow: 0 }} contentContainerStyle={styles.tabs} accessibilityRole="tablist">
          {tabs.map((tb) => (
            <Pressable
              key={tb.key}
              accessibilityRole="tab"
              accessibilityState={{ selected: tab === tb.key }}
              onPress={() => setTab(tb.key)}
              style={[styles.tab, tab === tb.key && styles.tabActive]}>
              <Text style={[styles.tabText, tab === tb.key && { color: colors.shop }]}>{t(tb.label)}</Text>
            </Pressable>
          ))}
        </ScrollView>

        {tab === 'pazar' ? (
          <MarketTab notify={notify} />
        ) : tab === 'devlet' ? (
          <StateMarketTab busy={busy} act={act} />
        ) : tab === 'ihale' ? (
          <AuctionsTab busy={busy} act={act} level={player.level} money={Number(player.money)} />
        ) : tab === 'depo' ? (
          <StoragePanel busy={busy} act={act} gold={Number(player.gold)} />
        ) : !eco ? (
          <Loading failed={failed} onRetry={load} color={colors.shop} />
        ) : tab === 'fabrikalar' ? (
          <RegionTab eco={eco} busy={busy} onJoin={(f) => act('join_factory', { p_factory: f.id }, () => t('{f} fabrikasında işe girdin', { f: trName(f.name) }))} />
        ) : tab === 'benim' ? (
          <MyTab eco={eco} busy={busy} act={act} />
        ) : null}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

function RegionTab({ eco, busy, onJoin }: { eco: Economy; busy: boolean; onJoin: (f: FactoryRow) => void }) {
  return (
    <View style={styles.cols}>
      <Panel style={{ width: 230 }}>
        <PanelTitle>{t('Bölge kaynakları')}</PanelTitle>
        <Text style={styles.muted}>{t('Rezerv her gün dolar. Endeks yüksekse üretim yüksek.')}</Text>
        {eco.resources.map((r) => (
          <View key={r.key} style={{ gap: 3, opacity: r.idx > 0 ? 1 : 0.45 }}>
            <View style={styles.rowBetween}>
              <Text style={[styles.bold, { color: resourceColors[r.key] }]}>{resourceNames[r.key]}</Text>
              <Text style={styles.muted}>{r.idx > 0 ? t('Endeks {n}', { n: r.idx }) : t('Yok')}</Text>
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
        <Text style={styles.small}>{t('Devlet vergisi: üretimin %{n}', { n: eco.tax_pct })}</Text>
      </Panel>

      <View style={{ flex: 1, gap: 8 }}>
        {eco.factories.length === 0 ? (
          <Panel>
            <Text style={styles.muted}>{t('Bu bölgede fabrika yok.')}</Text>
          </Panel>
        ) : null}
        {eco.factories.map((f) => {
          const employed = eco.employed_factory_id === f.id;
          return (
            <Panel key={f.id} style={[styles.factory, employed && { borderColor: colors.friend }]}>
              <View style={[styles.resDot, { backgroundColor: resourceColors[f.resource] }]} />
              <View style={{ flex: 1, gap: 2 }}>
                <Text style={styles.bold} numberOfLines={1}>
                  {trName(f.name)}
                </Text>
                <Text style={styles.small} numberOfLines={1}>
                  {t('{r} · Sv {l} · {o} · {w} işçi · maaş %{p}', { r: resourceNames[f.resource], l: f.level, o: f.is_state ? t('Devlet') : f.owner ?? '—', w: f.workers, p: f.wage_pct })}
                </Text>
              </View>
              <View style={{ alignItems: 'flex-end', marginRight: 8 }}>
                <Text style={[styles.bold, { color: f.resource === 'gold' ? colors.gold : colors.money }]}>{withMoney(wageText(f))}</Text>
                <Text style={styles.small}>{t('10 enerji başına')}</Text>
              </View>
              {employed ? (
                <View style={styles.employed}>
                  <Text style={{ color: colors.friend, fontWeight: '800', fontSize: 12 }}>{t('İşyerin')}</Text>
                </View>
              ) : (
                <GameButton label={t('İşe gir')} onPress={() => onJoin(f)} disabled={busy} style={{ minWidth: 92 }} />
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
      <Pressable accessibilityRole="button" accessibilityLabel={t('Maaşı azalt')} onPress={() => onChange(Math.max(0, value - 5))} style={styles.stepBtn}>
        <Text style={styles.stepText}>−</Text>
      </Pressable>
      <Text style={[styles.bold, { minWidth: 48, textAlign: 'center' }]}>%{value}</Text>
      <Pressable accessibilityRole="button" accessibilityLabel={t('Maaşı artır')} onPress={() => onChange(Math.min(max, value + 5))} style={styles.stepBtn}>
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

  const buildMoney = config.factory_build_money ?? 500000;
  const buildGold = config.factory_build_gold ?? 10;
  const defaultName = resource ? `${player.nickname} ${resourceNames[resource]}` : '';
  const finalName = (name.trim() || defaultName).slice(0, 30);
  const canAfford = player.money >= buildMoney && player.gold >= buildGold;

  async function build() {
    if (!resource) return;
    const ok = await act('build_factory', { p_resource: resource, p_name: finalName, p_wage_pct: wage }, () => t('{f} kuruldu', { f: finalName }));
    if (ok) setName('');
  }

  return (
    <View style={styles.cols}>
      <Panel style={{ width: 290 }}>
        <PanelTitle>{t('Fabrika kur · {r}', { r: eco.region.name })}</PanelTitle>
        <Text style={styles.muted}>{t('Kaynak seç')}</Text>
        <View style={styles.chips}>
          {available.map((r) => (
            <Pressable
              key={r.key}
              accessibilityRole="radio"
              accessibilityState={{ selected: resource === r.key }}
              onPress={() => setResource(r.key)}
              style={[styles.chip, resource === r.key && { borderColor: resourceColors[r.key], backgroundColor: colors.panelAlt }]}>
              <Text style={[styles.chipText, { color: resource === r.key ? resourceColors[r.key] : colors.muted }]}>
                {resourceNames[r.key]} · {r.idx}
              </Text>
            </Pressable>
          ))}
        </View>
        <TextInput
          accessibilityLabel={t('Fabrika adı')}
          value={name}
          onChangeText={setName}
          placeholder={defaultName}
          placeholderTextColor={colors.faint}
          maxLength={30}
          style={styles.input}
        />
        <View style={styles.rowBetween}>
          <Text style={styles.muted}>{t('İşçi maaşı (üretimden pay)')}</Text>
          <WageStepper value={wage} onChange={setWage} max={maxWage} />
        </View>
        <Text style={styles.small}>
          {t('Kalan %{a} sana kalır, %{b} devlete gider. Yüksek maaş daha çok işçi çeker.', { a: maxWage - wage, b: eco.tax_pct })}
        </Text>
        <Text style={[styles.small, { color: colors.gold }]}>
          {t('Kendi fabrikanda çalışırsan sahip payının yarısı yanar. Fabrikadan asıl kazanç işçi çalıştırmaktan gelir.')}
        </Text>
        <GameButton
          tone="gold"
          label={t('Kur · {m} para + {g} altın', { m: formatMoney(buildMoney), g: buildGold })}
          onPress={build}
          disabled={busy || !resource || !canAfford}
        />
      </Panel>

      <View style={{ flex: 1, gap: 8 }}>
        {eco.my_factories.length === 0 ? (
          <Panel>
            <Text style={styles.bold}>{t('Henüz fabrikan yok.')}</Text>
            <Text style={styles.muted}>
              {t('Fabrika kurduğunda içinde çalışan herkesin üretiminden payını alırsın. Kaynaklar deponda birikir, Pazar sekmesinde satarsın.')}
            </Text>
          </Panel>
        ) : null}
        {eco.my_factories.length > 0 ? (
          <Text style={styles.muted}>
            {t('Fabrika yalnızca içinde biri çalışınca üretir. Kendin çalışırsan hem maaşını hem sahip payını alırsın; başka oyuncuları çekmek için maaşı yüksek tut.')}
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
  const upMoney = (config.factory_upgrade_money ?? 10000) * f.level * f.level;
  const upGold = (config.factory_upgrade_gold ?? 1) * f.level;
  const canUpgrade = !!player && player.money >= upMoney && player.gold >= upGold;
  const now = useNow();
  const maxed = f.level >= (config.factory_max_level ?? 100);
  // Yükseltme süresi: mevcut seviye × süre, üst sınırlı; yeni seviye süre dolunca gelir
  const upMs = Math.min(config.factory_upgrade_sec_max ?? 86400, (config.factory_upgrade_sec_per_level ?? 600) * f.level) * 1000;
  const upLeft = f.upgrade_until ? new Date(f.upgrade_until).getTime() - now : null;
  const upLabel = maxed
    ? t('Fabrika maksimum seviyede')
    : upLeft !== null
      ? upLeft > 0
        ? t('Sv {l} yükseltiliyor · {t}', { l: f.level + 1, t: formatDuration(upLeft) })
        : t('Yükseltme tamamlanıyor…')
      : t('Sv {l} · {m} + {g} altın · {d}', { l: f.level + 1, m: formatMoney(upMoney), g: formatGoldInt(upGold), d: formatDuration(upMs) });
  return (
    <Panel style={[styles.factory, employed && { borderColor: colors.friend }]}>
      <View style={[styles.resDot, { backgroundColor: resourceColors[f.resource] }]} />
      <View style={{ flex: 1, gap: 2 }}>
        <Text style={styles.bold} numberOfLines={1}>
          {f.name}
        </Text>
        <Text style={styles.small}>
          {t('{r} · {g} · Sv {l} · {w} işçi', { r: resourceNames[f.resource], g: f.region, l: f.level, w: f.workers })}
        </Text>
        {employed ? (
          <Text style={{ color: colors.friend, fontSize: 11, fontWeight: '800' }}>
            {t('Burada çalışıyorsun')} · <Text style={{ color: colors.gold }}>{t('sahip payının %{p} kadarı sana kalır', { p: Math.round((config.own_factory_owner_share ?? 0.5) * 100) })}</Text>
          </Text>
        ) : here ? (
          <Pressable
            accessibilityRole="button"
            disabled={busy}
            onPress={() => act('join_factory', { p_factory: f.id }, () => t('{f} fabrikasında çalışıyorsun', { f: f.name }))}
            style={{ minHeight: 32, justifyContent: 'center' }}>
            <Text style={{ color: colors.friend, fontSize: 12, fontWeight: '800' }}>{t('Burada çalış ›')}</Text>
          </Pressable>
        ) : (
          <Text style={styles.small}>{t('Çalışmak için {r} iline git', { r: f.region })}</Text>
        )}
      </View>
      <WageStepper value={wage} onChange={setWage} max={maxWage} />
      {wage !== f.wage_pct ? (
        <GameButton
          tone="xp"
          label={t('Kaydet')}
          onPress={() => act('set_factory_wage', { p_factory: f.id, p_wage_pct: wage }, () => t('Maaş %{w} oldu', { w: wage }))}
          disabled={busy}
        />
      ) : (
        <GameButton
          tone="gold"
          label={upLabel}
          onPress={() =>
            act('upgrade_factory', { p_factory: f.id }, (lv) =>
              t('{f} yükseltmesi başladı · {l}. seviye {t} sonra hazır', { f: f.name, l: String(lv), t: formatDuration(upMs) }),
            )
          }
          disabled={busy || maxed || upLeft !== null || !canUpgrade}
        />
      )}
    </Panel>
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
