import { useCallback, useEffect, useState } from 'react';
import { Alert, ScrollView, StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { GameButton, Loading, Panel, PanelTitle } from '@/components/ui';
import { formatGold, formatGoldInt } from '@/game/format';
import { errorText, isPremium, useGame } from '@/game/GameProvider';
import { getLang, t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

type Product = {
  sku: string;
  kind: 'premium' | 'gold' | 'money' | 'bundle';
  title: string;
  gold: number;
  money: number;
  premium_days: number;
  price_try: number;
  badge: string | null;
  sort: number;
  one_time: boolean;
};

function priceText(v: number) {
  return `₺${Number(v).toLocaleString('tr-TR', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`;
}

// Mağaza: premium, altın ve para paketleri (Türk lirası). Ödeme Google Play bağlanınca açılacak.
export default function Page() {
  const { player, config, refresh } = useGame();
  const [products, setProducts] = useState<Product[] | null>(null);
  const [failed, setFailed] = useState(false);
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);

  const load = useCallback(async () => {
    const { data, error } = await supabase.from('store_products').select('*').order('sort');
    setFailed(!!error);
    if (!error) setProducts((data as Product[]) ?? []);
  }, []);
  useEffect(() => {
    load();
  }, [load]);

  if (!player) return null;
  const premium = isPremium(player);
  const until = player.premium_until ? new Date(player.premium_until) : null;
  const dateText = until ? until.toLocaleString(getLang() === 'en' ? 'en-GB' : 'tr-TR', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' }) : '';
  const perks = [
    t('Otomatik çalışma: sen yokken enerjin fabrikanda harcanır'),
    t('Enerji sınırı {a} yerine {b}: savaşta daha çok vurursun', { a: config.energy_max ?? 200, b: config.energy_max_premium ?? 300 }),
    t('Stat eğitimi {x} kat hızlı', { x: formatGold(1 / (config.perk_premium_mult ?? 0.5)) }),
    t('Profilinde altın premium rozeti'),
  ];

  function buyReal(p: Product) {
    Alert.alert(t(p.title), t('Ödeme sistemi çok yakında açılacak. Satın alma Google Play üzerinden güvenle yapılacak.'), [{ text: t('Tamam') }]);
  }

  function buyWithGold(days: number, cost: number) {
    Alert.alert(t('Premium al'), t('{d} günlük premium için {g} altın harcanacak. Onaylıyor musun?', { d: days, g: formatGoldInt(cost) }), [
      { text: t('Vazgeç'), style: 'cancel' },
      {
        text: t('Satın al'),
        onPress: async () => {
          setBusy(true);
          const { error } = await supabase.rpc('buy_premium', { p_days: days });
          setBusy(false);
          if (error) {
            setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
            return;
          }
          setToast({ id: Date.now(), text: t('Premium {d} gün uzatıldı', { d: days }), tone: 'reward' });
          refresh();
        },
      },
    ]);
  }

  const by = (k: Product['kind']) => (products ?? []).filter((p) => p.kind === k);
  const starter = by('bundle')[0];

  return (
    <View style={{ flex: 1 }}>
      <Screen section="magaza" title={t('Mağaza')} subtitle={t('Altın, para ve premium')}>
        {!products ? (
          <Loading failed={failed} onRetry={load} color={colors.gold} />
        ) : (
          <>
            <View style={styles.cols}>
              <Panel style={{ flex: 1, gap: 8, borderColor: colors.gold, borderWidth: premium ? 2 : 0 }}>
                <PanelTitle right={premium ? <Text style={[styles.bold, { color: colors.gold }]}>{t('AKTİF')}</Text> : null}>★ {t('Premium')}</PanelTitle>
                <Text style={styles.muted}>{premium ? t('Premium {d} tarihine kadar açık.', { d: dateText }) : t('Premium üyelik oyunu senin yerine yürütür.')}</Text>
                {perks.map((p) => (
                  <View key={p} style={styles.perk}>
                    <Text style={{ color: colors.gold, fontWeight: '900' }}>✓</Text>
                    <Text style={[styles.muted, { flex: 1, color: colors.text }]}>{p}</Text>
                  </View>
                ))}
                <View style={{ flexDirection: 'row', gap: 8, marginTop: 4 }}>
                  {by('premium').map((p) => (
                    <View key={p.sku} style={{ flex: 1, gap: 4 }}>
                      <GameButton tone="gold" label={`${t(p.title)} · ${priceText(p.price_try)}`} onPress={() => buyReal(p)} disabled={busy} />
                      {p.badge ? <Text style={[styles.small, { textAlign: 'center', color: colors.friend }]}>{t(p.badge)}</Text> : null}
                    </View>
                  ))}
                </View>
                {config.premium_gold_enabled === 1 ? (
                  <View style={{ flexDirection: 'row', gap: 8 }}>
                    {[
                      { days: 7, cost: config.premium_gold_7d ?? 30 },
                      { days: 30, cost: config.premium_gold_30d ?? 100 },
                    ].map((x) => (
                      <GameButton
                        key={x.days}
                        tone="xp"
                        style={{ flex: 1 }}
                        label={t('{d} gün · {g} altın', { d: x.days, g: formatGoldInt(x.cost) })}
                        onPress={() => buyWithGold(x.days, x.cost)}
                        disabled={busy || Number(player.gold) < x.cost}
                      />
                    ))}
                  </View>
                ) : null}
              </Panel>

              {starter ? (
                <Panel style={[{ width: 250, gap: 6 }, styles.starter]}>
                  <PanelTitle right={starter.badge ? <Text style={[styles.small, { color: colors.shop }]}>{t(starter.badge)}</Text> : null}>{t(starter.title)}</PanelTitle>
                  <Text style={styles.muted}>{t('Yeni başlayanlara hızlı bir başlangıç.')}</Text>
                  {starter.premium_days > 0 ? <Text style={styles.item}>★ {t('{d} gün premium', { d: starter.premium_days })}</Text> : null}
                  {starter.gold > 0 ? <Text style={[styles.item, { color: colors.gold }]}>◆ {t('{g} altın', { g: formatGoldInt(starter.gold) })}</Text> : null}
                  {starter.money > 0 ? <Text style={[styles.item, { color: colors.money }]}>● {t('{m} para', { m: formatGold(starter.money) })}</Text> : null}
                  <View style={{ flex: 1 }} />
                  <GameButton tone="gold" label={priceText(starter.price_try)} onPress={() => buyReal(starter)} disabled={busy} />
                </Panel>
              ) : null}
            </View>

            <PackRow title={t('Altın paketleri')} color={colors.gold} items={by('gold')} amount={(p) => t('{g} altın', { g: formatGoldInt(p.gold) })} onBuy={buyReal} />
            <PackRow title={t('Para paketleri')} color={colors.money} items={by('money')} amount={(p) => t('{m} para', { m: formatGold(p.money) })} onBuy={buyReal} />
            <Text style={styles.small}>{t('Altını günlük ödül, görevler ve eğitim savaşıyla ücretsiz de kazanabilirsin. Satın alımlar isteğe bağlıdır.')}</Text>
          </>
        )}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

function PackRow({ title, color, items, amount, onBuy }: { title: string; color: string; items: Product[]; amount: (p: Product) => string; onBuy: (p: Product) => void }) {
  if (items.length === 0) return null;
  return (
    <Panel style={{ gap: 8 }}>
      <PanelTitle>{title}</PanelTitle>
      <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={{ gap: 8 }}>
        {items.map((p) => (
          <View key={p.sku} style={[styles.pack, p.badge === 'En popüler' && { borderColor: color }]}>
            <View style={{ minHeight: 18 }}>{p.badge ? <Text style={[styles.badge, { color }]}>{t(p.badge)}</Text> : null}</View>
            <Text style={[styles.amount, { color }]}>{amount(p)}</Text>
            <GameButton tone={color === colors.gold ? 'gold' : 'friend'} label={priceText(p.price_try)} onPress={() => onBuy(p)} />
          </View>
        ))}
      </ScrollView>
    </Panel>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: 'row', gap: 10 },
  bold: { color: colors.text, fontWeight: '800' },
  muted: { color: colors.muted, fontSize: 13 },
  small: { color: colors.faint, fontSize: 12 },
  item: { color: colors.text, fontWeight: '800', fontSize: 14 },
  perk: { flexDirection: 'row', gap: 8, alignItems: 'flex-start' },
  starter: { borderWidth: 2, borderColor: colors.shop },
  pack: { width: 150, gap: 6, padding: 10, borderRadius: radius.md, borderWidth: 2, borderColor: colors.line, backgroundColor: colors.panelAlt },
  badge: { fontSize: 11, fontWeight: '900', textAlign: 'center' },
  amount: { fontSize: 17, fontWeight: '900', textAlign: 'center' },
});
