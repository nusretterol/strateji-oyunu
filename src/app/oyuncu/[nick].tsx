import { router, useLocalSearchParams, type Href } from 'expo-router';
import { useEffect, useState } from 'react';
import { ActivityIndicator, Alert, Pressable, StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { GameButton, Panel, PanelTitle } from '@/components/ui';
import { formatGold } from '@/game/format';
import { errorText } from '@/game/GameProvider';
import { resourceColors } from '@/game/resourceColors';
import { resourceNames, type WeaponKey } from '@/game/types';
import { getLang, t, trName } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

type Profile = {
  nickname: string;
  level: number;
  strength: number;
  education: number;
  endurance: number;
  created_at: string;
  residence: string;
  location: string;
  state: { name: string; color: string; is_president: boolean } | null;
  party: { name: string; color: string; is_leader: boolean } | null;
  deputy: boolean;
  army: { name: string; is_commander: boolean } | null;
  war_damage: number;
  factories: number;
  workplace: string | null;
  premium: boolean;
  ranks: { level: number; damage: number; strength: number; damage_gap: number | null };
  power: { per_10: number; weapons: Partial<Record<WeaponKey, number>>; energy_max: number; energy_max_premium: number };
  is_me: boolean;
};

const weaponOrder: WeaponKey[] = ['tanks', 'aircraft', 'missiles'];

// Oyuncu profili: güç, savaştaki hasarı, sıralamadaki yeri, siyaset ve ordu bilgisi (bakiye gösterilmez).
export default function OyuncuProfili() {
  const { nick } = useLocalSearchParams<{ nick: string }>();
  const [p, setP] = useState<Profile | null | undefined>(undefined);
  const [badges, setBadges] = useState<{ key: string; title: string; icon: string }[]>([]);

  useEffect(() => {
    if (!nick) return;
    supabase.rpc('player_profile', { p_nickname: nick }).then(({ data }) => setP((data as Profile | null) ?? null));
    supabase.rpc('achievements_overview', { p_nickname: nick }).then(({ data }) => setBadges((data as typeof badges) ?? []));
  }, [nick]);

  const [blocked, setBlocked] = useState(false);
  const [paper, setPaper] = useState<{ id: number; name: string } | null>(null);
  useEffect(() => {
    if (nick) supabase.rpc('newspaper_info', { p_owner: nick }).then(({ data }) => setPaper((data as { paper: { id: number; name: string } | null } | null)?.paper ?? null));
  }, [nick]);
  useEffect(() => {
    if (nick) supabase.rpc('is_blocked', { p_nickname: nick }).then(({ data }) => setBlocked(data === true));
  }, [nick]);

  function toggleBlock() {
    if (!p) return;
    const block = !blocked;
    const go = async () => {
      const { error } = await supabase.rpc('block_player', { p_nickname: p.nickname, p_block: block });
      if (error) Alert.alert(t('Olmadı'), errorText(error));
      else setBlocked(block);
    };
    if (!block) return void go();
    Alert.alert(t('{n} engellensin mi?', { n: p.nickname }), t('Sana özel mesaj gönderemez. İstediğin zaman engeli kaldırabilirsin.'), [
      { text: t('Vazgeç'), style: 'cancel' },
      { text: t('Engelle'), style: 'destructive', onPress: go },
    ]);
  }

  const openRank = (k: 'level' | 'damage' | 'strength') => router.push(`/siralama?k=${k}` as Href);

  return (
    <Screen section="sohbet" title={nick ?? t('Oyuncu')} subtitle={p?.is_me ? t('Profilin') : t('Oyuncu profili')}>
      {p === undefined ? (
        <ActivityIndicator color={colors.money} />
      ) : p === null ? (
        <Panel>
          <Text style={styles.muted}>{t('Oyuncu bulunamadı.')}</Text>
        </Panel>
      ) : (
        <View style={styles.cols}>
          <View style={{ width: 250, gap: 10 }}>
            <Panel style={p.premium ? { borderWidth: 2, borderColor: colors.gold } : undefined}>
              <View style={{ flexDirection: 'row', alignItems: 'center', gap: 8 }}>
                <Text style={styles.title} numberOfLines={1}>
                  {p.nickname}
                </Text>
                {p.premium ? (
                  <View style={styles.badge}>
                    <Text style={styles.badgeText}>★ {t('PREMIUM')}</Text>
                  </View>
                ) : null}
              </View>
              <Text style={styles.muted}>
                {t('Seviye {l} · {d} tarihinden beri', { l: p.level, d: new Date(p.created_at).toLocaleDateString(getLang() === 'en' ? 'en-GB' : 'tr-TR') })}
              </Text>
              <View style={styles.stats}>
                <Stat label={t('Güç')} value={p.strength} color={colors.enemy} />
                <Stat label={t('Eğitim')} value={p.education} color={colors.xp} />
                <Stat label={t('Dayanık.')} value={p.endurance} color={colors.friend} />
              </View>
            </Panel>

            {!p.is_me ? (
              <View style={{ flexDirection: 'row', gap: 6 }}>
                <GameButton
                  label={blocked ? t('Engellendi') : t('Mesaj gönder')}
                  disabled={blocked}
                  onPress={() => router.navigate({ pathname: '/sohbet', params: { dm: p.nickname } })}
                  style={{ flex: 1 }}
                />
                <Pressable accessibilityRole="button" onPress={toggleBlock} style={styles.blockBtn}>
                  <Text style={{ color: blocked ? colors.friend : colors.enemy, fontWeight: '800', fontSize: 12 }}>{blocked ? t('Engeli kaldır') : t('Engelle')}</Text>
                </Pressable>
              </View>
            ) : null}

            <Panel>
              <PanelTitle right={<Text style={styles.small}>{badges.length}</Text>}>{t('Rozetler')}</PanelTitle>
              {badges.length === 0 ? (
                <Text style={styles.small}>{p.is_me ? t('Henüz rozetin yok. Başarımlardan kazan.') : t('Henüz rozeti yok.')}</Text>
              ) : (
                <View style={{ flexDirection: 'row', flexWrap: 'wrap', gap: 4 }}>
                  {badges.map((b) => (
                    <View key={b.key} accessibilityLabel={t(b.title)} style={styles.badgeIcon}>
                      <Text style={{ fontSize: 18 }}>{b.icon}</Text>
                    </View>
                  ))}
                </View>
              )}
            </Panel>

            <Panel>
              <PanelTitle>{t('Sıralama')}</PanelTitle>
              <View style={{ flexDirection: 'row', gap: 6 }}>
                <RankChip label={t('Seviye')} rank={p.ranks.level} onPress={() => openRank('level')} />
                <RankChip label={t('Hasar')} rank={p.ranks.damage} onPress={() => openRank('damage')} />
                <RankChip label={t('Güç')} rank={p.ranks.strength} onPress={() => openRank('strength')} />
              </View>
              {p.is_me ? (
                <View style={{ flexDirection: 'row', gap: 6 }}>
                  <Pressable accessibilityRole="button" onPress={() => router.push('/turnuva' as Href)} style={styles.linkChip}>
                    <Text style={[styles.small, { color: colors.gold, fontWeight: '800' }]}>🏆 {t('Turnuva')}</Text>
                  </Pressable>
                  <Pressable accessibilityRole="button" onPress={() => router.push('/basarimlar' as Href)} style={styles.linkChip}>
                    <Text style={[styles.small, { color: colors.xp, fontWeight: '800' }]}>🎖 {t('Başarımlar')}</Text>
                  </Pressable>
                </View>
              ) : null}
              {p.is_me && p.ranks.damage_gap ? (
                <Text style={styles.small}>{t('Bir üst sıraya çıkmak için {d} hasar daha ver.', { d: formatGold(p.ranks.damage_gap) })}</Text>
              ) : null}
              <Text style={styles.small}>{t('Tüm oyuncuları görmek için bir sıraya dokun.')}</Text>
            </Panel>
          </View>

          <Panel style={{ flex: 1, gap: 8 }}>
            <PanelTitle right={<Text style={[styles.bold, { color: colors.enemy }]}>{t('{d} toplam hasar', { d: formatGold(p.war_damage) })}</Text>}>
              {t('Savaş gücü')}
            </PanelTitle>
            <PowerRow label={t('Silahsız')} value={p.power.per_10} color={colors.text} />
            {weaponOrder.map((w) =>
              p.power.weapons[w] !== undefined ? <PowerRow key={w} label={resourceNames[w]} value={p.power.weapons[w]!} color={resourceColors[w]} /> : null,
            )}
            <Text style={styles.small}>{t('Değerler 10 enerjilik bir vuruşun hasarıdır. Güç ve seviye arttıkça büyür.')}</Text>

            <View style={styles.energyBox}>
              <EnergyCol title={t('{e} enerjiyle', { e: p.power.energy_max })} value={(p.power.energy_max / 10) * p.power.per_10} sub={t('Normal')} />
              <View style={styles.vsep} />
              <EnergyCol
                title={t('{e} enerjiyle', { e: p.power.energy_max_premium })}
                value={(p.power.energy_max_premium / 10) * p.power.per_10}
                sub={t('Premium')}
                gold
              />
            </View>
            {p.is_me ? (
              p.premium ? (
                <Text style={[styles.small, { color: colors.gold }]}>{t('Premium aktif: tam enerjiyle %{x} daha fazla vuruyorsun.', { x: Math.round((p.power.energy_max_premium / p.power.energy_max - 1) * 100) })}</Text>
              ) : (
                <GameButton
                  tone="gold"
                  label={t('Premium ile %{x} daha fazla vur ›', { x: Math.round((p.power.energy_max_premium / p.power.energy_max - 1) * 100) })}
                  onPress={() => router.navigate('/magaza')}
                />
              )
            ) : null}
            {p.is_me ? (
              <Pressable accessibilityRole="button" onPress={() => router.navigate('/statlar')} style={styles.link}>
                <Text style={{ color: colors.xp, fontWeight: '800' }}>{t('Gücünü artırmak için stat eğit ›')}</Text>
              </Pressable>
            ) : null}
          </Panel>

          <Panel style={{ width: 250 }}>
            <PanelTitle>{t('Siyaset ve ordu')}</PanelTitle>
            <Row label={t('İkamet')} value={p.residence} />
            <Row label={t('Bulunduğu il')} value={p.location} />
            <Row
              label={t('Devlet')}
              value={p.state ? `${trName(p.state.name)}${p.state.is_president ? ` · ${t('Başkan')}` : ''}` : t('Devletsiz')}
              color={p.state?.color}
              onPress={p.state ? () => openNamed('states', p.state!.name, '/devlet/[id]') : undefined}
            />
            <Row
              label={t('Parti')}
              value={p.party ? `${p.party.name}${p.party.is_leader ? ` · ${t('Genel başkan')}` : ''}${p.deputy ? ` · ${t('Milletvekili')}` : ''}` : t('Partisiz')}
              color={p.party?.color}
              onPress={p.party ? () => openNamed('parties', p.party!.name, '/parti/[id]') : undefined}
            />
            <Row label={t('Ordu')} value={p.army ? `${p.army.name}${p.army.is_commander ? ` · ${t('Komutan')}` : ''}` : t('Yok')} />
            <Row label={t('Fabrika')} value={String(p.factories)} />
            {p.workplace ? <Row label={t('İşyeri')} value={trName(p.workplace)} /> : null}
            {paper ? (
              <Pressable accessibilityRole="link" onPress={() => router.navigate({ pathname: '/gazete', params: { paper: String(paper.id) } })} style={styles.link}>
                <Text style={{ color: colors.money, fontWeight: '800' }}>📰 {t('Gazetesi: {n}', { n: paper.name })} ›</Text>
              </Pressable>
            ) : null}
            <Pressable accessibilityRole="button" onPress={() => router.back()} style={styles.link}>
              <Text style={{ color: colors.money, fontWeight: '800' }}>‹ {t('Geri')}</Text>
            </Pressable>
          </Panel>
        </View>
      )}
    </Screen>
  );
}

function Stat({ label, value, color }: { label: string; value: number; color: string }) {
  return (
    <View style={styles.stat}>
      <Text style={styles.small}>{label}</Text>
      <Text style={[styles.statValue, { color }]}>{value}</Text>
    </View>
  );
}

function RankChip({ label, rank, onPress }: { label: string; rank: number; onPress: () => void }) {
  const top = rank <= 3;
  return (
    <Pressable accessibilityRole="button" accessibilityLabel={t('{l} sıralaması: {r}.', { l: label, r: rank })} onPress={onPress} style={[styles.rank, top && { borderColor: colors.gold }]}>
      <Text style={styles.small}>{label}</Text>
      <Text style={[styles.rankValue, top && { color: colors.gold }]}>#{rank}</Text>
    </Pressable>
  );
}

function PowerRow({ label, value, color }: { label: string; value: number; color: string }) {
  return (
    <View style={styles.row}>
      <Text style={[styles.muted, { color }]}>{label}</Text>
      <Text style={[styles.bold, { color }]}>{t('{d} hasar', { d: formatGold(value) })}</Text>
    </View>
  );
}

function EnergyCol({ title, value, sub, gold }: { title: string; value: number; sub: string; gold?: boolean }) {
  return (
    <View style={{ flex: 1, alignItems: 'center', gap: 2 }}>
      <Text style={[styles.small, gold && { color: colors.gold }]}>{sub}</Text>
      <Text style={[styles.big, gold && { color: colors.gold }]}>{formatGold(Math.round(value))}</Text>
      <Text style={styles.small}>{title}</Text>
    </View>
  );
}

// Profilde yalnız ad var: kimliği adından bulup ilgili sayfaya gider
async function openNamed(table: 'states' | 'parties', name: string, pathname: '/devlet/[id]' | '/parti/[id]') {
  const { data } = await supabase.from(table).select('id').eq('name', name).maybeSingle();
  const id = (data as { id: number } | null)?.id;
  if (id) router.navigate({ pathname, params: { id: String(id) } });
}

function Row({ label, value, color, onPress }: { label: string; value: string; color?: string; onPress?: () => void }) {
  const body = (
    <>
      <Text style={styles.muted}>{label}</Text>
      <Text style={[styles.bold, color ? { color } : null]} numberOfLines={1}>
        {value}
        {onPress ? ' ›' : ''}
      </Text>
    </>
  );
  return onPress ? (
    <Pressable accessibilityRole="link" onPress={onPress} style={[styles.row, { minHeight: 44 }]}>
      {body}
    </Pressable>
  ) : (
    <View style={styles.row}>{body}</View>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  title: { color: colors.text, fontSize: 20, fontWeight: '800', flexShrink: 1 },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700', flexShrink: 1, textAlign: 'right' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.muted, fontSize: 10.5, fontWeight: '600' },
  big: { color: colors.text, fontSize: 22, fontWeight: '900' },
  stats: { flexDirection: 'row', gap: 6 },
  stat: { flex: 1, backgroundColor: colors.panelAlt, borderRadius: 10, paddingVertical: 6, alignItems: 'center' },
  statValue: { color: colors.text, fontSize: 18, fontWeight: '800' },
  row: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', gap: 10, minHeight: 28 },
  rank: { flex: 1, minHeight: 52, borderRadius: 10, borderWidth: 2, borderColor: colors.line, backgroundColor: colors.panelAlt, alignItems: 'center', justifyContent: 'center' },
  rankValue: { color: colors.text, fontSize: 18, fontWeight: '900' },
  badge: { backgroundColor: colors.goldBg, borderRadius: 6, paddingHorizontal: 6, paddingVertical: 2 },
  badgeText: { color: colors.gold, fontSize: 10, fontWeight: '900' },
  energyBox: { flexDirection: 'row', backgroundColor: colors.panelAlt, borderRadius: 12, paddingVertical: 10 },
  vsep: { width: 1, backgroundColor: colors.line },
  link: { minHeight: 44, justifyContent: 'center' },
  blockBtn: { minHeight: 44, paddingHorizontal: 12, borderRadius: 12, backgroundColor: colors.panelAlt, justifyContent: 'center' },
  linkChip: { flex: 1, minHeight: 40, borderRadius: 10, backgroundColor: colors.panelAlt, alignItems: 'center', justifyContent: 'center' },
  badgeIcon: { width: 34, height: 34, borderRadius: 17, backgroundColor: colors.panelAlt, alignItems: 'center', justifyContent: 'center' },
});
