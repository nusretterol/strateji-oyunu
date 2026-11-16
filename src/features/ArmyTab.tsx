import { useCallback, useEffect, useState } from 'react';
import { ActivityIndicator, Alert, Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { GameButton, Panel, PanelTitle } from '@/components/ui';
import { formatGold, formatGoldInt } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import type { WarRow } from '@/game/types';
import { t, trName } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

export type ArmyOrder = {
  war_id: number;
  side: 'attacker' | 'defender';
  kind: WarRow['kind'];
  region: string | null;
  attacker: string | null;
  defender: string | null;
  finished: boolean;
};

export type ArmyOverview = {
  bonus: number;
  create_gold: number;
  mine: {
    id: number;
    name: string;
    description: string | null;
    total_damage: number;
    is_commander: boolean;
    can_order: boolean;
    my_rank: number | null;
    commander: string | null;
    order: ArmyOrder | null;
    members: { id: string; nickname: string; level: number; damage: number; is_commander: boolean; rank: number }[];
  } | null;
  armies: { id: number; name: string; description: string | null; total_damage: number; commander: string | null; members: number }[];
};

// Rütbeler: komutan verir; yüzbaşı (4) ve üstü hedef gösterebilir
export const rankNames = ['', 'Er', 'Çavuş', 'Teğmen', 'Yüzbaşı', 'Albay'];

export function orderText(o: ArmyOrder) {
  const where = o.kind === 'training' ? t('Eğitim savaşı') : o.kind === 'revolution' ? t('{r} devrimi', { r: o.region ?? '' }) : t('{r} cephesi', { r: o.region ?? '' });
  if (o.kind === 'training') return where;
  const att = o.attacker === 'Devrimciler' ? t('Devrimciler') : trName(o.attacker);
  return `${where} · ${o.side === 'attacker' ? t('{s} tarafında saldır', { s: att }) : t('{s} tarafında savun', { s: trName(o.defender) })}`;
}

type Notify = (text: string, tone: 'reward' | 'error') => void;

export function ArmyTab({ wars, notify, onChanged }: { wars: WarRow[]; notify: Notify; onChanged: () => void }) {
  const [rankFor, setRankFor] = useState<string | null>(null);
  const { player, refresh } = useGame();
  const [data, setData] = useState<ArmyOverview | null>(null);
  const [busy, setBusy] = useState(false);
  const [name, setName] = useState('');
  const [desc, setDesc] = useState('');

  const load = useCallback(async () => {
    const { data: d, error } = await supabase.rpc('army_overview');
    if (error) {
      notify(errorText(error), 'error');
      return;
    }
    setData(d as ArmyOverview);
  }, [notify]);

  useEffect(() => {
    load();
  }, [load]);

  async function run(fn: string, args: Record<string, unknown>, ok: string) {
    setBusy(true);
    const { error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) {
      notify(errorText(error), 'error');
      return false;
    }
    notify(ok, 'reward');
    await Promise.all([load(), refresh()]);
    onChanged();
    return true;
  }

  if (!player) return null;
  if (!data) return <ActivityIndicator color={colors.enemy} />;
  const bonusPct = Math.round(data.bonus * 100);

  // Orduda değilse: ordular listesi ve kurma formu
  if (!data.mine) {
    return (
      <View style={styles.cols}>
        <View style={{ flex: 1, gap: 8 }}>
          <Text style={styles.muted}>
            {t('Bir orduya katıl ya da kendin kur. Komutanın gösterdiği cepheye vurursan hasarın %{b} artar.', { b: bonusPct })}
          </Text>
          {data.armies.length === 0 ? (
            <Panel>
              <Text style={styles.muted}>{t('Henüz ordu yok. İlk orduyu sen kur.')}</Text>
            </Panel>
          ) : null}
          {data.armies.map((a, i) => (
            <Panel key={a.id} style={styles.row}>
              <Text style={[styles.rank, i < 3 && { color: colors.gold }]}>{i + 1}</Text>
              <View style={{ flex: 1, gap: 2 }}>
                <Text style={styles.bold} numberOfLines={1}>
                  {a.name}
                </Text>
                <Text style={styles.small} numberOfLines={1}>
                  {t('Komutan {c} · {m} asker · {d} hasar', { c: a.commander ?? '—', m: a.members, d: formatGold(a.total_damage) })}
                </Text>
                {a.description ? (
                  <Text style={styles.small} numberOfLines={1}>
                    {a.description}
                  </Text>
                ) : null}
              </View>
              <GameButton label={t('Katıl')} onPress={() => run('join_army', { p_army: a.id }, t('{a} ordusuna katıldın', { a: a.name }))} disabled={busy} />
            </Panel>
          ))}
        </View>
        <Panel style={{ width: 260 }}>
          <PanelTitle>{t('Ordu kur')}</PanelTitle>
          <TextInput
            accessibilityLabel={t('Ordu adı')}
            value={name}
            onChangeText={setName}
            placeholder={t('Ordu adı')}
            placeholderTextColor={colors.faint}
            maxLength={24}
            style={styles.input}
          />
          <TextInput
            accessibilityLabel={t('Kısa açıklama')}
            value={desc}
            onChangeText={setDesc}
            placeholder={t('Kısa açıklama (isteğe bağlı)')}
            placeholderTextColor={colors.faint}
            maxLength={140}
            style={styles.input}
          />
          <GameButton
            tone="gold"
            label={t('Kur · {g} altın', { g: formatGoldInt(data.create_gold) })}
            onPress={async () => {
              if (await run('create_army', { p_name: name, p_description: desc }, t('{a} kuruldu, komutan sensin', { a: name.trim() }))) {
                setName('');
                setDesc('');
              }
            }}
            disabled={busy || name.trim().length < 3 || player.gold < data.create_gold}
          />
        </Panel>
      </View>
    );
  }

  const army = data.mine;

  // Komutan bir askere rütbe verir: adına dokununca rütbe düğmeleri açılır
  function rankMenu(m: { id: string }) {
    setRankFor((cur) => (cur === m.id ? null : m.id));
  }

  function confirmLeave() {
    Alert.alert(t('Ordudan ayrıl'), t('{a} ordusundan ayrılmak istiyor musun?', { a: army.name }), [
      { text: t('Vazgeç'), style: 'cancel' },
      { text: t('Ayrıl'), style: 'destructive', onPress: () => run('leave_army', {}, t('Ordudan ayrıldın')) },
    ]);
  }

  return (
    <View style={styles.cols}>
      <View style={{ flex: 1, gap: 10 }}>
        <Panel>
          <PanelTitle right={<Text style={[styles.bold, { color: colors.enemy }]}>{t('{d} hasar', { d: formatGold(army.total_damage) })}</Text>}>
            {army.name}
          </PanelTitle>
          <Text style={styles.small}>
            {t('Komutan {c}', { c: army.commander ?? '—' })}
            {army.description ? ` · ${army.description}` : ''}
          </Text>
          <View style={[styles.order, { borderColor: army.order ? colors.enemy : colors.line }]}>
            <Text style={styles.small}>{t('KOMUTANIN EMRİ')}</Text>
            <Text style={styles.bold}>{army.order ? orderText(army.order) : t('Emir yok')}</Text>
            {army.order ? <Text style={styles.small}>{t('Bu hedefe vurursan hasarın %{b} artar.', { b: bonusPct })}</Text> : null}
          </View>
        </Panel>

        {army.can_order ? (
          <Panel>
            <PanelTitle>{t('Hedef göster')}</PanelTitle>
            {!army.is_commander ? <Text style={styles.small}>{t('Subay olarak ordunun hedefini belirleyebilirsin.')}</Text> : null}
            {wars.map((w) =>
              w.kind === 'training' ? (
                <OrderButton
                  key={w.id}
                  label={t('Eğitim savaşı')}
                  active={army.order?.war_id === w.id}
                  onPress={() => run('set_army_order', { p_war: w.id, p_side: 'attacker' }, t('Emir verildi'))}
                  disabled={busy}
                />
              ) : (
                <View key={w.id} style={{ gap: 4 }}>
                  <Text style={styles.small}>{w.kind === 'revolution' ? t('{r} devrimi', { r: w.region ?? '' }) : t('{r} cephesi', { r: w.region ?? '' })}</Text>
                  <View style={{ flexDirection: 'row', gap: 6 }}>
                    <OrderButton
                      label={t('Saldır · {s}', { s: w.attacker === 'Devrimciler' ? t('Devrimciler') : trName(w.attacker) })}
                      color={colors.enemy}
                      active={army.order?.war_id === w.id && army.order.side === 'attacker'}
                      onPress={() => run('set_army_order', { p_war: w.id, p_side: 'attacker' }, t('Emir verildi'))}
                      disabled={busy}
                    />
                    <OrderButton
                      label={t('Savun · {s}', { s: trName(w.defender) })}
                      color={colors.money}
                      active={army.order?.war_id === w.id && army.order.side === 'defender'}
                      onPress={() => run('set_army_order', { p_war: w.id, p_side: 'defender' }, t('Emir verildi'))}
                      disabled={busy}
                    />
                  </View>
                </View>
              ),
            )}
            {army.order ? (
              <Pressable accessibilityRole="button" onPress={() => run('set_army_order', { p_war: null, p_side: null }, t('Emir kaldırıldı'))}>
                <Text style={{ color: colors.faint, fontSize: 12, minHeight: 32 }}>{t('Emri kaldır')}</Text>
              </Pressable>
            ) : null}
          </Panel>
        ) : null}
      </View>

      <Panel style={{ width: 260 }}>
        <PanelTitle>{t('Askerler · {n}', { n: army.members.length })}</PanelTitle>
        {army.members.map((m, i) => (
          <View key={m.id}>
          <View style={styles.member}>
            <Pressable
              accessibilityRole={army.is_commander && !m.is_commander ? 'button' : undefined}
              accessibilityHint={army.is_commander && !m.is_commander ? t('Rütbe ver') : undefined}
              disabled={!army.is_commander || m.is_commander}
              onPress={() => rankMenu(m)}
              style={{ flex: 1, minHeight: 40, justifyContent: 'center' }}>
              <Text style={styles.muted} numberOfLines={1}>
                {i + 1}. {m.nickname}
                {m.is_commander ? ' ★' : ''} · {t('Sv {l}', { l: m.level })}
              </Text>
              <Text style={[styles.small, { color: m.is_commander ? colors.gold : m.rank >= 4 ? colors.xp : colors.faint }]}>
                {m.is_commander ? t('Komutan') : t(rankNames[m.rank] ?? 'Er')}
                {army.is_commander && !m.is_commander ? ' ›' : ''}
              </Text>
            </Pressable>
            <Text style={[styles.bold, { color: colors.enemy, fontSize: 12 }]}>{formatGold(m.damage)}</Text>
            {army.is_commander && !m.is_commander ? (
              <Pressable
                accessibilityRole="button"
                accessibilityLabel={t('{n} ordudan çıkar', { n: m.nickname })}
                onPress={() => run('kick_from_army', { p_player: m.id }, t('{n} çıkarıldı', { n: m.nickname }))}
                style={styles.kick}>
                <Text style={{ color: colors.enemy, fontWeight: '900' }}>×</Text>
              </Pressable>
            ) : null}
          </View>
          {rankFor === m.id ? (
            <View style={styles.rankRow}>
              {[1, 2, 3, 4, 5].map((r) => (
                <Pressable
                  key={r}
                  accessibilityRole="radio"
                  accessibilityState={{ selected: m.rank === r }}
                  disabled={busy || m.rank === r}
                  onPress={() => {
                    setRankFor(null);
                    run('set_army_rank', { p_player: m.id, p_rank: r }, t('{n} artık {r}', { n: m.nickname, r: t(rankNames[r]) }));
                  }}
                  style={[styles.rankChip, m.rank === r && { borderColor: colors.xp }]}>
                  <Text style={{ color: m.rank === r ? colors.xp : colors.muted, fontSize: 11, fontWeight: '800' }}>{t(rankNames[r])}</Text>
                </Pressable>
              ))}
            </View>
          ) : null}
          </View>
        ))}
        {army.is_commander ? <Text style={styles.small}>{t('Rütbe vermek için askerin adına dokun. Yüzbaşı ve Albay hedef gösterebilir.')}</Text> : null}
        <Pressable accessibilityRole="button" onPress={confirmLeave} style={{ minHeight: 40, justifyContent: 'center' }}>
          <Text style={{ color: colors.faint, fontSize: 12 }}>{t('Ordudan ayrıl')}</Text>
        </Pressable>
      </Panel>
    </View>
  );
}

function OrderButton({
  label,
  active,
  color = colors.gold,
  onPress,
  disabled,
}: {
  label: string;
  active: boolean;
  color?: string;
  onPress: () => void;
  disabled?: boolean;
}) {
  return (
    <Pressable
      accessibilityRole="radio"
      accessibilityState={{ selected: active, disabled }}
      disabled={disabled}
      onPress={onPress}
      style={[styles.orderBtn, active && { borderColor: color, backgroundColor: colors.panelAlt }]}>
      <Text style={[styles.orderBtnText, { color: active ? color : colors.muted }]} numberOfLines={1}>
        {label}
      </Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  rankRow: { flexDirection: 'row', flexWrap: 'wrap', gap: 4, paddingBottom: 6 },
  rankChip: { minHeight: 40, paddingHorizontal: 8, borderRadius: 8, borderWidth: 2, borderColor: colors.line, justifyContent: 'center' },
  cols: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  row: { flexDirection: 'row', alignItems: 'center', gap: 10 },
  rank: { color: colors.muted, fontSize: 18, fontWeight: '900', width: 26, textAlign: 'center' },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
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
  order: { borderWidth: 2, borderRadius: 12, padding: 10, gap: 2 },
  orderBtn: {
    flex: 1,
    minHeight: 44,
    borderRadius: 12,
    borderWidth: 2,
    borderColor: colors.line,
    alignItems: 'center',
    justifyContent: 'center',
    paddingHorizontal: 8,
  },
  orderBtnText: { fontWeight: '800', fontSize: 13 },
  member: { flexDirection: 'row', alignItems: 'center', gap: 6, minHeight: 32 },
  kick: { width: 36, height: 36, alignItems: 'center', justifyContent: 'center' },
});
