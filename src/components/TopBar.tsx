import Ionicons from '@expo/vector-icons/Ionicons';
import { router, usePathname } from 'expo-router';
import { useCallback, useEffect, useState } from 'react';
import { NotificationBell } from '@/features/Notifications';
import { Alert, Pressable, StyleSheet, Text, View } from 'react-native';

import { ProgressBar } from '@/components/ui';
import { FloatingDelta, useCountUp } from '@/components/Effects';
import { formatAmount, formatGold, formatGoldInt } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import { shortDuration, useEnergyRegen } from '@/game/useEnergyRegen';
import { useNow } from '@/game/useNow';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

export type Wallet = { energy: number; energyMax: number; money: number; gold: number };


// Her ekranın üst çubuğu: bölüm adı solda, enerji / para / altın sağda.
export function TopBar({ title, subtitle, accent, wallet }: { title: string; subtitle: string; accent: string; wallet: Wallet }) {
  const { config, refresh, player } = useGame();
  const staff = player?.role === 'admin' || player?.role === 'moderator';
  // Enerji 10 dakikada bir, bulunduğun ilin sağlık endeksine göre dolar. Çubuk bir sonraki dolumu
  // sunucuya sormadan gösterir; doluma kalan ve tamamen dolma süresi çubuğun altında yazar.
  const rate = useEnergyRegen();
  const now = useNow(15000);
  const since = player?.energy_updated_at ? now - new Date(player.energy_updated_at).getTime() : 0;
  const ticks = rate ? Math.max(0, Math.floor(since / 600000)) : 0;
  const energy = Math.max(wallet.energy, Math.min(wallet.energyMax, wallet.energy + ticks * (rate ?? 0)));
  const missing = Math.max(0, wallet.energyMax - energy);
  const nextTick = 600000 - (since % 600000);
  const fullIn = rate && missing > 0 ? (Math.ceil(missing / rate) - 1) * 600000 + nextTick : 0;
  const regenText = !rate ? '' : missing <= 0 ? t('Dolu · +{r}/10 dk', { r: rate }) : t('+{r}/10 dk · tam {t}', { r: rate, t: shortDuration(fullIn) });
  // Bakiye değişince sayarak artar/azalır, altında "+25.000" uçar
  const money = useCountUp(wallet.money);
  const gold = useCountUp(wallet.gold);
  const refillCost = Math.ceil(missing / 10) * (config.energy_refill_gold_per_10 ?? 1);

  // Enerjiyi altınla doldurur; önce bedeli sorar.
  function askRefill() {
    if (missing <= 0) {
      Alert.alert(t('Enerji dolu'), t('Enerjin zaten tam.'));
      return;
    }
    Alert.alert(t('Enerjiyi doldur'), t('{n} enerji için {g} altın harcanacak.', { n: missing, g: formatGoldInt(refillCost) }), [
      { text: t('Vazgeç'), style: 'cancel' },
      {
        text: t('Doldur'),
        onPress: async () => {
          const { error } = await supabase.rpc('refill_energy');
          if (error) Alert.alert(t('Olmadı'), errorText(error));
          await refresh();
        },
      },
    ]);
  }

  return (
    <View style={styles.bar}>
      <View style={{ flex: 1 }}>
        <Text style={styles.title}>{title}</Text>
        <Text style={[styles.subtitle, { color: accent }]}>{subtitle}</Text>
      </View>
      <Pressable
        accessibilityRole="button"
        accessibilityLabel={`${t('Enerji {a} / {b}. Altınla doldur', { a: energy, b: wallet.energyMax })} ${regenText}`}
        onPress={askRefill}
        style={styles.energy}>
        <View style={{ width: 112, gap: 2 }}>
          <View style={styles.row}>
            <Text style={styles.small}>{t('ENERJİ')}</Text>
            <Text style={[styles.small, { color: colors.text }]}>
              {energy}/{wallet.energyMax}
            </Text>
          </View>
          <ProgressBar value={energy / wallet.energyMax} color={colors.friend} height={6} />
          {regenText ? (
            <Text style={styles.regen} numberOfLines={1}>
              {regenText}
            </Text>
          ) : null}
        </View>
        <View style={[styles.plus, { backgroundColor: colors.gold }]}>
          <Text style={[styles.plusText, { color: '#2A1C00' }]}>+</Text>
        </View>
      </Pressable>
      {staff ? (
        <Pressable accessibilityRole="button" accessibilityLabel={t('Yönetim')} onPress={() => router.navigate('/yonetim')} style={styles.iconBtn}>
          <Ionicons name="shield-half" size={20} color={colors.enemy} />
        </Pressable>
      ) : null}
      <Pressable accessibilityRole="button" accessibilityLabel={t('Ara')} onPress={() => router.navigate('/ara')} style={styles.iconBtn}>
        <Ionicons name="search" size={20} color={colors.muted} />
      </Pressable>
      <NotificationBell />
      <ChatButton />
      <View style={styles.chip} accessible accessibilityLabel={t('Para: {m}', { m: formatAmount(Math.round(wallet.money)) })}>
        <Ionicons name="cash" size={18} color={colors.money} />
        <Text style={styles.chipText}>{formatAmount(Math.round(money))}</Text>
        <FloatingDelta value={wallet.money} format={(n) => formatAmount(Math.round(n))} color={colors.friend} />
      </View>
      <View style={[styles.chip, { backgroundColor: colors.goldBg, paddingRight: 3 }]}>
        <Text style={[styles.chipText, { color: colors.gold }]}>{formatGoldInt(Math.round(gold * 100) / 100)} {t('altın')}</Text>
        <FloatingDelta value={wallet.gold} format={(n) => `${formatGoldInt(Math.round(n * 100) / 100)} ${t('altın')}`} color={colors.gold} />
        <Pressable
          accessibilityRole="button"
          accessibilityLabel={t('Altın satın al')}
          onPress={() => router.navigate('/magaza')}
          style={styles.plus}>
          <Text style={styles.plusText}>+</Text>
        </Pressable>
      </View>
    </View>
  );
}

// Sohbet düğmesi: okunmamış özel mesaj sayısı rozetle görünür
function ChatButton() {
  const pathname = usePathname();
  const [unread, setUnread] = useState(0);
  const poll = useCallback(async () => {
    const { data } = await supabase.rpc('dm_unread');
    if (typeof data === 'number') setUnread(data);
  }, []);
  useEffect(() => {
    poll();
    const id = setInterval(poll, 30_000);
    return () => clearInterval(id);
  }, [poll, pathname]);
  return (
    <Pressable
      accessibilityRole="button"
      accessibilityLabel={unread ? t('Sohbet, {n} okunmamış özel mesaj', { n: unread }) : t('Sohbet')}
      onPress={() => router.navigate('/sohbet')}
      style={styles.iconBtn}>
      <Ionicons name="chatbubbles" size={20} color={colors.money} />
      {unread > 0 ? (
        <View style={styles.dmBadge}>
          <Text style={styles.dmBadgeText}>{unread > 99 ? '99+' : unread}</Text>
        </View>
      ) : null}
    </Pressable>
  );
}

const styles = StyleSheet.create({
  dmBadge: { position: 'absolute', top: 2, right: 0, minWidth: 18, height: 18, borderRadius: 9, paddingHorizontal: 4, backgroundColor: colors.friend, alignItems: 'center', justifyContent: 'center' },
  dmBadgeText: { color: '#06202F', fontSize: 10.5, fontWeight: '900' },
  bar: {
    height: 52,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 10,
    paddingHorizontal: 12,
    borderBottomWidth: 1,
    borderBottomColor: colors.line,
    // Bakiye altında uçan "+25.000" yazıları ekran içeriğinin üstünde kalsın
    zIndex: 5,
    elevation: 5,
    overflow: 'visible',
  },
  title: { color: colors.text, fontSize: 20, fontWeight: '800' },
  subtitle: { fontSize: 11, fontWeight: '600' },
  row: { flexDirection: 'row', justifyContent: 'space-between' },
  energy: { flexDirection: 'row', alignItems: 'center', gap: 6, minHeight: 44 },
  iconBtn: { width: 44, height: 44, borderRadius: 22, backgroundColor: colors.panel, alignItems: 'center', justifyContent: 'center' },
  small: { color: colors.muted, fontSize: 10.5, fontWeight: '600' },
  regen: { color: colors.friend, fontSize: 9.5, fontWeight: '700' },
  chip: {
    height: 34,
    borderRadius: 17,
    paddingHorizontal: 12,
    backgroundColor: colors.panel,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
  },
  chipText: { color: colors.text, fontSize: 13, fontWeight: '800' },
  plus: {
    width: 28,
    height: 28,
    borderRadius: 14,
    backgroundColor: colors.friend,
    alignItems: 'center',
    justifyContent: 'center',
  },
  plusText: { color: '#062118', fontSize: 18, fontWeight: '900', lineHeight: 20 },
});
