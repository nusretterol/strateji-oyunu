import { useCallback, useState } from 'react';
import { StyleSheet, Text, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { GameButton, Panel } from '@/components/ui';
import { errorText, isPremium, useGame } from '@/game/GameProvider';
import { humanDuration, perkQuote } from '@/game/perkQuote';
import { perkNames, type PerkTraining } from '@/game/types';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

const descriptions: Record<PerkTraining['perk'], string> = {
  strength: 'Savaş hasarının ana kaynağı.',
  education: 'İş deneyimi tavanını yükseltir.',
  endurance: 'İş ve savaşta enerji harcamasını azaltır.',
};

export default function Perkler() {
  const { player, perk, region, config, refresh } = useGame();
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);
  if (!player) return null;

  const premium = isPremium(player);
  const edu = region?.education_index ?? 5;

  async function start(p: PerkTraining['perk'], paidWith: 'money' | 'gold') {
    setBusy(true);
    const { error } = await supabase.rpc('start_perk', { p_perk: p, p_paid_with: paidWith });
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
      return;
    }
    setToast({ id: Date.now(), text: `${perkNames[p]} eğitimi başladı`, tone: 'reward' });
    await refresh();
  }

  return (
    <View style={{ flex: 1 }}>
      <Screen section="perkler" title="Perkler" subtitle={`Eğitim endeksi ${edu}${premium ? ' · premium ×2 hız' : ''}`}>
        <View style={styles.cols}>
          {(['strength', 'education', 'endurance'] as const).map((p) => {
            const level = player[p];
            const money = perkQuote(level + 1, edu, 'money', premium, config);
            const gold = perkQuote(level + 1, edu, 'gold', premium, config);
            const training = perk?.perk === p;
            return (
              <Panel key={p} style={[styles.card, training && { borderWidth: 2, borderColor: colors.xp }]}>
                <View style={styles.rowBetween}>
                  <Text style={styles.name}>{perkNames[p]}</Text>
                  <Text style={styles.level}>{level}</Text>
                </View>
                <Text style={styles.muted}>{descriptions[p]}</Text>
                <View style={{ flex: 1 }} />
                {training ? (
                  <Text style={[styles.bold, { color: colors.xp }]}>Eğitimde → {perk?.target_level}</Text>
                ) : (
                  <>
                    <GameButton
                      tone="friend"
                      label={`Para · ${humanDuration(money.seconds)} · ${(money.money / 1000).toLocaleString('tr-TR')} B`}
                      onPress={() => start(p, 'money')}
                      disabled={busy || !!perk}
                    />
                    <GameButton
                      tone="gold"
                      label={`Altın · ${humanDuration(gold.seconds)} · ${gold.gold} altın`}
                      onPress={() => start(p, 'gold')}
                      disabled={busy || !!perk}
                    />
                  </>
                )}
              </Panel>
            );
          })}
        </View>
        {perk ? <Text style={styles.muted}>Aynı anda tek perk eğitilir. Bitince yenisini başlatabilirsin.</Text> : null}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flex: 1, flexDirection: 'row', gap: 10 },
  card: { flex: 1 },
  rowBetween: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center' },
  name: { color: colors.text, fontSize: 18, fontWeight: '800' },
  level: { color: colors.text, fontSize: 28, fontWeight: '800' },
  muted: { color: colors.muted, fontSize: 12 },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
});
