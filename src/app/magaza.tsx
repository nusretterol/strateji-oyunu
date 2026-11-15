import { useCallback, useState } from 'react';
import { Alert, StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { GameButton, Panel, PanelTitle } from '@/components/ui';
import { formatGold } from '@/game/format';
import { errorText, isPremium, useGame } from '@/game/GameProvider';
import { getLang, t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

const plans = [
  { days: 7, key: 'premium_gold_7d', fallback: 30 },
  { days: 30, key: 'premium_gold_30d', fallback: 100 },
] as const;


export default function Page() {
  const { player, config, refresh } = useGame();
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);

  if (!player) return null;
  const premium = isPremium(player);
  const perks = [
    t('Otomatik çalışma: sen yokken enerjin fabrikanda harcanır'),
    t('Enerji sınırı {a} yerine {b}', { a: config.energy_max ?? 200, b: config.energy_max_premium ?? 300 }),
    t('Stat eğitimi {x} kat hızlı', { x: formatGold(1 / (config.perk_premium_mult ?? 0.5)) }),
  ];
  const until = player.premium_until ? new Date(player.premium_until) : null;
  const dateText = until ? until.toLocaleString(getLang() === 'en' ? 'en-GB' : 'tr-TR', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' }) : '';

  async function buy(days: number, cost: number) {
    Alert.alert(t('Premium al'), t('{d} günlük premium için {g} altın harcanacak. Onaylıyor musun?', { d: days, g: formatGold(cost) }), [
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

  return (
    <View style={{ flex: 1 }}>
      <Screen section="magaza" title={t('Mağaza')} subtitle={t('Altın, premium ve teklifler')}>
        <View style={styles.cols}>
          <Panel style={{ flex: 1, gap: 10, borderColor: colors.gold, borderWidth: premium ? 2 : 0 }}>
            <PanelTitle right={premium ? <Text style={[styles.bold, { color: colors.gold }]}>{t('AKTİF')}</Text> : null}>{t('Premium')}</PanelTitle>
            <Text style={styles.muted}>{premium ? t('Premium {d} tarihine kadar açık.', { d: dateText }) : t('Premium üyelik oyunu senin yerine yürütür.')}</Text>
            <View style={{ gap: 6 }}>
              {perks.map((p) => (
                <View key={p} style={styles.perk}>
                  <Text style={{ color: colors.gold, fontWeight: '900' }}>★</Text>
                  <Text style={[styles.muted, { flex: 1, color: colors.text }]}>{p}</Text>
                </View>
              ))}
            </View>
            <View style={{ flexDirection: 'row', gap: 8, marginTop: 'auto' }}>
              {plans.map((pl) => {
                const cost = config[pl.key] ?? pl.fallback;
                return (
                  <View key={pl.days} style={{ flex: 1, gap: 4 }}>
                    <GameButton
                      tone="gold"
                      label={t('{d} gün · {g} altın', { d: pl.days, g: formatGold(cost) })}
                      onPress={() => buy(pl.days, cost)}
                      disabled={busy || Number(player.gold) < cost}
                    />
                    {pl.days === 30 ? <Text style={[styles.small, { textAlign: 'center', color: colors.friend }]}>{t('Daha avantajlı')}</Text> : null}
                  </View>
                );
              })}
            </View>
            {Number(player.gold) < (config.premium_gold_7d ?? 30) ? <Text style={styles.small}>{t('Yeterli altının yok. Günlük ödül, görevler ve eğitim savaşıyla altın kazanabilirsin.')}</Text> : null}
          </Panel>

          <Panel style={{ width: 260, gap: 8 }}>
            <PanelTitle>{t('Altın paketleri')}</PanelTitle>
            <Text style={styles.muted}>{t('Altın paketleri yakında burada satışa açılacak.')}</Text>
            <Text style={styles.small}>{t('Bakiyen: {g} altın', { g: formatGold(player.gold) })}</Text>
          </Panel>
        </View>
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flex: 1, flexDirection: 'row', gap: 10 },
  bold: { color: colors.text, fontWeight: '800' },
  muted: { color: colors.muted, fontSize: 13 },
  small: { color: colors.faint, fontSize: 12 },
  perk: { flexDirection: 'row', gap: 8, alignItems: 'flex-start' },
});
