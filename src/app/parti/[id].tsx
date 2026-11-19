import { withMoney } from '@/components/Money';
import { router, useFocusEffect, useLocalSearchParams } from 'expo-router';
import { useCallback, useState } from 'react';
import { Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { SelectField } from '@/components/SelectField';
import { GameButton, Loading, Panel, PanelTitle } from '@/components/ui';
import { timeAgo } from '@/features/Headlines';
import { formatAmount, formatGold, formatGoldInt, formatMoney } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import { t, trName } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

type PartyProfile = {
  id: number;
  name: string;
  color: string;
  description: string | null;
  state: { id: number; name: string; color: string } | null;
  leader: string | null;
  seats: number;
  is_member: boolean;
  is_leader: boolean;
  can_join: boolean;
  treasury: { money: number; gold: number };
  top_donors: { nickname: string; money: number; gold: number }[];
  ledger: { kind: 'donation' | 'payout'; money: number; gold: number; at: string; nickname: string | null }[];
  members: { nickname: string; level: number; leader: boolean; deputy: boolean }[];
};

// Parti profili: genel başkan, üyeler, meclisteki sandalyeler; aynı devletin vatandaşı katılabilir
export default function PartiProfili() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const { refresh } = useGame();
  const [p, setP] = useState<PartyProfile | null | undefined>(undefined);
  const [failed, setFailed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [money, setMoney] = useState('');
  const [gold, setGold] = useState('');
  const [payTo, setPayTo] = useState<string | null>(null);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);

  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('party_profile', { p_party: Number(id) });
    setFailed(!!error);
    if (!error) setP((data as PartyProfile | null) ?? null);
  }, [id]);
  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );

  async function join() {
    if (!p) return;
    setBusy(true);
    const { error } = await supabase.rpc('join_party', { p_party: p.id });
    setBusy(false);
    setToast({ id: Date.now(), text: error ? errorText(error) : t('{n} partisine katıldın', { n: p.name }), tone: error ? 'error' : 'reward' });
    if (!error) await Promise.all([load(), refresh()]);
  }

  const num = (v: string) => Math.max(0, Number(v.replace(',', '.')) || 0);
  async function moneyOp(fn: 'donate_to_party' | 'party_pay') {
    if (!p) return;
    setBusy(true);
    const args = fn === 'donate_to_party'
      ? { p_money: Math.floor(num(money)), p_gold: num(gold) }
      : { p_nickname: payTo, p_money: Math.floor(num(money)), p_gold: num(gold) };
    const { error } = await supabase.rpc(fn, args);
    setBusy(false);
    setToast({ id: Date.now(), text: error ? errorText(error) : fn === 'donate_to_party' ? t('Bağışın partinin kasasına geçti') : t('Ödeme yapıldı'), tone: error ? 'error' : 'reward' });
    if (!error) {
      setMoney('');
      setGold('');
      await Promise.all([load(), refresh()]);
    }
  }
  const amountsOk = num(money) > 0 || num(gold) > 0;

  return (
    <View style={{ flex: 1 }}>
      <Screen section="siyaset" title={p ? p.name : t('Parti')} subtitle={p?.state ? trName(p.state.name) : ''}>
        {p === undefined ? (
          <Loading failed={failed} onRetry={load} color={colors.gold} />
        ) : p === null ? (
          <Panel>
            <Text style={styles.muted}>{t('Bu parti artık yok.')}</Text>
          </Panel>
        ) : (
          <View style={styles.cols}>
            <Panel style={{ width: 280, borderLeftWidth: 4, borderLeftColor: p.color }}>
              <Text style={styles.title}>{p.name}</Text>
              {p.description ? <Text style={styles.body}>{p.description}</Text> : null}
              {p.state ? (
                <Pressable accessibilityRole="link" onPress={() => router.navigate({ pathname: '/devlet/[id]', params: { id: String(p.state!.id) } })} style={styles.link}>
                  <Text style={{ color: colors.gold, fontWeight: '800' }}>{trName(p.state.name)} ›</Text>
                </Pressable>
              ) : null}
              <Text style={styles.muted}>
                {t('Genel başkan: {n}', { n: p.leader ?? '—' })} · {t('{m} üye · {s} sandalye', { m: p.members.length, s: p.seats })}
              </Text>
              {p.is_member ? (
                <Text style={[styles.small, { color: colors.friend }]}>{t('Bu partinin üyesisin.')}</Text>
              ) : p.can_join ? (
                <GameButton tone="gold" label={t('Partiye katıl')} onPress={join} disabled={busy} />
              ) : (
                <Text style={styles.small}>{t('Yalnızca bu devletin partisiz vatandaşları katılabilir.')}</Text>
              )}
            </Panel>
            <View style={{ flex: 1, gap: 10 }}>
            <Panel>
              <PanelTitle>{t('Parti kasası')}</PanelTitle>
              <View style={{ flexDirection: 'row', gap: 16 }}>
                <Text style={[styles.big, { color: colors.money }]}>{withMoney(formatMoney(p.treasury.money), 18)}</Text>
                <Text style={[styles.big, { color: colors.gold }]}>{formatGoldInt(p.treasury.gold)} <Text style={styles.small}>{t('altın')}</Text></Text>
              </View>
              {p.is_member ? (
                <>
                  <View style={{ flexDirection: 'row', gap: 6 }}>
                    <TextInput accessibilityLabel={t('Para')} value={money} onChangeText={setMoney} placeholder={t('Para')} placeholderTextColor={colors.faint} keyboardType="number-pad" style={[styles.input, { flex: 1 }]} />
                    <TextInput accessibilityLabel={t('Altın')} value={gold} onChangeText={setGold} placeholder={t('Altın')} placeholderTextColor={colors.faint} keyboardType="decimal-pad" style={[styles.input, { flex: 1 }]} />
                  </View>
                  <GameButton label={t('Kasaya bağışla')} onPress={() => moneyOp('donate_to_party')} disabled={busy || !amountsOk} />
                  {p.is_leader ? (
                    <>
                      <SelectField
                        label={t('Kasadan ödeme yapılacak üye')}
                        value={payTo}
                        placeholder={t('Üye seç')}
                        options={p.members.map((m) => ({ key: m.nickname, label: m.nickname, sub: t('Sv {l}', { l: m.level }) }))}
                        onChange={setPayTo}
                      />
                      <GameButton tone="gold" label={t('Kasadan öde')} onPress={() => moneyOp('party_pay')} disabled={busy || !amountsOk || !payTo} />
                    </>
                  ) : null}
                </>
              ) : null}
              {p.top_donors.length ? (
                <>
                  <Text style={styles.section}>{t('EN ÇOK BAĞIŞ YAPANLAR')}</Text>
                  {p.top_donors.map((d) => (
                    <View key={d.nickname} style={styles.rowBetween}>
                      <Text style={styles.muted}>{d.nickname}</Text>
                      <Text style={styles.small}>
                        {withMoney(formatMoney(d.money))} · {formatGoldInt(d.gold)} {t('altın')}
                      </Text>
                    </View>
                  ))}
                </>
              ) : null}
              {p.ledger.length ? (
                <>
                  <Text style={styles.section}>{t('SON HAREKETLER')}</Text>
                  {p.ledger.map((l, i) => (
                    <View key={i} style={styles.rowBetween}>
                      <Text style={[styles.small, { color: l.kind === 'donation' ? colors.friend : colors.gold }]} numberOfLines={1}>
                        {l.kind === 'donation' ? t('{n} bağışladı', { n: l.nickname ?? '—' }) : t('{n} kişisine ödendi', { n: l.nickname ?? '—' })}
                      </Text>
                      <Text style={styles.small}>
                        {withMoney([l.money ? formatMoney(l.money) : null, Number(l.gold) ? `${formatGoldInt(l.gold)} ${t('altın')}` : null].filter(Boolean).join(' · '))} · {timeAgo(l.at)}
                      </Text>
                    </View>
                  ))}
                </>
              ) : null}
            </Panel>
            <Panel>
              <PanelTitle right={<Text style={styles.small}>{p.members.length}</Text>}>{t('Üyeler')}</PanelTitle>
              {p.members.map((m) => (
                <Pressable
                  key={m.nickname}
                  accessibilityRole="link"
                  onPress={() => router.navigate({ pathname: '/oyuncu/[nick]', params: { nick: m.nickname } })}
                  style={styles.row}>
                  <Text style={[styles.bold, { flex: 1 }]} numberOfLines={1}>
                    {m.nickname}
                  </Text>
                  <Text style={[styles.small, (m.leader || m.deputy) && { color: colors.gold }]}>
                    {[m.leader ? t('Genel başkan') : null, m.deputy ? t('Milletvekili') : null, t('Sv {l}', { l: m.level })].filter(Boolean).join(' · ')}
                  </Text>
                </Pressable>
              ))}
            </Panel>
            </View>
          </View>
        )}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  title: { color: colors.text, fontSize: 20, fontWeight: '900' },
  body: { color: colors.text, fontSize: 14 },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  link: { minHeight: 44, justifyContent: 'center' },
  row: { minHeight: 44, flexDirection: 'row', alignItems: 'center', gap: 8 },
  rowBetween: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', gap: 6, minHeight: 26 },
  big: { fontSize: 20, fontWeight: '900' },
  section: { color: colors.muted, fontSize: 10.5, fontWeight: '800', letterSpacing: 0.5, marginTop: 4 },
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
});
