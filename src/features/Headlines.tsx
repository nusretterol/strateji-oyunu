import { useEffect, useState } from 'react';
import { Pressable, StyleSheet, Text, View } from 'react-native';

import { t, trName } from '@/i18n';
import { colors, radius, touch } from '@/theme';

export type Headline = {
  at: string;
  kind: 'war_started' | 'revolution_started' | 'war_ended' | 'president_elected' | 'parliament_elected' | 'tax_changed';
  region?: string;
  attacker?: string | null;
  defender?: string | null;
  war?: 'attack' | 'revolution';
  winner?: 'attacker' | 'defender';
  new_state?: string | null;
  state?: string;
  name?: string | null;
  pct?: number;
};

// Sunucunun gönderdiği olayı okunur bir manşete çevirir.
export function headlineText(h: Headline): { text: string; color: string } {
  const r = h.region ?? '';
  switch (h.kind) {
    case 'war_started':
      return { text: t('{a}, {r} iline savaş açtı', { a: trName(h.attacker), r }), color: colors.enemy };
    case 'revolution_started':
      return { text: t('{r} ilinde devrim başladı', { r }), color: colors.enemy };
    case 'war_ended':
      if (h.war === 'revolution') {
        return h.winner === 'attacker'
          ? { text: t('{r} bağımsızlığını ilan etti: {s} kuruldu', { r, s: trName(h.new_state) }), color: colors.gold }
          : { text: t('{r} ilindeki devrim bastırıldı', { r }), color: colors.friend };
      }
      return h.winner === 'attacker'
        ? { text: t('{a}, {r} ilini fethetti', { a: trName(h.attacker), r }), color: colors.gold }
        : { text: t('{d}, {r} ilini savundu', { d: trName(h.defender), r }), color: colors.friend };
    case 'president_elected':
      return { text: t('{s} yeni başkanını seçti: {n}', { s: trName(h.state), n: h.name ?? '—' }), color: colors.xp };
    case 'parliament_elected':
      return { text: t('{s} meclis seçimini {p} kazandı', { s: trName(h.state), p: h.name === 'Bağımsız' ? t('Bağımsız') : (h.name ?? '—') }), color: colors.xp };
    case 'tax_changed':
      return { text: t('{s} çalışma vergisini %{p} yaptı', { s: trName(h.state), p: h.pct ?? 0 }), color: colors.money };
    default:
      return { text: '', color: colors.muted };
  }
}

export function timeAgo(iso: string, now = Date.now()) {
  const s = Math.max(0, Math.floor((now - new Date(iso).getTime()) / 1000));
  if (s < 3600) return t('{n} dk önce', { n: Math.max(1, Math.floor(s / 60)) });
  if (s < 86400) return t('{n} sa önce', { n: Math.floor(s / 3600) });
  return t('{n} gün önce', { n: Math.floor(s / 86400) });
}

// Ekranın altında dönen manşet şeridi: birkaç saniyede bir sonraki habere geçer, dokununca da ilerler.
export function HeadlineTicker({ items, interval = 5000 }: { items: Headline[]; interval?: number }) {
  const [i, setI] = useState(0);
  const count = items.length;

  useEffect(() => {
    setI(0);
  }, [count]);
  useEffect(() => {
    if (count < 2) return;
    const id = setInterval(() => setI((x) => (x + 1) % count), interval);
    return () => clearInterval(id);
  }, [count, interval]);

  const h = items[i % Math.max(1, count)];
  const line = h ? headlineText(h) : null;

  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={line ? `${t('Manşet')}: ${line.text}` : t('Manşet')}
      accessibilityHint={count > 1 ? t('Sonraki haber') : undefined}
      onPress={() => count > 1 && setI((x) => (x + 1) % count)}
      style={styles.band}>
      <View style={styles.tag}>
        <Text style={styles.tagText}>{t('MANŞET')}</Text>
      </View>
      {line ? (
        <>
          <View style={[styles.dot, { backgroundColor: line.color }]} />
          <Text style={styles.text} numberOfLines={1}>
            {line.text}
          </Text>
          <Text style={styles.ago}>{timeAgo(h!.at)}</Text>
          {count > 1 ? (
            <Text style={styles.count}>
              {(i % count) + 1}/{count}
            </Text>
          ) : null}
        </>
      ) : (
        <Text style={[styles.text, { color: colors.faint }]} numberOfLines={1}>
          {t('Dünyada sessiz bir gün. Yeni haber yok.')}
        </Text>
      )}
    </Pressable>
  );
}

const styles = StyleSheet.create({
  band: {
    minHeight: touch,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    paddingRight: 12,
    borderRadius: radius.md,
    backgroundColor: colors.bg,
    borderWidth: 1,
    borderColor: colors.line,
    overflow: 'hidden',
  },
  tag: { alignSelf: 'stretch', justifyContent: 'center', paddingHorizontal: 12, backgroundColor: colors.enemy },
  tagText: { color: '#FFFFFF', fontWeight: '900', fontSize: 12, letterSpacing: 1 },
  dot: { width: 8, height: 8, borderRadius: 4 },
  text: { flex: 1, color: colors.text, fontWeight: '800', fontSize: 14 },
  ago: { color: colors.faint, fontSize: 11 },
  count: { color: colors.muted, fontSize: 11, fontWeight: '800' },
});
