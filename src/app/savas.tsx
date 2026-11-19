import { withMoney } from '@/components/Money';
import { router, useFocusEffect, useLocalSearchParams } from 'expo-router';
import { useCallback, useEffect, useState } from 'react';
import { ActivityIndicator, Pressable, StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { ArmyTab, orderText, type ArmyOrder } from '@/features/ArmyTab';
import { Toast, type ToastMsg } from '@/components/Toast';
import { GameButton, Loading, Panel, PanelTitle } from '@/components/ui';
import { formatAmount, formatGold, formatGoldInt, formatMoneyFull } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import { resourceColors } from '@/game/resourceColors';
import type { WarRow, WarsOverview, WeaponInfo, WeaponKey } from '@/game/types';
import { formatDuration, useNow } from '@/game/useNow';
import { t, trName } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

type Tab = 'cephe' | 'ordu' | 'cephanelik' | 'gecmis';
const tabLabels: Record<Tab, string> = { cephe: 'Cepheler', ordu: 'Ordu', cephanelik: 'Cephanelik', gecmis: 'Geçmiş' };
type Top = { attacker: { nickname: string; damage: number }[]; defender: { nickname: string; damage: number }[] };

function warTitle(w: WarRow) {
  if (w.kind === 'training') return t('Eğitim savaşı');
  if (w.kind === 'revolution') return t('{r} devrimi', { r: w.region ?? '' });
  return t('{r} cephesi', { r: w.region ?? '' });
}

export default function Savas() {
  const { player, config, refresh } = useGame();
  const params = useLocalSearchParams<{ war?: string }>();
  const now = useNow();
  const [tab, setTab] = useState<Tab>('cephe');
  const [data, setData] = useState<WarsOverview | null>(null);
  const [selectedId, setSelectedId] = useState<number | null>(null);
  const [top, setTop] = useState<Top | null>(null);
  const [side, setSide] = useState<'attacker' | 'defender'>('attacker');
  const [weapon, setWeapon] = useState<WeaponKey | null>(null);
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);
  const notify = useCallback((text: string, tone: 'reward' | 'error') => setToast({ id: Date.now(), text, tone }), []);
  const [order, setOrder] = useState<ArmyOrder | null>(null);
  const [bonus, setBonus] = useState(0);

  const [failed, setFailed] = useState(false);
  const load = useCallback(async () => {
    const [{ data: d, error }, { data: a }] = await Promise.all([supabase.rpc('wars_overview'), supabase.rpc('army_overview')]);
    setFailed(!!error);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    setData(d as WarsOverview);
    const army = a as { bonus: number; mine: { order: ArmyOrder | null } | null } | null;
    setOrder(army?.mine?.order && !army.mine.order.finished ? army.mine.order : null);
    setBonus(army?.bonus ?? 0);
  }, []);

  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );

  // Haritadan bir savaşa gelindiyse onu seç; yoksa ilk savaşı.
  useEffect(() => {
    if (!data) return;
    const fromParam = params.war ? Number(params.war) : null;
    if (fromParam && data.active.some((w) => w.id === fromParam)) {
      setSelectedId(fromParam);
    } else if (!selectedId || !data.active.some((w) => w.id === selectedId)) {
      setSelectedId(data.active[0]?.id ?? null);
    }
  }, [data, params.war, selectedId]);

  const loadTop = useCallback(async (id: number) => {
    const { data: t } = await supabase.rpc('war_top', { p_war: id });
    setTop((t as Top) ?? null);
  }, []);

  useEffect(() => {
    if (selectedId) loadTop(selectedId);
  }, [selectedId, loadTop]);

  if (!player) return null;
  const war = data?.active.find((w) => w.id === selectedId) ?? null;
  const step = config.work_energy ?? 10;
  const allEnergy = Math.floor(player.energy / step) * step;
  const weaponInfo = data?.weapons.find((w) => w.key === weapon) ?? null;
  const ordered = !!order && !!war && order.war_id === war.id && (war.kind === 'training' || order.side === side);
  const perHit = ((data?.damage_per_10 ?? 0) + (weaponInfo?.damage ?? 0)) * (ordered ? 1 + bonus : 1);
  // Silah seçiliyse vuruş sayısı elindeki silahla sınırlı
  const maxHits = Math.floor(allEnergy / step);
  const weaponHits = weaponInfo ? Math.floor(Number(weaponInfo.have)) : maxHits;
  const hitsCap = Math.min(maxHits, weaponHits);

  async function hit(energy: number) {
    if (!war) return;
    setBusy(true);
    const { data: r, error } = await supabase.rpc('hit_war', {
      p_war: war.id,
      p_side: side,
      p_energy: energy,
      p_weapon: weapon,
    });
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    const res = r as { damage: number; xp: number; gold: number };
    const gold = Number(res.gold) > 0 ? ` · +${formatGoldInt(res.gold)} ${t('altın')}` : '';
    setToast({ id: Date.now(), text: t('{d} hasar · +{x} XP', { d: formatGold(res.damage), x: res.xp }) + gold, tone: 'reward', sound: 'hit' });
    await Promise.all([load(), refresh(), loadTop(war.id)]);
  }

  async function craft(w: WeaponInfo, qty: number) {
    setBusy(true);
    const { error } = await supabase.rpc('craft_weapon', { p_weapon: w.key, p_qty: qty });
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    setToast({ id: Date.now(), text: t('{q} {w} üretildi', { q: qty, w: t(w.name) }), tone: 'reward' });
    await Promise.all([load(), refresh()]);
  }

  const activeCount = data?.active.filter((w) => w.kind !== 'training').length ?? 0;

  return (
    <View style={{ flex: 1 }}>
      <Screen section="savas" title={t('Savaş')} subtitle={t('{n} açık cephe · 10 enerjide {d} hasar', { n: activeCount, d: formatGold(data?.damage_per_10 ?? 0) })}>
        <View style={styles.tabs}>
          {(['cephe', 'ordu', 'cephanelik', 'gecmis'] as const).map((tb) => (
            <Pressable
              key={tb}
              accessibilityRole="tab"
              accessibilityState={{ selected: tab === tb }}
              onPress={() => setTab(tb)}
              style={[styles.tab, tab === tb && styles.tabActive]}>
              <Text style={[styles.tabText, tab === tb && { color: colors.enemy }]}>{t(tabLabels[tb])}</Text>
            </Pressable>
          ))}
        </View>

        {!data ? (
          <Loading failed={failed} onRetry={load} color={colors.enemy} />
        ) : tab === 'gecmis' ? (
          <WarHistory />
        ) : tab === 'cephanelik' ? (
          <Armory data={data} busy={busy} onCraft={craft} />
        ) : tab === 'ordu' ? (
          <ArmyTab wars={data.active} notify={notify} onChanged={load} />
        ) : (
          <View style={{ gap: 10 }}>
          {order ? (
            <Pressable
              accessibilityRole="button"
              onPress={() => {
                setSelectedId(order.war_id);
                setSide(order.side);
              }}
              style={styles.orderBanner}>
              <Text style={{ color: colors.enemy, fontWeight: '900', fontSize: 12 }}>{t('ORDU EMRİ')}</Text>
              <Text style={[styles.bold, { flex: 1 }]} numberOfLines={1}>
                {orderText(order)}
              </Text>
              <Text style={{ color: colors.gold, fontWeight: '800', fontSize: 12 }}>{t('+%{b} hasar ›', { b: Math.round(bonus * 100) })}</Text>
            </Pressable>
          ) : null}
          <View style={styles.cols}>
            <View style={{ width: 230, gap: 8 }}>
              {data.active.map((w) => {
                const total = w.attacker_damage + w.defender_damage;
                return (
                  <Pressable
                    key={w.id}
                    accessibilityRole="button"
                    accessibilityState={{ selected: w.id === selectedId }}
                    onPress={() => setSelectedId(w.id)}
                    style={[styles.warCard, w.id === selectedId && { borderColor: colors.enemy }]}>
                    <Text style={styles.bold} numberOfLines={1}>
                      {warTitle(w)}
                    </Text>
                    {w.kind === 'training' ? (
                      <Text style={styles.small}>{t('Hep açık · XP ve altın kazandırır')}</Text>
                    ) : (
                      <>
                        <Text style={styles.small} numberOfLines={1}>
                          {trName(w.attacker === 'Devrimciler' ? t('Devrimciler') : w.attacker)} → {trName(w.defender)}
                        </Text>
                        <DamageBar a={w.attacker_damage} d={w.defender_damage} />
                        <Text style={styles.small}>
                          {t('{t} kaldı · {d} hasar', { t: w.ends_at ? formatDuration(new Date(w.ends_at).getTime() - now) : '', d: formatAmount(total) })}
                        </Text>
                      </>
                    )}
                  </Pressable>
                );
              })}
              {data.recent.length > 0 ? (
                <Panel>
                  <PanelTitle>{t('Son biten savaşlar')}</PanelTitle>
                  {data.recent.map((r) => (
                    <Text key={r.id} style={styles.small} numberOfLines={2}>
                      {r.region}: {r.winner === 'attacker' ? t('{s} kazandı', { s: trName(r.attacker === 'Devrimciler' ? t('Devrimciler') : r.attacker) }) : t('{s} savundu', { s: trName(r.defender) })}
                    </Text>
                  ))}
                </Panel>
              ) : null}
            </View>

            {war ? (
              <View style={{ flex: 1, gap: 10 }}>
                <Panel>
                  <PanelTitle
                    right={
                      war.ends_at ? (
                        <Text style={[styles.bold, { color: colors.enemy }]}>{formatDuration(new Date(war.ends_at).getTime() - now)}</Text>
                      ) : null
                    }>
                    {warTitle(war)}
                  </PanelTitle>

                  {war.kind !== 'training' ? (
                    <>
                      <DamageBar a={war.attacker_damage} d={war.defender_damage} height={14} />
                      <View style={styles.rowBetween}>
                        <Text style={[styles.bold, { color: colors.enemy }]}>
                          {war.attacker} · {formatGold(war.attacker_damage)}
                        </Text>
                        <Text style={[styles.bold, { color: colors.money }]}>
                          {formatGold(war.defender_damage)} · {war.defender}
                        </Text>
                      </View>
                      <View style={{ flexDirection: 'row', gap: 6 }}>
                        <SideButton
                          label={t('Saldır · {s}', { s: trName(war.attacker === 'Devrimciler' ? t('Devrimciler') : war.attacker) })}
                          active={side === 'attacker'}
                          color={colors.enemy}
                          onPress={() => setSide('attacker')}
                        />
                        <SideButton
                          label={t('Savun · {s}', { s: trName(war.defender) })}
                          active={side === 'defender'}
                          color={colors.money}
                          onPress={() => setSide('defender')}
                        />
                      </View>
                    </>
                  ) : (
                    <Text style={styles.muted}>
                      {t('Burada vuruş ili değiştirmez; güç ve seviye kazanırsın. 10 enerji başına +{g} altın.', { g: formatGoldInt(config.training_gold_per_10 ?? 0.05) })}
                    </Text>
                  )}

                  <Text style={styles.small}>{t('Silah (her 10 enerjide 1 adet harcar)')}</Text>
                  <View style={styles.chips}>
                    <WeaponChip label={t('Silahsız · {d}', { d: formatGold(data.damage_per_10) })} active={weapon === null} onPress={() => setWeapon(null)} />
                    {data.weapons.map((w) => (
                      <WeaponChip
                        key={w.key}
                        label={`${t(w.name)} ${formatGold(Math.floor(Number(w.have)))} · +${formatGold(w.damage)}`}
                        active={weapon === w.key}
                        color={resourceColors[w.key]}
                        disabled={Number(w.have) < 1}
                        onPress={() => setWeapon(w.key)}
                      />
                    ))}
                  </View>

                  <Text style={styles.muted}>
                    {t('Her 10 enerji: {d} hasar', { d: formatGold(Math.round(perHit)) })}
                    {ordered ? t(' (ordu emri +%{b})', { b: Math.round(bonus * 100) }) : ''}
                  </Text>
                  <View style={{ flexDirection: 'row', gap: 6 }}>
                    <GameButton style={{ flex: 1 }} tone="enemy" label={t('Vur · {n}', { n: step })} onPress={() => hit(step)} disabled={busy || hitsCap < 1} />
                    <GameButton
                      style={{ flex: 1 }}
                      tone="enemy"
                      label={t('Vur · {n}', { n: Math.min(50, hitsCap * step) })}
                      onPress={() => hit(Math.min(50, hitsCap * step))}
                      disabled={busy || hitsCap < 5}
                    />
                    <GameButton
                      style={{ flex: 1 }}
                      tone="gold"
                      label={t('Tümü · {n}', { n: hitsCap * step })}
                      onPress={() => hit(hitsCap * step)}
                      disabled={busy || hitsCap < 2}
                    />
                  </View>
                  {war.my_attacker + war.my_defender > 0 ? (
                    <Text style={styles.small}>
                      {t('Senin hasarın:')} {formatGold(war.my_attacker)}
                      {war.kind !== 'training' ? t(' saldırı · {d} savunma', { d: formatGold(war.my_defender) }) : ''}
                    </Text>
                  ) : null}
                </Panel>

                {top ? (
                  <View style={{ flexDirection: 'row', gap: 10 }}>
                    <TopList title={war.kind === 'training' ? t('En çok vuranlar') : t('Saldıranlar')} rows={top.attacker} color={colors.enemy} />
                    {war.kind !== 'training' ? <TopList title={t('Savunanlar')} rows={top.defender} color={colors.money} /> : null}
                  </View>
                ) : null}
              </View>
            ) : (
              <Panel style={{ flex: 1 }}>
                <Text style={styles.muted}>{t('Açık savaş yok.')}</Text>
              </Panel>
            )}
          </View>
          </View>
        )}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

function Armory({ data, busy, onCraft }: { data: WarsOverview; busy: boolean; onCraft: (w: WeaponInfo, qty: number) => void }) {
  return (
    <View style={{ gap: 10 }}>
      <View style={styles.cols}>
        {data.weapons.map((w) => (
          <WeaponCard key={w.key} w={w} busy={busy} onCraft={onCraft} />
        ))}
      </View>
      <Panel>
        <PanelTitle>{t('Nasıl üretilir?')}</PanelTitle>
        <Text style={styles.muted}>
          {t('Silahlar deponda kaynaklardan üretilir. Petrol, cevher ve uranyumu fabrikandan ya da pazardan al. Silahları pazarda da satabilirsin.')}
        </Text>
      </Panel>
    </View>
  );
}

const craftAmounts = [1, 10, 100];

function WeaponCard({ w, busy, onCraft }: { w: WeaponInfo; busy: boolean; onCraft: (w: WeaponInfo, qty: number) => void }) {
  const [qty, setQty] = useState(1);
  const color = resourceColors[w.key];
  const parts = [
    w.cost_oil > 0 ? `${formatGold(w.cost_oil * qty)} ${t('petrol')}` : null,
    w.cost_ore > 0 ? `${formatGold(w.cost_ore * qty)} ${t('cevher')}` : null,
    w.cost_uranium > 0 ? `${formatGold(w.cost_uranium * qty)} ${t('uranyum')}` : null,
    w.cost_money > 0 ? formatMoneyFull(w.cost_money * qty) : null,
  ].filter(Boolean);
  return (
    <Panel style={{ flex: 1, gap: 8 }}>
      <PanelTitle right={<Text style={styles.small}>{t('Depoda: {n} adet', { n: formatGold(Math.floor(Number(w.have))) })}</Text>}>
        <Text style={{ color }}>{t(w.name)}</Text>
      </PanelTitle>
      <Text style={styles.bold}>{t('+{d} hasar / 10 enerji', { d: formatGold(w.damage) })}</Text>
      <View style={styles.segment} accessibilityRole="radiogroup">
        {craftAmounts.map((q) => {
          const on = q === qty;
          return (
            <Pressable
              key={q}
              accessibilityRole="radio"
              accessibilityState={{ selected: on }}
              accessibilityLabel={t('{n} adet', { n: q })}
              onPress={() => setQty(q)}
              style={[styles.segItem, on && { backgroundColor: colors.panel, borderColor: color }]}>
              <Text style={[styles.segText, on && { color }]}>×{q}</Text>
            </Pressable>
          );
        })}
      </View>
      <Text style={styles.small}>
        {t('Maliyet:')} {withMoney(parts.join(' + '), 12)}
      </Text>
      <GameButton tone="xp" label={t('{n} adet üret', { n: qty })} onPress={() => onCraft(w, qty)} disabled={busy} />
    </Panel>
  );
}

function DamageBar({ a, d, height = 8 }: { a: number; d: number; height?: number }) {
  const total = a + d;
  const pct = total > 0 ? a / total : 0.5;
  return (
    <View style={{ height, borderRadius: height / 2, backgroundColor: colors.money, overflow: 'hidden', flexDirection: 'row' }}>
      <View style={{ width: `${pct * 100}%`, backgroundColor: colors.enemy }} />
    </View>
  );
}

function SideButton({ label, active, color, onPress }: { label: string; active: boolean; color: string; onPress: () => void }) {
  return (
    <Pressable
      accessibilityRole="radio"
      accessibilityState={{ selected: active }}
      onPress={onPress}
      style={[styles.side, active && { borderColor: color, backgroundColor: colors.panelAlt }]}>
      <Text style={[styles.sideText, { color: active ? color : colors.muted }]} numberOfLines={1}>
        {label}
      </Text>
    </Pressable>
  );
}

function WeaponChip({
  label,
  active,
  color = colors.text,
  disabled,
  onPress,
}: {
  label: string;
  active: boolean;
  color?: string;
  disabled?: boolean;
  onPress: () => void;
}) {
  return (
    <Pressable
      accessibilityRole="radio"
      accessibilityState={{ selected: active, disabled }}
      disabled={disabled}
      onPress={onPress}
      style={[styles.chip, active && { borderColor: color, backgroundColor: colors.panelAlt }, disabled && { opacity: 0.4 }]}>
      <Text style={[styles.chipText, { color: active ? color : colors.muted }]}>{label}</Text>
    </Pressable>
  );
}

function TopList({ title, rows, color }: { title: string; rows: { nickname: string; damage: number }[]; color: string }) {
  return (
    <Panel style={{ flex: 1 }}>
      <PanelTitle>{title}</PanelTitle>
      {rows.length === 0 ? <Text style={styles.small}>{t('Henüz kimse vurmadı.')}</Text> : null}
      {rows.map((r, i) => (
        <Pressable
          key={r.nickname}
          accessibilityRole="link"
          onPress={() => router.navigate({ pathname: '/oyuncu/[nick]', params: { nick: r.nickname } })}
          style={[styles.rowBetween, { minHeight: 32 }]}>
          <Text style={styles.muted} numberOfLines={1}>
            {i + 1}. {r.nickname}
          </Text>
          <Text style={[styles.bold, { color }]}>{formatGold(r.damage)}</Text>
        </Pressable>
      ))}
    </Panel>
  );
}

const styles = StyleSheet.create({
  segment: { flexDirection: 'row', gap: 4, padding: 3, borderRadius: radius.sm, backgroundColor: colors.panelAlt },
  segItem: { flex: 1, minHeight: 40, borderRadius: 8, borderWidth: 2, borderColor: 'transparent', alignItems: 'center', justifyContent: 'center' },
  segText: { color: colors.muted, fontWeight: '900', fontSize: 14 },
  cols: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  tabs: { flexDirection: 'row', gap: 6 },
  tab: {
    minHeight: 40,
    paddingHorizontal: 14,
    borderRadius: radius.pill,
    borderWidth: 2,
    borderColor: colors.line,
    justifyContent: 'center',
  },
  tabActive: { borderColor: colors.enemy, backgroundColor: colors.panel },
  tabText: { color: colors.muted, fontWeight: '800', fontSize: 13 },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  rowBetween: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', gap: 6 },
  warCard: {
    backgroundColor: colors.panel,
    borderRadius: radius.md,
    padding: 10,
    gap: 4,
    borderWidth: 2,
    borderColor: 'transparent',
    minHeight: 44,
  },
  side: {
    flex: 1,
    minHeight: 44,
    borderRadius: 12,
    borderWidth: 2,
    borderColor: colors.line,
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 8,
  },
  sideText: { fontWeight: '800', fontSize: 13 },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  orderBanner: {
    minHeight: 44,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    paddingHorizontal: 12,
    borderRadius: radius.md,
    borderWidth: 2,
    borderColor: colors.enemy,
    backgroundColor: colors.panel,
  },
  chip: { minHeight: 38, paddingHorizontal: 10, borderRadius: 10, borderWidth: 2, borderColor: colors.line, justifyContent: 'center' },
  chipText: { fontSize: 12, fontWeight: '800' },
});

type HistoryRow = {
  id: number;
  kind: 'attack' | 'revolution';
  winner: 'attacker' | 'defender';
  finished_at: string;
  region: string;
  attacker: string | null;
  defender: string | null;
  attacker_damage: number;
  defender_damage: number;
  top: { nickname: string; damage: number; side: 'attacker' | 'defender' } | null;
  my_damage: number;
};

// Biten savaşlar: kim kazandı, iki tarafın hasarı, en çok vuran ve senin payın
function WarHistory() {
  const [rows, setRows] = useState<HistoryRow[] | null>(null);
  useEffect(() => {
    supabase.rpc('war_history', { p_offset: 0 }).then(({ data }) => setRows((data as HistoryRow[]) ?? []));
  }, []);
  if (!rows) return <ActivityIndicator color={colors.enemy} style={{ marginTop: 30 }} />;
  if (rows.length === 0) return <Text style={styles.muted}>{t('Henüz biten savaş yok.')}</Text>;
  return (
    <View style={{ gap: 6 }}>
      {rows.map((w) => {
        const att = w.attacker === 'Devrimciler' ? t('Devrimciler') : trName(w.attacker);
        const def = trName(w.defender);
        const total = Number(w.attacker_damage) + Number(w.defender_damage);
        const share = total > 0 ? Number(w.attacker_damage) / total : 0.5;
        const winnerName = w.winner === 'attacker' ? att : def;
        return (
          <Panel key={w.id} style={{ gap: 4 }}>
            <View style={{ flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', gap: 8 }}>
              <Text style={styles.bold} numberOfLines={1}>
                {w.kind === 'revolution' ? t('{r} devrimi', { r: w.region }) : t('{r} cephesi', { r: w.region })}
              </Text>
              <Text style={[styles.bold, { color: w.winner === 'attacker' ? colors.enemy : colors.friend }]}>{t('{s} kazandı', { s: winnerName })}</Text>
            </View>
            <View style={{ flexDirection: 'row', height: 6, borderRadius: 3, overflow: 'hidden', backgroundColor: colors.line }}>
              <View style={{ flex: Math.max(0.02, share), backgroundColor: colors.enemy }} />
              <View style={{ flex: Math.max(0.02, 1 - share), backgroundColor: colors.friend }} />
            </View>
            <Text style={styles.small}>
              {att} {formatGold(w.attacker_damage)} · {formatGold(w.defender_damage)} {def}
              {w.top ? ` · ${t('En çok vuran: {n} ({d})', { n: w.top.nickname, d: formatGold(w.top.damage) })}` : ''}
              {Number(w.my_damage) > 0 ? ` · ${t('Senin hasarın: {d}', { d: formatGold(w.my_damage) })}` : ''}
            </Text>
          </Panel>
        );
      })}
    </View>
  );
}
