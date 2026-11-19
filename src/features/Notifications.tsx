import { withMoney } from '@/components/Money';
import { Ionicons } from '@expo/vector-icons';
import { router, usePathname, type Href } from 'expo-router';
import { useCallback, useEffect, useState } from 'react';
import { ActivityIndicator, FlatList, Modal, Pressable, StyleSheet, Text, View } from 'react-native';

import { officeName, type Office } from '@/features/GovernmentTab';
import { timeAgo } from '@/features/Headlines';
import { formatGold, formatGoldInt, formatMoneyFull } from '@/game/format';
import { perkNames, resourceNames, type PerkTraining, type ResourceKey } from '@/game/types';
import { t, translateTitle, trName } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius, touch } from '@/theme';

type Item = { id: number; kind: string; params: Record<string, unknown>; route: string | null; at: string; read: boolean };

const catNames: Record<string, string> = { damage: 'Savaş hasarı', work: 'Çalışma', party: 'Parti', army: 'Ordu' };

// Bildirimin oyuncuya görünen cümlesi, simgesi ve rengi
export function notificationText(n: Item): { text: string; icon: keyof typeof Ionicons.glyphMap; color: string } {
  const p = n.params as Record<string, never>;
  const region = String(p.region ?? '');
  switch (n.kind) {
    case 'market_sold':
      return { text: t('Satış teklifinden {a} {i} satıldı · +{m} para', { a: formatGold(p.amount), i: resourceNames[p.item as ResourceKey] ?? String(p.item), m: formatGold(p.total) }), icon: 'cash', color: colors.money };
    case 'market_bought':
      return { text: t('Alım teklifin doldu: {a} {i} deponda', { a: formatGold(p.amount), i: resourceNames[p.item as ResourceKey] ?? String(p.item) }), icon: 'cube', color: colors.money };
    case 'war_end':
      return p.won
        ? { text: t('{r} savaşını kazandınız! Senin hasarın: {d}', { r: region, d: formatGold(p.damage) }), icon: 'trophy', color: colors.gold }
        : { text: t('{r} savaşını kaybettiniz. Senin hasarın: {d}', { r: region, d: formatGold(p.damage) }), icon: 'flag', color: colors.enemy };
    case 'war_reward':
      return { text: t('{r} savaşında en çok vuranlar arasında {k}. oldun · +{g} altın', { r: region, k: p.rank, g: formatGoldInt(p.gold) }), icon: 'medal', color: colors.gold };
    case 'war_attacked':
      return {
        text: p.kind === 'revolution' ? t('{r} ilinde devrim başladı! Devletini savun.', { r: region }) : t('{r} iline saldırı var! Cepheye koş.', { r: region }),
        icon: 'warning',
        color: colors.enemy,
      };
    case 'law_vote':
      return { text: t('Oylaman bekleniyor: {l}', { l: translateTitle(String(p.title ?? '')) }), icon: 'document-text', color: colors.gold };
    case 'law_result': {
      const st = p.status === 'passed' ? t('kabul edildi') : p.status === 'rejected' ? t('reddedildi') : t('uygulanamadı');
      return { text: t('Önerdiğin kanun {s}: {l}', { s: st, l: translateTitle(String(p.title ?? '')) }), icon: 'document-text', color: p.status === 'passed' ? colors.friend : colors.enemy };
    }
    case 'deputy':
      return { text: t('Meclise girdin! Artık kanun önerip oylayabilirsin.'), icon: 'business', color: colors.xp };
    case 'president':
      return { text: t('{s} başkanı oldun!', { s: trName(String(p.state ?? '')) }), icon: 'ribbon', color: colors.gold };
    case 'army_order':
      return { text: t('{a} yeni hedef gösterdi: {r} · {s}', { a: String(p.army ?? ''), r: region || t('Eğitim savaşı'), s: p.side === 'defender' ? t('savun') : t('saldır') }), icon: 'navigate', color: colors.enemy };
    case 'stat_done':
      return { text: t('{s} eğitimin bitti · Sv {l}', { s: perkNames[p.stat as PerkTraining['perk']] ?? '', l: p.level }), icon: 'barbell', color: colors.xp };
    case 'tournament_reward':
      return {
        text: t('Haftalık turnuva: {c} kategorisinde {k}. oldun · +{g} altın', { c: t(catNames[String(p.category)] ?? String(p.category)), k: p.rank, g: formatGoldInt(p.gold) }),
        icon: 'trophy',
        color: colors.gold,
      };
    case 'article_reward':
      return { text: t('Makalen {l} beğeniye ulaştı · +{g} altın: {t}', { l: p.likes, g: formatGoldInt(p.gold), t: String(p.title ?? '') }), icon: 'heart', color: colors.gold };
    case 'article_week':
      return { text: t('Makalen haftanın makalesi seçildi! +{g} altın: {t}', { g: formatGoldInt(p.gold), t: String(p.title ?? '') }), icon: 'medal', color: colors.gold };
    case 'treaty_offer':
      return {
        text: p.kind === 'peace' ? t('{s} barış antlaşması öneriyor. Meclis kabul edebilir.', { s: trName(String(p.state ?? '')) }) : t('{s} askeri ittifak öneriyor. Meclis kabul edebilir.', { s: trName(String(p.state ?? '')) }),
        icon: 'mail',
        color: colors.gold,
      };
    case 'treaty_signed':
      return {
        text: p.kind === 'peace' ? t('{s} ile barış antlaşması imzalandı ({d} gün).', { s: trName(String(p.state ?? '')), d: p.days }) : t('{s} ile askeri ittifak kuruldu ({d} gün).', { s: trName(String(p.state ?? '')), d: p.days }),
        icon: 'ribbon',
        color: colors.friend,
      };
    case 'treaty_ended':
      return {
        text: p.kind === 'peace' ? t('{s} barış antlaşmasını feshetti.', { s: trName(String(p.state ?? '')) }) : t('{s} askeri ittifakı feshetti.', { s: trName(String(p.state ?? '')) }),
        icon: 'close-circle',
        color: colors.enemy,
      };
    case 'ally_attacked':
      return { text: t('Müttefikimiz {a} saldırı altında: {r}. Yardıma koş!', { a: trName(String(p.ally ?? '')), r: region }), icon: 'shield', color: colors.enemy };
    case 'invite_joined':
      return { text: t('{n} davetini kabul etti! {l}. seviyeye gelince ikiniz de altın kazanacaksınız.', { n: String(p.nickname ?? ''), l: p.level }), icon: 'person-add', color: colors.gold };
    case 'invite_reward':
      return { text: t('Davet ödülü: {n} ile birlikte · +{g} altın', { n: String(p.nickname ?? ''), g: formatGoldInt(p.gold) }), icon: 'gift', color: colors.gold };
    case 'impeached':
      return { text: t('Meclis gensoruyla seni {s} başkanlığından düşürdü.', { s: trName(String(p.state ?? '')) }), icon: 'remove-circle', color: colors.enemy };
    case 'impeachment_passed':
      return { text: t('Gensoru kabul edildi: {l} görevden alındı. Yeni başkanlık seçimi başladı.', { l: String(p.leader ?? '') }), icon: 'hammer', color: colors.gold };
    case 'gov_form_changed':
      return {
        text: t('{s} yeni yönetim biçimi: {f}', {
          s: trName(String(p.state ?? '')),
          f: p.form === 'parliamentary' ? t('Parlamenter sistem') : p.form === 'dictatorship' ? t('Diktatörlük') : t('Başkanlık sistemi'),
        }),
        icon: 'business',
        color: colors.gold,
      };
    case 'party_payout':
      return { text: t('{p} kasasından ödeme aldın · {m} para · {g} altın', { p: String(p.party ?? ''), m: formatGoldInt(p.money), g: formatGoldInt(p.gold) }), icon: 'wallet', color: colors.money };
    case 'army_rank':
      return { text: t('{a} ordusunda yeni rütben: {r}', { a: String(p.army ?? ''), r: t(['', 'Er', 'Çavuş', 'Teğmen', 'Yüzbaşı', 'Albay'][Number(p.rank)] ?? '') }), icon: 'star', color: colors.xp };
    case 'auction_outbid':
      return { text: t('Açık artırmada teklifin geçildi; paran iade edildi. Yeni teklif: {b}', { b: formatMoneyFull(p.bid) }), icon: 'hammer', color: colors.enemy };
    case 'factory_upgraded':
      return { text: t('{f} {l}. seviyeye çıktı', { f: String(p.factory ?? ''), l: String(p.level ?? '') }), icon: 'construct', color: colors.gold };
    case 'auction_won':
      return {
        text: t('Açık artırmayı kazandın: {l}', {
          l: p.kind === 'gold' ? t('{g} altın', { g: formatGoldInt(p.lot) }) : p.kind === 'premium' ? t('{d} gün premium', { d: p.lot }) : String(p.factory ?? ''),
        }),
        icon: 'trophy',
        color: colors.gold,
      };
    case 'auction_sold':
      return { text: t('{f} ihalede satıldı · +{b} para', { f: String(p.factory ?? ''), b: formatMoneyFull(p.bid) }), icon: 'cash', color: colors.money };
    case 'office_appointed':
      return {
        text: t('{s} hükümetinde yeni görevin: {o}', { s: trName(String(p.state ?? '')), o: officeName(p.office as Office) + (p.region ? ` · ${String(p.region)}` : '') }),
        icon: 'briefcase',
        color: colors.gold,
      };
    case 'office_removed':
      return {
        text:
          p.reason === 'leader_changed'
            ? t('Lider değişti, {o} görevin sona erdi.', { o: officeName(p.office as Office) })
            : p.reason === 'region_lost'
              ? t('{r} başka devlete geçti, valiliğin sona erdi.', { r: String(p.region ?? '') })
              : t('{o} görevinden alındın.', { o: officeName(p.office as Office) }),
        icon: 'briefcase',
        color: colors.enemy,
      };
    case 'article_new':
      return { text: t('{p} yeni makale yayımladı: {t}', { p: String(p.paper ?? ''), t: String(p.title ?? '') }), icon: 'newspaper', color: colors.money };
    case 'article_comment':
      return { text: t('{b} makalene yorum yaptı: {t}', { b: String(p.by ?? ''), t: String(p.title ?? '') }), icon: 'chatbox-ellipses', color: colors.money };
    default:
      return { text: n.kind, icon: 'notifications', color: colors.muted };
  }
}

// Üst çubuktaki zil: okunmamış sayısı rozetle görünür, dokununca bildirim listesi açılır
export function NotificationBell() {
  const pathname = usePathname();
  const [unread, setUnread] = useState(0);
  const [open, setOpen] = useState(false);
  const [items, setItems] = useState<Item[] | null>(null);

  const poll = useCallback(async () => {
    const { data } = await supabase.rpc('unread_notifications');
    if (typeof data === 'number') setUnread(data);
  }, []);
  useEffect(() => {
    poll();
    const id = setInterval(poll, 60_000);
    return () => clearInterval(id);
  }, [poll, pathname]);

  async function show() {
    setOpen(true);
    setItems(null);
    const { data } = await supabase.rpc('my_notifications', { p_limit: 50 });
    const r = data as { items: Item[] } | null;
    setItems(r?.items ?? []);
    if (unread > 0) {
      await supabase.rpc('mark_notifications_read');
      setUnread(0);
    }
  }

  function go(n: Item) {
    setOpen(false);
    if (n.route) router.navigate(n.route as Href);
  }

  return (
    <>
      <Pressable accessibilityRole="button" accessibilityLabel={unread ? t('Bildirimler, {n} okunmamış', { n: unread }) : t('Bildirimler')} onPress={show} style={styles.iconBtn}>
        <Ionicons name="notifications" size={20} color={unread ? colors.gold : colors.muted} />
        {unread > 0 ? (
          <View style={styles.badge}>
            <Text style={styles.badgeText}>{unread > 99 ? '99+' : unread}</Text>
          </View>
        ) : null}
      </Pressable>
      <Modal visible={open} transparent animationType="fade" supportedOrientations={['landscape', 'portrait']} onRequestClose={() => setOpen(false)}>
        <Pressable accessibilityLabel={t('Kapat')} style={styles.backdrop} onPress={() => setOpen(false)}>
          <Pressable style={styles.sheet} onPress={() => {}}>
            <View style={styles.head}>
              <Text style={styles.title}>{t('Bildirimler')}</Text>
              <Pressable accessibilityRole="button" accessibilityLabel={t('Kapat')} onPress={() => setOpen(false)} style={styles.close}>
                <Text style={{ color: colors.muted, fontSize: 18 }}>✕</Text>
              </Pressable>
            </View>
            {!items ? (
              <ActivityIndicator color={colors.gold} />
            ) : (
              <FlatList
                data={items}
                keyExtractor={(n) => String(n.id)}
                ListEmptyComponent={<Text style={styles.muted}>{t('Henüz bildirim yok. Savaşlar, kanunlar ve pazar satışların burada görünür.')}</Text>}
                contentContainerStyle={{ gap: 4 }}
                renderItem={({ item: n }) => {
                  const x = notificationText(n);
                  return (
                    <Pressable
                      accessibilityRole="button"
                      onPress={() => go(n)}
                      style={({ pressed }) => [styles.row, !n.read && { borderColor: x.color }, pressed && { backgroundColor: colors.line }]}>
                      <Ionicons name={x.icon} size={18} color={x.color} />
                      <Text style={styles.text}>{withMoney(x.text)}</Text>
                      <Text style={styles.time}>{timeAgo(n.at)}</Text>
                    </Pressable>
                  );
                }}
              />
            )}
          </Pressable>
        </Pressable>
      </Modal>
    </>
  );
}

const styles = StyleSheet.create({
  iconBtn: { width: 40, height: touch, alignItems: 'center', justifyContent: 'center' },
  badge: { position: 'absolute', top: 6, right: 2, minWidth: 16, height: 16, borderRadius: 8, paddingHorizontal: 3, backgroundColor: colors.enemy, alignItems: 'center', justifyContent: 'center' },
  badgeText: { color: '#FFFFFF', fontSize: 10, fontWeight: '900' },
  backdrop: { flex: 1, backgroundColor: 'rgba(8,6,20,0.7)', alignItems: 'flex-end', justifyContent: 'flex-start', padding: 12, paddingTop: 52 },
  sheet: { width: 420, maxWidth: '100%', maxHeight: '90%', backgroundColor: colors.panel, borderRadius: radius.lg, padding: 12, gap: 8, borderWidth: 1, borderColor: colors.line },
  head: { flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between' },
  title: { color: colors.text, fontWeight: '900', fontSize: 16 },
  close: { minWidth: touch, minHeight: touch, alignItems: 'center', justifyContent: 'center' },
  muted: { color: colors.muted, fontSize: 13 },
  row: { flexDirection: 'row', alignItems: 'center', gap: 10, minHeight: 48, paddingHorizontal: 10, paddingVertical: 6, borderRadius: radius.sm, borderWidth: 2, borderColor: 'transparent', backgroundColor: colors.panelAlt },
  text: { flex: 1, color: colors.text, fontSize: 13, fontWeight: '600' },
  time: { color: colors.faint, fontSize: 11 },
});
