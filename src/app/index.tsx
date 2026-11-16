import { router, useFocusEffect, type Href } from 'expo-router';
import { useCallback, useEffect, useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { onDailyClaimed } from '@/features/DailyCalendar';
import { EventBanner } from '@/features/EventBanner';
import { HeadlineTicker, timeAgo, type Headline } from '@/features/Headlines';
import { ChatCard, FrontCard, MarketCard, RegionCard, type HomeOverview } from '@/features/HomeWidgets';
import { QuestsPanel, type Quests } from '@/features/QuestsPanel';
import { GameButton, Panel, PanelTitle, ProgressBar } from '@/components/ui';
import { formatAmount, formatGold, formatGoldInt } from '@/game/format';
import { errorText, isPremium, useGame } from '@/game/GameProvider';
import { humanDuration, perkQuote } from '@/game/perkQuote';
import { perkNames, resourceNames, resourceUnits, type PerkTraining, type ResourceKey } from '@/game/types';
import { formatDuration, useNow } from '@/game/useNow';
import { t, translateError } from '@/i18n';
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

  const [news, setNews] = useState<Headline[]>([]);
  const [home, setHome] = useState<HomeOverview | null>(null);
  const loadHome = useCallback(async () => {
    const { data } = await supabase.rpc('home_overview');
    if (data) setHome(data as HomeOverview);
  }, []);
  useFocusEffect(
    useCallback(() => {
      loadQuests();
      loadHome();
      supabase.rpc('headlines').then(({ data }) => {
        if (Array.isArray(data)) setNews(data as Headline[]);
      });
    }, [loadQuests, loadHome]),
  );
  // Giriş takviminden ödül alınınca görev paneli güncellenir
  useEffect(() => onDailyClaimed(loadQuests), [loadQuests]);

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
    const pay = Number(r.wage_gold) > 0 ? `+${formatGoldInt(r.wage_gold)} ${t('altın')}` : `+${formatAmount(r.wage_money)} ${t('para')}`;
    setToast({ id: Date.now(), text: `${pay} · +${r.xp} XP`, tone: 'reward' });
    await Promise.all([refresh(), loadQuests()]);
  }

  async function hit(energy: number) {
    if (!home?.front) return;
    setBusy(true);
    const { data, error } = await supabase.rpc('hit_war', { p_war: home.front.id, p_side: home.front.side, p_energy: energy, p_weapon: null });
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    const r = data as { damage: number; xp: number; gold: number };
    setToast({
      id: Date.now(),
      text: `${t('{d} hasar · +{x} XP', { d: formatGoldInt(r.damage), x: r.xp })}${Number(r.gold) > 0 ? ` · +${formatGoldInt(r.gold)} ${t('altın')}` : ''}`,
      tone: 'reward',
      sound: 'hit',
    });
    await Promise.all([refresh(), loadHome(), loadQuests()]);
  }

  async function startPerk(p: PerkTraining['perk'], paidWith: 'money' | 'gold') {
    setBusy(true);
    const { error } = await supabase.rpc('start_perk', { p_perk: p, p_paid_with: paidWith });
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    setToast({ id: Date.now(), text: t('{p} eğitimi başladı', { p: perkNames[p] }), tone: 'reward' });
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
    setToast({ id: Date.now(), text: t('Stat tamamlandı · −{g} altın', { g: formatGoldInt(Number(data)) }), tone: 'reward' });
    await refresh();
  }

  const perkLeft = perk ? new Date(perk.ends_at).getTime() - now : 0;
  const perkTotal = perk ? new Date(perk.ends_at).getTime() - new Date(perk.started_at).getTime() : 1;
  const rushCost = Math.max(1, Math.ceil(perkLeft / 600000)) * (config.perk_rush_gold_per_10min ?? 1);

  return (
    <View style={{ flex: 1 }}>
      <Screen section="index" title={t('Ana üs')} subtitle={region ? region.name : ''}>
        <EventBanner />
        <View style={styles.cols}>
          <Panel style={{ width: 210 }}>
            <Pressable accessibilityRole="button" accessibilityHint={t('Profilini aç')} onPress={() => router.push(`/oyuncu/${encodeURIComponent(player.nickname)}` as Href)}>
              <Text style={styles.name}>{player.nickname} ›</Text>
            </Pressable>
            <Text style={styles.muted}>{t('Seviye {n}', { n: player.level })}</Text>
            <ProgressBar value={player.xp / xpNeed} color={colors.xp} height={10} />
            <Text style={styles.muted}>
              {formatAmount(player.xp)} / {formatAmount(xpNeed)} XP
            </Text>
            <View style={styles.stats}>
              <Stat label={t('Güç')} value={player.strength} />
              <Stat label={t('Eğitim')} value={player.education} />
              <Stat label={t('Dayanık.')} value={player.endurance} />
            </View>
            <View style={styles.power} accessibilityLabel={t('Savaş gücü')}>
              <Text style={styles.powerLabel}>⚔ {t('Savaş gücü')}</Text>
              <Text style={styles.powerValue}>{home ? formatGold(home.per_10) : '…'}</Text>
              <Text style={styles.small}>{t('10 enerjiyle verdiğin hasar')}</Text>
            </View>
            <View style={styles.links}>
              <ShortLink icon="🏆" label={t('Turnuva')} color={colors.gold} onPress={() => router.push('/turnuva' as Href)} />
              <ShortLink icon="🎖" label={t('Başarımlar')} color={colors.xp} onPress={() => router.push('/basarimlar' as Href)} />
            </View>
            <View style={styles.links}>
              <ShortLink icon="📰" label={t('Gazete')} color={colors.money} onPress={() => router.push('/gazete' as Href)} />
              <ShortLink icon="⚙" label={t('Ayarlar')} color={colors.muted} onPress={() => router.push('/ayarlar' as Href)} />
            </View>
            <Pressable accessibilityRole="button" onPress={signOut} style={{ marginTop: 'auto', minHeight: 44, justifyContent: 'center' }}>
              <Text style={{ color: colors.faint, fontSize: 12 }}>{t('Çıkış yap')}</Text>
            </Pressable>
          </Panel>

          <Panel style={{ flex: 1 }}>
            <PanelTitle>{t('Stat eğitimi')}</PanelTitle>
            {perk && perkLeft > 0 ? (
              <>
                <View style={styles.rowBetween}>
                  <Text style={styles.bold}>
                    {perkNames[perk.perk]} → {perk.target_level}
                  </Text>
                  <Text style={[styles.bold, { color: colors.xp }]}>{formatDuration(perkLeft)}</Text>
                </View>
                <ProgressBar value={1 - perkLeft / perkTotal} color={colors.xp} />
                <GameButton tone="gold" label={t('Altınla bitir · {g} altın', { g: rushCost })} onPress={rush} disabled={busy} />
              </>
            ) : perk ? (
              <GameButton tone="xp" label={t('Eğitim bitti · Topla')} onPress={refresh} />
            ) : (
              <View style={{ gap: 6 }}>
                {(['strength', 'education', 'endurance'] as const).map((p) => {
                  const edu = region?.education_index ?? 5;
                  const money = perkQuote(player[p] + 1, edu, 'money', isPremium(player), config);
                  const gold = perkQuote(player[p] + 1, edu, 'gold', isPremium(player), config);
                  return (
                    <View key={p} style={styles.perkRow}>
                      <Pressable accessibilityRole="button" accessibilityHint={t('Statlar ekranını aç')} onPress={() => router.navigate('/statlar')} style={{ width: 92 }}>
                        <Text style={styles.bold} numberOfLines={1}>
                          {perkNames[p]}
                        </Text>
                        <Text style={styles.small}>
                          {player[p]} → {player[p] + 1}
                        </Text>
                      </Pressable>
                      <QuickButton
                        label={`${humanDuration(money.seconds)} · ${formatAmount(money.money)}`}
                        a11y={t('{p} eğitimini parayla başlat', { p: perkNames[p] })}
                        color={colors.friend}
                        disabled={busy || player.money < money.money}
                        onPress={() => startPerk(p, 'money')}
                      />
                      <QuickButton
                        label={`${humanDuration(gold.seconds)} · ${formatGoldInt(gold.gold)} ${t('altın')}`}
                        a11y={t('{p} eğitimini altınla başlat', { p: perkNames[p] })}
                        color={colors.gold}
                        disabled={busy || player.gold < gold.gold}
                        onPress={() => startPerk(p, 'gold')}
                      />
                    </View>
                  );
                })}
              </View>
            )}
            <View style={{ flex: 1 }} />
            {workplace ? (
              <Pressable accessibilityRole="button" onPress={() => router.navigate('/pazar')}>
                <Text style={styles.muted}>
                  {t('İşyerin:')} <Text style={styles.bold}>{workplace.name}</Text> · {resourceNames[workplace.resource]} ({resourceUnits[workplace.resource]})
                  {workplace.region_id !== player.region_id ? ` · ${t('başka bölgede, yeni iş bul')}` : ''} ›
                </Text>
              </Pressable>
            ) : (
              <Pressable accessibilityRole="button" onPress={() => router.navigate('/pazar')} style={styles.empty}>
                <Text style={styles.muted}>{t('Bir fabrikada çalışmıyorsun.')}</Text>
                <Text style={[styles.bold, { color: colors.shop }]}>{t('Fabrika seç ›')}</Text>
              </Pressable>
            )}
            <View style={{ flexDirection: 'row', gap: 8 }}>
              <GameButton
                style={{ flex: 1 }}
                label={busy ? '…' : t('Çalış · {n} enerji', { n: workEnergy })}
                onPress={() => work(workEnergy)}
                disabled={busy || !workplace || player.energy < workEnergy}
              />
              <GameButton
                style={{ flex: 1 }}
                tone="xp"
                label={t('Tümü · {n} enerji', { n: allEnergy })}
                onPress={() => work(allEnergy)}
                disabled={busy || !workplace || allEnergy < workEnergy * 2}
              />
            </View>
            <Pressable
              accessibilityRole="switch"
              accessibilityState={{ checked: !!player.auto_work, disabled: busy }}
              accessibilityLabel={t('Otomatik çalışma')}
              disabled={busy}
              onPress={() =>
                isPremium(player)
                  ? act('set_auto_work', { p_on: !player.auto_work }, (on) => (on ? t('Otomatik çalışma açıldı') : t('Otomatik çalışma kapandı')))
                  : router.navigate('/magaza')
              }
              style={styles.autoRow}>
              <View style={[styles.switch, player.auto_work && { backgroundColor: colors.gold, alignItems: 'flex-end' }]}>
                <View style={styles.knob} />
              </View>
              <View style={{ flex: 1 }}>
                <Text style={styles.bold}>{t('Otomatik çalışma')}</Text>
                <Text style={styles.small}>
                  {isPremium(player)
                    ? player.auto_work
                      ? t('Açık · enerjin 10 dakikada bir fabrikanda harcanır')
                      : t('Kapalı · açınca sen yokken de maaş kazanırsın')
                    : t('Premium özelliği · Mağaza ›')}
                </Text>
                {isPremium(player) && player.auto_work && player.auto_work_note ? (
                  <Text style={[styles.small, { color: colors.enemy }]} numberOfLines={2}>
                    {t('Son deneme çalışamadı: {e}', { e: translateError(player.auto_work_note) })}
                  </Text>
                ) : isPremium(player) && player.auto_work && player.auto_work_at ? (
                  <Text style={[styles.small, { color: colors.friend }]}>{t('Son otomatik çalışma: {t}', { t: timeAgo(player.auto_work_at) })}</Text>
                ) : null}
              </View>
            </Pressable>
          </Panel>

          <QuestsPanel
            data={quests}
            busy={busy}
            act={act}
            now={now}
            header={
              home ? (
                <FrontCard front={home.front} per10={home.per_10} energy={player.energy} step={workEnergy} now={now} busy={busy} onHit={hit} style={{ flex: 0, minHeight: 0 }} />
              ) : null
            }
          />
        </View>
        {home ? (
          <View style={styles.strip}>
            <RegionCard region={home.region} />
            <MarketCard market={home.market} />
            <ChatCard chat={home.chat} online={home.online} />
          </View>
        ) : null}
        <HeadlineTicker items={news} />
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

// Profil kartındaki kısayol (simge ve yazı tek satırda, sığmazsa küçülür)
function ShortLink({ icon, label, color, onPress }: { icon: string; label: string; color: string; onPress: () => void }) {
  return (
    <Pressable accessibilityRole="button" accessibilityLabel={label} onPress={onPress} style={styles.chipLink}>
      <Text style={[styles.small, { color, fontWeight: '800' }]} numberOfLines={1} adjustsFontSizeToFit minimumFontScale={0.75}>
        {icon} {label}
      </Text>
    </Pressable>
  );
}

// Stat eğitimini ana üsten tek dokunuşla başlatan küçük düğme
function QuickButton({ label, a11y, color, disabled, onPress }: { label: string; a11y: string; color: string; disabled: boolean; onPress: () => void }) {
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={a11y}
      accessibilityState={{ disabled }}
      disabled={disabled}
      onPress={onPress}
      style={({ pressed }) => [styles.quick, { borderColor: disabled ? colors.line : color }, pressed && { opacity: 0.7 }]}>
      <Text style={[styles.quickText, { color: disabled ? colors.muted : color }]} numberOfLines={1} adjustsFontSizeToFit minimumFontScale={0.7}>
        {label}
      </Text>
    </Pressable>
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
  small: { color: colors.faint, fontSize: 11 },
  chipLink: { flex: 1, minHeight: 44, borderRadius: 8, backgroundColor: colors.panelAlt, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 4 },
  links: { flexDirection: 'row', gap: 6 },
  power: { backgroundColor: colors.panelAlt, borderRadius: 10, paddingVertical: 6, paddingHorizontal: 10, gap: 1 },
  powerLabel: { color: colors.enemy, fontSize: 11, fontWeight: '800' },
  powerValue: { color: colors.text, fontSize: 20, fontWeight: '900' },
  perkRow: { flexDirection: 'row', alignItems: 'center', gap: 6 },
  quick: { flex: 1, minHeight: 44, borderRadius: 10, borderWidth: 2, alignItems: 'center', justifyContent: 'center', paddingHorizontal: 4 },
  quickText: { fontSize: 12, fontWeight: '800' },
  strip: { flexDirection: 'row', gap: 10 },
  autoRow: { minHeight: 44, flexDirection: 'row', alignItems: 'center', gap: 10 },
  switch: { width: 44, height: 26, borderRadius: 13, backgroundColor: colors.line, padding: 3, alignItems: 'flex-start', justifyContent: 'center' },
  knob: { width: 20, height: 20, borderRadius: 10, backgroundColor: colors.text },
  rowBetween: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' },
  stats: { flexDirection: 'row', gap: 6 },
  stat: { flex: 1, backgroundColor: colors.panelAlt, borderRadius: 10, paddingVertical: 6, alignItems: 'center' },
  statLabel: { color: colors.muted, fontSize: 10.5, fontWeight: '600' },
  statValue: { color: colors.text, fontSize: 18, fontWeight: '800' },
  empty: { minHeight: 56, borderRadius: 12, backgroundColor: colors.panelAlt, padding: 10, gap: 2, justifyContent: 'center' },
});
