import { withMoney } from '@/components/Money';
import { router, type Href } from 'expo-router';
import type { ReactNode } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { Panel, PanelTitle, ProgressBar } from '@/components/ui';
import { openDailyCalendar } from '@/features/DailyCalendar';
import { formatGold, formatGoldInt, formatMoneyFull } from '@/game/format';
import { t } from '@/i18n';
import { colors } from '@/theme';

export type Quests = {
  resets_at: string;
  quests: { key: string; title: string; target: number; gold: number; money?: number; route: string; progress: number; claimed: boolean }[];
  bonus_gold: number;
  bonus_money?: number;
  bonus_claimed: boolean;
  daily_claimed: boolean;
  daily_streak: number | null;
  tutorial: { step: number; title: string; hint: string; gold: number; route: string; done: boolean; claimed: boolean }[];
};

type Act = (fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) => void;

// Ana üsteki sağ sütun: üstte verilen kart (hızlı saldırı), giriş takvimi, günlük görevler ve tamamlama bonusu.
// Rehber burada değil; sağ alttaki Rehber düğmesinden izlenir.
export function QuestsPanel({ data, busy, act, now, header }: { data: Quests | null; busy: boolean; act: Act; now: number; header?: ReactNode }) {
  if (!data) {
    return (
      <Panel style={{ width: 270 }}>
        <PanelTitle>{t('Görevler')}</PanelTitle>
      </Panel>
    );
  }
  const allClaimed = data.quests.every((q) => q.claimed);
  const left = Math.max(0, new Date(data.resets_at).getTime() - now);
  const h = Math.floor(left / 3_600_000);
  const m = Math.floor((left % 3_600_000) / 60_000);

  return (
    <View style={{ width: 270, gap: 10 }}>
      {header}

      <Panel>
        <PanelTitle right={<Text style={styles.small}>{t('{h}s {m}d sonra yenilenir', { h, m })}</Text>}>{t('Günlük görevler')}</PanelTitle>

        <View style={styles.row}>
          <View style={{ flex: 1 }}>
            <Text style={styles.bold}>{t('Günlük giriş ödülü')}</Text>
            <Text style={styles.small}>{t('30 günlük takvim · 7, 14, 21 ve 30. gün sandık')}</Text>
          </View>
          {data.daily_claimed ? (
            <Pressable accessibilityRole="button" accessibilityLabel={t('Giriş takvimini aç')} onPress={openDailyCalendar} style={styles.go}>
              <Text style={styles.claimed}>✓</Text>
            </Pressable>
          ) : (
            <SmallReward label={t('Al')} disabled={busy} onPress={openDailyCalendar} />
          )}
        </View>

        {data.quests.map((q) => {
          const ready = q.progress >= q.target && !q.claimed;
          return (
            <View key={q.key} style={{ gap: 3 }}>
              <View style={styles.row}>
                <Pressable accessibilityRole="button" onPress={() => router.navigate(q.route as Href)} style={{ flex: 1, minHeight: 32, justifyContent: 'center' }}>
                  <Text style={[styles.bold, q.claimed && { color: colors.faint }]} numberOfLines={1}>
                    {t(q.title)}
                  </Text>
                  <Text style={styles.small}>
                    {formatGoldInt(q.progress)} / {formatGoldInt(q.target)} · +{formatGoldInt(q.gold)} {t('altın')}
                    {q.money ? withMoney(` + ${formatMoneyFull(q.money)}`) : ''}
                  </Text>
                </Pressable>
                {q.claimed ? (
                  <Text style={styles.claimed}>✓</Text>
                ) : ready ? (
                  <SmallReward
                    label={`+${formatGold(q.gold)}`}
                    disabled={busy}
                    onPress={() => act('claim_quest', { p_quest: q.key }, (g) => t('Görev · +{g} altın', { g: formatGoldInt(Number(g)) }) + (q.money ? ` · +${formatGoldInt(q.money)} ${t('para')}` : ''))}
                  />
                ) : (
                  <Pressable accessibilityRole="button" accessibilityLabel={t('{q} ekranına git', { q: t(q.title) })} onPress={() => router.navigate(q.route as Href)} style={styles.go}>
                    <Text style={{ color: colors.muted, fontWeight: '900', fontSize: 16 }}>›</Text>
                  </Pressable>
                )}
              </View>
              {!q.claimed ? <ProgressBar value={q.progress / q.target} color={ready ? colors.gold : colors.friend} height={5} /> : null}
            </View>
          );
        })}

        <View style={[styles.row, styles.bonus]}>
          <View style={{ flex: 1 }}>
            <Text style={[styles.bold, { color: colors.gold }]}>{t('Hepsini bitir bonusu')}</Text>
            <Text style={styles.small}>
              +{formatGoldInt(data.bonus_gold)} {t('altın')}
              {data.bonus_money ? withMoney(` + ${formatMoneyFull(data.bonus_money)}`) : ''}
            </Text>
          </View>
          {data.bonus_claimed ? (
            <Text style={styles.claimed}>✓</Text>
          ) : (
            <SmallReward
              label={t('Al')}
              disabled={busy || !allClaimed}
              onPress={() => act('claim_quest_bonus', {}, (g) => t('Bonus · +{g} altın', { g: formatGoldInt(Number(g)) }) + (data.bonus_money ? ` · +${formatGoldInt(data.bonus_money)} ${t('para')}` : ''))}
            />
          )}
        </View>
      </Panel>
    </View>
  );
}

function SmallReward({ label, onPress, disabled }: { label: string; onPress: () => void; disabled?: boolean }) {
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityState={{ disabled }}
      disabled={disabled}
      onPress={onPress}
      style={[styles.small_reward, disabled && { backgroundColor: colors.panelAlt }]}>
      <Text style={[styles.rewardText, disabled && { color: colors.muted }]}>{label}</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  bold: { color: colors.text, fontSize: 13, fontWeight: '700' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  row: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  claimed: { color: colors.friend, fontWeight: '900', fontSize: 16, width: 44, textAlign: 'center' },
  go: { width: 44, height: 44, alignItems: 'center', justifyContent: 'center' },
  small_reward: {
    minWidth: 52,
    minHeight: 40,
    paddingHorizontal: 8,
    borderRadius: 10,
    backgroundColor: colors.gold,
    alignItems: 'center',
    justifyContent: 'center',
  },
  rewardText: { color: '#2A1C00', fontWeight: '900', fontSize: 13 },
  bonus: { borderTopWidth: 1, borderTopColor: colors.line, paddingTop: 8 },
});
