import { useCallback, useEffect, useState } from 'react';
import { ActivityIndicator, Alert, Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { GameButton, Panel, PanelTitle } from '@/components/ui';
import { formatGold } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import type { WarRow } from '@/game/types';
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
    commander: string | null;
    order: ArmyOrder | null;
    members: { id: string; nickname: string; level: number; damage: number; is_commander: boolean }[];
  } | null;
  armies: { id: number; name: string; description: string | null; total_damage: number; commander: string | null; members: number }[];
};

export function orderText(o: ArmyOrder) {
  const where = o.kind === 'training' ? 'Eğitim savaşı' : o.kind === 'revolution' ? `${o.region} devrimi` : `${o.region} cephesi`;
  if (o.kind === 'training') return where;
  return `${where} · ${o.side === 'attacker' ? `${o.attacker} tarafında saldır` : `${o.defender} tarafında savun`}`;
}

type Notify = (text: string, tone: 'reward' | 'error') => void;

export function ArmyTab({ wars, notify, onChanged }: { wars: WarRow[]; notify: Notify; onChanged: () => void }) {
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
            Bir orduya katıl ya da kendin kur. Komutanın gösterdiği cepheye vurursan hasarın %{bonusPct} artar.
          </Text>
          {data.armies.length === 0 ? (
            <Panel>
              <Text style={styles.muted}>Henüz ordu yok. İlk orduyu sen kur.</Text>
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
                  Komutan {a.commander ?? '—'} · {a.members} asker · {formatGold(a.total_damage)} hasar
                </Text>
                {a.description ? (
                  <Text style={styles.small} numberOfLines={1}>
                    {a.description}
                  </Text>
                ) : null}
              </View>
              <GameButton label="Katıl" onPress={() => run('join_army', { p_army: a.id }, `${a.name} ordusuna katıldın`)} disabled={busy} />
            </Panel>
          ))}
        </View>
        <Panel style={{ width: 260 }}>
          <PanelTitle>Ordu kur</PanelTitle>
          <TextInput
            accessibilityLabel="Ordu adı"
            value={name}
            onChangeText={setName}
            placeholder="Ordu adı"
            placeholderTextColor={colors.faint}
            maxLength={24}
            style={styles.input}
          />
          <TextInput
            accessibilityLabel="Kısa açıklama"
            value={desc}
            onChangeText={setDesc}
            placeholder="Kısa açıklama (isteğe bağlı)"
            placeholderTextColor={colors.faint}
            maxLength={140}
            style={styles.input}
          />
          <GameButton
            tone="gold"
            label={`Kur · ${formatGold(data.create_gold)} altın`}
            onPress={async () => {
              if (await run('create_army', { p_name: name, p_description: desc }, `${name.trim()} kuruldu, komutan sensin`)) {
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

  function confirmLeave() {
    Alert.alert('Ordudan ayrıl', `${army.name} ordusundan ayrılmak istiyor musun?`, [
      { text: 'Vazgeç', style: 'cancel' },
      { text: 'Ayrıl', style: 'destructive', onPress: () => run('leave_army', {}, 'Ordudan ayrıldın') },
    ]);
  }

  return (
    <View style={styles.cols}>
      <View style={{ flex: 1, gap: 10 }}>
        <Panel>
          <PanelTitle right={<Text style={[styles.bold, { color: colors.enemy }]}>{formatGold(army.total_damage)} hasar</Text>}>
            {army.name}
          </PanelTitle>
          <Text style={styles.small}>
            Komutan {army.commander ?? '—'}
            {army.description ? ` · ${army.description}` : ''}
          </Text>
          <View style={[styles.order, { borderColor: army.order ? colors.enemy : colors.line }]}>
            <Text style={styles.small}>KOMUTANIN EMRİ</Text>
            <Text style={styles.bold}>{army.order ? orderText(army.order) : 'Emir yok'}</Text>
            {army.order ? <Text style={styles.small}>Bu hedefe vurursan hasarın %{bonusPct} artar.</Text> : null}
          </View>
        </Panel>

        {army.is_commander ? (
          <Panel>
            <PanelTitle>Hedef göster</PanelTitle>
            {wars.map((w) =>
              w.kind === 'training' ? (
                <OrderButton
                  key={w.id}
                  label="Eğitim savaşı"
                  active={army.order?.war_id === w.id}
                  onPress={() => run('set_army_order', { p_war: w.id, p_side: 'attacker' }, 'Emir verildi')}
                  disabled={busy}
                />
              ) : (
                <View key={w.id} style={{ gap: 4 }}>
                  <Text style={styles.small}>{w.kind === 'revolution' ? `${w.region} devrimi` : `${w.region} cephesi`}</Text>
                  <View style={{ flexDirection: 'row', gap: 6 }}>
                    <OrderButton
                      label={`Saldır · ${w.attacker}`}
                      color={colors.enemy}
                      active={army.order?.war_id === w.id && army.order.side === 'attacker'}
                      onPress={() => run('set_army_order', { p_war: w.id, p_side: 'attacker' }, 'Emir verildi')}
                      disabled={busy}
                    />
                    <OrderButton
                      label={`Savun · ${w.defender}`}
                      color={colors.money}
                      active={army.order?.war_id === w.id && army.order.side === 'defender'}
                      onPress={() => run('set_army_order', { p_war: w.id, p_side: 'defender' }, 'Emir verildi')}
                      disabled={busy}
                    />
                  </View>
                </View>
              ),
            )}
            {army.order ? (
              <Pressable accessibilityRole="button" onPress={() => run('set_army_order', { p_war: null, p_side: null }, 'Emir kaldırıldı')}>
                <Text style={{ color: colors.faint, fontSize: 12, minHeight: 32 }}>Emri kaldır</Text>
              </Pressable>
            ) : null}
          </Panel>
        ) : null}
      </View>

      <Panel style={{ width: 260 }}>
        <PanelTitle>Askerler · {army.members.length}</PanelTitle>
        {army.members.map((m, i) => (
          <View key={m.id} style={styles.member}>
            <Text style={[styles.muted, { flex: 1 }]} numberOfLines={1}>
              {i + 1}. {m.nickname}
              {m.is_commander ? ' ★' : ''} · Sv {m.level}
            </Text>
            <Text style={[styles.bold, { color: colors.enemy, fontSize: 12 }]}>{formatGold(m.damage)}</Text>
            {army.is_commander && !m.is_commander ? (
              <Pressable
                accessibilityRole="button"
                accessibilityLabel={`${m.nickname} ordudan çıkar`}
                onPress={() => run('kick_from_army', { p_player: m.id }, `${m.nickname} çıkarıldı`)}
                style={styles.kick}>
                <Text style={{ color: colors.enemy, fontWeight: '900' }}>×</Text>
              </Pressable>
            ) : null}
          </View>
        ))}
        <Pressable accessibilityRole="button" onPress={confirmLeave} style={{ minHeight: 40, justifyContent: 'center' }}>
          <Text style={{ color: colors.faint, fontSize: 12 }}>Ordudan ayrıl</Text>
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
