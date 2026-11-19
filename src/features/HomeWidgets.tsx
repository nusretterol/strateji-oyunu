import { withMoney } from '@/components/Money';
import { router, type Href } from 'expo-router';
import { Pressable, StyleSheet, Text, View, type ViewStyle } from 'react-native';

import { GameButton, Panel, PanelTitle } from '@/components/ui';
import { devColor } from '@/game/devScore';
import { formatGold, formatMoneyFull } from '@/game/format';
import { resourceColors } from '@/game/resourceColors';
import { resourceNames, type ResourceKey } from '@/game/types';
import { formatDuration } from '@/game/useNow';
import { t, trName } from '@/i18n';
import { colors, radius } from '@/theme';

export type HomeOverview = {
  region: {
    id: number;
    name: string;
    dev_score: number;
    state: string | null;
    state_color: string | null;
    president: string | null;
    tax_pct: number | null;
    present: number;
    war_here: boolean;
  };
  front: {
    id: number;
    kind: 'attack' | 'revolution' | 'training';
    reason: 'army' | 'state' | 'training';
    side: 'attacker' | 'defender';
    region: string | null;
    attacker: string | null;
    defender: string | null;
    attacker_damage: number;
    defender_damage: number;
    ends_at: string | null;
    my_damage: number;
  } | null;
  per_10: number;
  market: { item: ResourceKey; price: number | null }[];
  chat: { nickname: string; body: string; at: string } | null;
  online: number;
  ranks: { level: number; damage: number };
};

// Ana sayfadaki öne çıkan cephe: ordu emri, devletinin savaşı ya da eğitim savaşı. Buradan doğrudan vurulur.
export function FrontCard({
  front,
  per10,
  energy,
  step,
  now,
  busy,
  onHit,
  style,
}: {
  style?: ViewStyle;
  front: HomeOverview['front'];
  per10: number;
  energy: number;
  step: number;
  now: number;
  busy: boolean;
  onHit: (energy: number) => void;
}) {
  if (!front) {
    return (
      <Panel style={[styles.card, style]}>
        <PanelTitle>{t('Cephe')}</PanelTitle>
        <Text style={styles.muted}>{t('Açık savaş yok.')}</Text>
      </Panel>
    );
  }
  const all = Math.floor(energy / step) * step;
  const total = Number(front.attacker_damage) + Number(front.defender_damage);
  const attShare = total > 0 ? Number(front.attacker_damage) / total : 0.5;
  const left = front.ends_at ? new Date(front.ends_at).getTime() - now : null;
  const title =
    front.kind === 'training'
      ? t('Eğitim savaşı')
      : front.kind === 'revolution'
        ? t('{r} devrimi', { r: front.region ?? '' })
        : t('{r} cephesi', { r: front.region ?? '' });
  const tag = front.reason === 'army' ? t('ORDU EMRİ') : front.reason === 'state' ? t('DEVLETİN SAVAŞIYOR') : t('ANTRENMAN');
  const tagColor = front.reason === 'training' ? colors.xp : colors.enemy;
  const attName = front.attacker === 'Devrimciler' ? t('Devrimciler') : trName(front.attacker);
  const sideName = front.side === 'attacker' ? attName : trName(front.defender);

  return (
    <Panel style={[styles.card, { flex: 1.5, borderColor: tagColor, borderWidth: front.reason === 'training' ? 0 : 2 }, style]}>
      <View style={styles.rowBetween}>
        <Text style={[styles.tag, { color: tagColor }]}>{tag}</Text>
        {left !== null ? <Text style={[styles.bold, { color: colors.enemy }]}>{formatDuration(Math.max(0, left))}</Text> : null}
      </View>
      <Pressable accessibilityRole="button" onPress={() => router.navigate('/savas')}>
        <Text style={styles.title} numberOfLines={1}>
          {title} ›
        </Text>
      </Pressable>
      {front.kind !== 'training' ? (
        <>
          <View style={styles.bar}>
            <View style={{ flex: Math.max(0.02, attShare), backgroundColor: colors.enemy }} />
            <View style={{ flex: Math.max(0.02, 1 - attShare), backgroundColor: colors.friend }} />
          </View>
          <View style={styles.rowBetween}>
            <Text style={[styles.small, { color: colors.enemy }]} numberOfLines={1}>
              {attName} · {formatGold(front.attacker_damage)}
            </Text>
            <Text style={[styles.small, { color: colors.friend }]} numberOfLines={1}>
              {formatGold(front.defender_damage)} · {trName(front.defender)}
            </Text>
          </View>
        </>
      ) : null}
      <Text style={styles.small}>
        {t('Tarafın: {s}', { s: sideName })} · {t('Senin hasarın: {d}', { d: formatGold(front.my_damage) })}
      </Text>
      <View style={{ flexDirection: 'row', gap: 6, marginTop: 'auto' }}>
        <GameButton
          tone="enemy"
          style={{ flex: 1 }}
          label={t('Vur · {d}', { d: formatGold(per10) })}
          onPress={() => onHit(step)}
          disabled={busy || energy < step}
        />
        <GameButton
          tone="enemy"
          style={{ flex: 1 }}
          label={t('Tümü · {n}', { n: all })}
          onPress={() => onHit(all)}
          disabled={busy || all < step * 2}
        />
      </View>
    </Panel>
  );
}

export function RegionCard({ region }: { region: HomeOverview['region'] }) {
  return (
    <Pressable accessibilityRole="button" accessibilityHint={t('Haritayı aç')} onPress={() => router.navigate('/harita')} style={{ flex: 1 }}>
      <Panel style={styles.card}>
        <PanelTitle right={<View style={[styles.dot, { backgroundColor: devColor(region.dev_score) }]} />}>{t('Bölgen')}</PanelTitle>
        <Text style={styles.title} numberOfLines={1}>
          {region.name}
        </Text>
        <Text style={[styles.small, region.state_color ? { color: region.state_color } : null]} numberOfLines={1}>
          {region.state ? trName(region.state) : t('Devletsiz')}
        </Text>
        <Text style={styles.small} numberOfLines={1}>
          {t('Başkan {p}', { p: region.president ?? t('yok') })}
          {region.tax_pct !== null ? ` · ${t('Vergi %{x}', { x: region.tax_pct })}` : ''}
        </Text>
        <Text style={styles.small}>
          {t('Puan {s}', { s: region.dev_score })} · {t('{n} oyuncu burada', { n: region.present })}
        </Text>
        {region.war_here ? <Text style={[styles.small, { color: colors.enemy, fontWeight: '800' }]}>⚔ {t('Bu ilde savaş var')}</Text> : null}
      </Panel>
    </Pressable>
  );
}

export function MarketCard({ market }: { market: HomeOverview['market'] }) {
  return (
    <Pressable accessibilityRole="button" accessibilityHint={t('Pazarı aç')} onPress={() => router.navigate('/pazar')} style={{ flex: 1 }}>
      <Panel style={styles.card}>
        <PanelTitle>{t('Pazar')}</PanelTitle>
        {market.map((m) => (
          <View key={m.item} style={styles.rowBetween}>
            <Text style={[styles.small, { color: resourceColors[m.item] }]}>{resourceNames[m.item]}</Text>
            <Text style={styles.bold}>{m.price !== null ? withMoney(formatMoneyFull(m.price)) : '—'}</Text>
          </View>
        ))}
        <Text style={styles.tiny}>{t('En ucuz satış fiyatı (para)')}</Text>
      </Panel>
    </Pressable>
  );
}

export function ChatCard({ chat, online }: { chat: HomeOverview['chat']; online: number }) {
  return (
    <Pressable accessibilityRole="button" accessibilityHint={t('Sohbeti aç')} onPress={() => router.navigate('/sohbet' as Href)} style={{ flex: 1 }}>
      <Panel style={styles.card}>
        <PanelTitle right={<Text style={[styles.small, { color: colors.friend }]}>● {t('{n} çevrimiçi', { n: online })}</Text>}>{t('Dünya')}</PanelTitle>
        {chat ? (
          <>
            <Text style={[styles.bold, { color: colors.money }]} numberOfLines={1}>
              {chat.nickname}
            </Text>
            <Text style={styles.muted} numberOfLines={3}>
              {chat.body}
            </Text>
          </>
        ) : (
          <Text style={styles.muted}>{t('Henüz mesaj yok. İlk mesajı sen yaz.')}</Text>
        )}
        <Text style={[styles.small, { marginTop: 'auto', color: colors.money, fontWeight: '800' }]}>{t('Sohbete katıl ›')}</Text>
      </Panel>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  card: { flex: 1, gap: 4, minHeight: 150 },
  rowBetween: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', gap: 6 },
  tag: { fontSize: 10.5, fontWeight: '900', letterSpacing: 1 },
  title: { color: colors.text, fontSize: 16, fontWeight: '900' },
  bold: { color: colors.text, fontSize: 13, fontWeight: '800' },
  muted: { color: colors.muted, fontSize: 12.5 },
  small: { color: colors.muted, fontSize: 11 },
  tiny: { color: colors.faint, fontSize: 10, marginTop: 'auto' },
  bar: { flexDirection: 'row', height: 8, borderRadius: radius.sm, overflow: 'hidden', backgroundColor: colors.line },
  dot: { width: 12, height: 12, borderRadius: 6 },
});
