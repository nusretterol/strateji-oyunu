import { router, useFocusEffect, type Href } from 'expo-router';
import { useCallback, useEffect, useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { HeadlineTicker, type Headline } from '@/features/Headlines';
import { ChatCard, FrontCard, MarketCard, RegionCard, type HomeOverview } from '@/features/HomeWidgets';
import { QuestsPanel, type Quests } from '@/features/QuestsPanel';
import { GameButton, Panel, PanelTitle, ProgressBar } from '@/components/ui';
import { formatAmount, formatGold } from '@/game/format';
import { errorText, isPremium, useGame } from '@/game/GameProvider';
import { perkNames, resourceNames, resourceUnits, type ResourceKey } from '@/game/types';
import { formatDuration, useNow } from '@/game/useNow';
import { setLang, t, useLang } from '@/i18n';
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
    const pay = Number(r.wage_gold) > 0 ? `+${formatGold(r.wage_gold)} ${t('altın')}` : `+${formatAmount(r.wage_money)} ${t('para')}`;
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
      text: `${t('{d} hasar · +{x} XP', { d: formatGold(r.damage), x: r.xp })}${Number(r.gold) > 0 ? ` · +${formatGold(r.gold)} ${t('altın')}` : ''}`,
      tone: 'reward',
    });
    await Promise.all([refresh(), loadHome(), loadQuests()]);
  }

  async function rush() {
    setBusy(true);
    const { data, error } = await supabase.rpc('rush_perk');
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    setToast({ id: Date.now(), text: t('Stat tamamlandı · −{g} altın', { g: formatGold(Number(data)) }), tone: 'reward' });
    await refresh();
  }

  const perkLeft = perk ? new Date(perk.ends_at).getTime() - now : 0;
  const perkTotal = perk ? new Date(perk.ends_at).getTime() - new Date(perk.started_at).getTime() : 1;
  const rushCost = Math.max(1, Math.ceil(perkLeft / 600000)) * (config.perk_rush_gold_per_10min ?? 1);

  return (
    <View style={{ flex: 1 }}>
      <Screen section="index" title={t('Ana üs')} subtitle={region ? region.name : ''}>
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
            <View style={{ flexDirection: 'row', gap: 6 }}>
              <Pressable accessibilityRole="button" accessibilityLabel={t('Seviye sıralaması')} onPress={() => router.push('/siralama?k=level' as Href)} style={styles.chipLink}>
                <Text style={[styles.rankNum, { color: colors.xp }]}>#{home?.ranks.level ?? '…'}</Text>
                <Text style={styles.small}>{t('Seviye')}</Text>
              </Pressable>
              <Pressable accessibilityRole="button" accessibilityLabel={t('Hasar sıralaması')} onPress={() => router.push('/siralama?k=damage' as Href)} style={styles.chipLink}>
                <Text style={[styles.rankNum, { color: colors.enemy }]}>#{home?.ranks.damage ?? '…'}</Text>
                <Text style={styles.small}>{t('Hasar')}</Text>
              </Pressable>
            </View>
            <View style={{ flexDirection: 'row', gap: 6 }}>
              <Pressable accessibilityRole="button" onPress={() => router.push('/turnuva' as Href)} style={styles.chipLink}>
                <Text style={[styles.small, { color: colors.gold, fontWeight: '800' }]}>🏆 {t('Turnuva')}</Text>
              </Pressable>
              <Pressable accessibilityRole="button" onPress={() => router.push('/basarimlar' as Href)} style={styles.chipLink}>
                <Text style={[styles.small, { color: colors.xp, fontWeight: '800' }]}>🎖 {t('Başarımlar')}</Text>
              </Pressable>
            </View>
            <Pressable accessibilityRole="button" onPress={() => router.push('/gazete' as Href)} style={[styles.chipLink, { flex: 0 }]}>
              <Text style={[styles.small, { color: colors.money, fontWeight: '800' }]}>📰 {t('Gazete')}</Text>
            </Pressable>
            <LangSwitch />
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
              <Pressable accessibilityRole="button" onPress={() => router.navigate('/statlar')} style={styles.empty}>
                <Text style={styles.muted}>{t('Şu an eğitim yok.')}</Text>
                <Text style={[styles.bold, { color: colors.xp }]}>{t('Stat başlat ›')}</Text>
              </Pressable>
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
                      ? t('Açık · sen yokken enerjin 30 dakikada bir fabrikanda harcanır')
                      : t('Kapalı · açınca sen yokken de maaş kazanırsın')
                    : t('Premium özelliği · Mağaza ›')}
                </Text>
              </View>
            </Pressable>
          </Panel>

          <QuestsPanel data={quests} busy={busy} act={act} now={now} />
        </View>
        {home ? (
          <View style={styles.strip}>
            <FrontCard front={home.front} per10={home.per_10} energy={player.energy} step={workEnergy} now={now} busy={busy} onHit={hit} />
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

// Dil seçimi: Türkçe / English
function LangSwitch() {
  const lang = useLang();
  return (
    <View style={{ flexDirection: 'row', gap: 6 }}>
      {(['tr', 'en'] as const).map((l) => (
        <Pressable
          key={l}
          accessibilityRole="radio"
          accessibilityState={{ selected: lang === l }}
          onPress={() => setLang(l)}
          style={[styles.lang, lang === l && { borderColor: colors.friend }]}>
          <Text style={{ color: lang === l ? colors.friend : colors.muted, fontWeight: '800', fontSize: 12 }}>{l === 'tr' ? 'Türkçe' : 'English'}</Text>
        </Pressable>
      ))}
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
  small: { color: colors.faint, fontSize: 11 },
  chipLink: { flex: 1, minHeight: 48, borderRadius: 8, backgroundColor: colors.panelAlt, alignItems: 'center', justifyContent: 'center' },
  rankNum: { fontSize: 16, fontWeight: '900' },
  strip: { flexDirection: 'row', gap: 10 },
  autoRow: { minHeight: 44, flexDirection: 'row', alignItems: 'center', gap: 10 },
  switch: { width: 44, height: 26, borderRadius: 13, backgroundColor: colors.line, padding: 3, alignItems: 'flex-start', justifyContent: 'center' },
  knob: { width: 20, height: 20, borderRadius: 10, backgroundColor: colors.text },
  rowBetween: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' },
  stats: { flexDirection: 'row', gap: 6 },
  lang: { flex: 1, minHeight: 36, borderRadius: 10, borderWidth: 2, borderColor: colors.line, alignItems: 'center', justifyContent: 'center' },
  stat: { flex: 1, backgroundColor: colors.panelAlt, borderRadius: 10, paddingVertical: 6, alignItems: 'center' },
  statLabel: { color: colors.muted, fontSize: 10.5, fontWeight: '600' },
  statValue: { color: colors.text, fontSize: 18, fontWeight: '800' },
  empty: { minHeight: 56, borderRadius: 12, backgroundColor: colors.panelAlt, padding: 10, gap: 2, justifyContent: 'center' },
});
