import { router, type Href } from 'expo-router';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { Panel, PanelTitle, ProgressBar } from '@/components/ui';
import { formatGold } from '@/game/format';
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

// Ana üsteki ödül merkezi: rehber, günlük ödül, günlük görevler ve tamamlama bonusu.
export function QuestsPanel({ data, busy, act, now }: { data: Quests | null; busy: boolean; act: Act; now: number }) {
  if (!data) {
    return (
      <Panel style={{ width: 270 }}>
        <PanelTitle>{t('Görevler')}</PanelTitle>
      </Panel>
    );
  }
  const step = data.tutorial.find((x) => !x.claimed);
  const doneSteps = data.tutorial.filter((x) => x.claimed).length;
  const allClaimed = data.quests.every((q) => q.claimed);
  const left = Math.max(0, new Date(data.resets_at).getTime() - now);
  const h = Math.floor(left / 3_600_000);
  const m = Math.floor((left % 3_600_000) / 60_000);

  return (
    <View style={{ width: 270, gap: 10 }}>
      {step ? (
        <Panel style={{ borderWidth: 2, borderColor: colors.xp }}>
          <PanelTitle right={<Text style={styles.small}>{doneSteps}/{data.tutorial.length}</Text>}>{t('Rehber')}</PanelTitle>
          <View style={styles.dots}>
            {data.tutorial.map((x) => (
              <View key={x.step} style={[styles.dot, x.claimed && { backgroundColor: colors.xp }, x.step === step.step && { borderColor: colors.xp }]} />
            ))}
          </View>
          <Text style={styles.bold}>{t(step.title)}</Text>
          <Text style={styles.muted}>{t(step.hint)}</Text>
          {step.done ? (
            <RewardButton
              label={t('Ödülü al · +{g} altın', { g: formatGold(step.gold) })}
              disabled={busy}
              onPress={() => act('claim_tutorial', { p_step: step.step }, (g) => t('Rehber · +{g} altın', { g: formatGold(Number(g)) }))}
            />
          ) : (
            <GoButton label={t('Git ›  (+{g} altın)', { g: formatGold(step.gold) })} onPress={() => router.navigate(step.route as Href)} />
          )}
        </Panel>
      ) : null}

      <Panel>
        <PanelTitle right={<Text style={styles.small}>{t('{h}s {m}d sonra yenilenir', { h, m })}</Text>}>{t('Günlük görevler')}</PanelTitle>

        <View style={styles.row}>
          <View style={{ flex: 1 }}>
            <Text style={styles.bold}>{t('Günlük giriş ödülü')}</Text>
            <Text style={styles.small}>{t('Seri {n}. gün · 7. gün en büyük ödül', { n: data.daily_streak ?? 0 })}</Text>
          </View>
          {data.daily_claimed ? (
            <Text style={styles.claimed}>✓</Text>
          ) : (
            <SmallReward
              label={t('Al')}
              disabled={busy}
              onPress={() =>
                act('claim_daily_reward', {}, (r) => {
                  const x = r as { day: number; gold: number };
                  return t('Seri {n}. gün · +{g} altın', { n: x.day, g: formatGold(x.gold) });
                })
              }
            />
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
                    {formatGold(q.progress)} / {formatGold(q.target)} · +{formatGold(q.gold)} {t('altın')}
                    {q.money ? ` + ${formatGold(q.money)} ${t('para')}` : ''}
                  </Text>
                </Pressable>
                {q.claimed ? (
                  <Text style={styles.claimed}>✓</Text>
                ) : ready ? (
                  <SmallReward
                    label={`+${formatGold(q.gold)}`}
                    disabled={busy}
                    onPress={() => act('claim_quest', { p_quest: q.key }, (g) => t('Görev · +{g} altın', { g: formatGold(Number(g)) }) + (q.money ? ` · +${formatGold(q.money)} ${t('para')}` : ''))}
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
              +{formatGold(data.bonus_gold)} {t('altın')}
              {data.bonus_money ? ` + ${formatGold(data.bonus_money)} ${t('para')}` : ''}
            </Text>
          </View>
          {data.bonus_claimed ? (
            <Text style={styles.claimed}>✓</Text>
          ) : (
            <SmallReward
              label={t('Al')}
              disabled={busy || !allClaimed}
              onPress={() => act('claim_quest_bonus', {}, (g) => t('Bonus · +{g} altın', { g: formatGold(Number(g)) }) + (data.bonus_money ? ` · +${formatGold(data.bonus_money)} ${t('para')}` : ''))}
            />
          )}
        </View>
      </Panel>
    </View>
  );
}

function RewardButton({ label, onPress, disabled }: { label: string; onPress: () => void; disabled?: boolean }) {
  return (
    <Pressable accessibilityRole="button" disabled={disabled} onPress={onPress} style={[styles.reward, disabled && { opacity: 0.5 }]}>
      <Text style={styles.rewardText}>{label}</Text>
    </Pressable>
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

function GoButton({ label, onPress }: { label: string; onPress: () => void }) {
  return (
    <Pressable accessibilityRole="button" onPress={onPress} style={styles.goWide}>
      <Text style={{ color: colors.xp, fontWeight: '800' }}>{label}</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  bold: { color: colors.text, fontSize: 13, fontWeight: '700' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  row: { flexDirection: 'row', alignItems: 'center', gap: 8 },
  dots: { flexDirection: 'row', gap: 4 },
  dot: { flex: 1, height: 6, borderRadius: 3, backgroundColor: colors.line, borderWidth: 1, borderColor: 'transparent' },
  claimed: { color: colors.friend, fontWeight: '900', fontSize: 16, width: 44, textAlign: 'center' },
  go: { width: 44, height: 44, alignItems: 'center', justifyContent: 'center' },
  goWide: { minHeight: 44, borderRadius: 12, borderWidth: 2, borderColor: colors.xp, alignItems: 'center', justifyContent: 'center' },
  reward: {
    minHeight: 44,
    borderRadius: 12,
    backgroundColor: colors.gold,
    borderBottomWidth: 4,
    borderBottomColor: colors.goldDark,
    alignItems: 'center',
    justifyContent: 'center',
  },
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
