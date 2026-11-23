import { useCallback, useEffect, useState } from "react";
import { StyleSheet, Text, View } from "react-native";

import { Screen } from "@/components/Screen";
import { Toast, type ToastMsg } from "@/components/Toast";
import { GameButton, Panel, ProgressBar } from "@/components/ui";
import {
  formatAmount,
  formatGold,
  formatGoldInt,
  formatMoney,
} from "@/game/format";
import { errorText, isPremium, useGame } from "@/game/GameProvider";
import { humanDuration, perkQuote } from "@/game/perkQuote";
import { perkNames, type PerkTraining } from "@/game/types";
import { formatDuration, useNow } from "@/game/useNow";
import { t } from "@/i18n";
import { adsAvailable, newNonce, showRewarded } from "@/lib/ads";
import { supabase } from "@/lib/supabase";
import { colors } from "@/theme";

const descriptions: Record<PerkTraining["perk"], string> = {
  strength: "Savaş hasarının ana kaynağı.",
  education: "Siyaset ve devlet görevlerinde gerekli.",
  endurance: "Fabrikada üretimini ve maaşını artırır.",
};

export default function Statlar() {
  const { player, perk, region, config, refresh } = useGame();
  const now = useNow();
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);
  if (!player) return null;

  const premium = isPremium(player);
  const edu = region?.education_index ?? 5;

  const left = perk ? new Date(perk.ends_at).getTime() - now : 0;
  const total = perk
    ? new Date(perk.ends_at).getTime() - new Date(perk.started_at).getTime()
    : 1;
  // Sunucudaki rush_perk ile aynı hesap: başlayan her 10 dakika için ayardaki kadar altın.
  const rushCost =
    Math.max(1, Math.ceil(left / 600_000)) *
    (config.perk_rush_gold_per_10min ?? 1);

  async function start(p: PerkTraining["perk"], paidWith: "money" | "gold") {
    setBusy(true);
    const { error } = await supabase.rpc("start_perk", {
      p_perk: p,
      p_paid_with: paidWith,
    });
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: "error" });
      return;
    }
    setToast({
      id: Date.now(),
      text: t("{p} eğitimi başladı", { p: perkNames[p] }),
      tone: "reward",
    });
    await refresh();
  }

  // Ödüllü reklam: süren eğitimden dakika düşer (günlük sınırlı)
  const [adLeft, setAdLeft] = useState<{
    left: number;
    minutes: number;
  } | null>(null);
  const ads = adsAvailable();
  useEffect(() => {
    if (!ads) return;
    supabase.rpc("ad_offers").then(({ data }) => {
      const d = data as { perk_left: number; perk_minutes: number } | null;
      if (d) setAdLeft({ left: d.perk_left, minutes: d.perk_minutes });
    });
  }, [ads, perk?.ends_at]);
  async function adRush() {
    setBusy(true);
    const nonce = newNonce();
    const r = await showRewarded({
      userId: player!.id,
      customData: JSON.stringify({ k: "perk", n: nonce }),
    });
    if (r !== "earned") {
      setBusy(false);
      setToast({
        id: Date.now(),
        text:
          r === "closed"
            ? t("Reklam yarıda kapandı, ödül verilmedi.")
            : t("Şu an reklam yok, biraz sonra tekrar dene."),
        tone: "error",
      });
      return;
    }
    const { data, error } = await supabase.rpc("claim_ad_reward", {
      p_kind: "perk",
      p_ref: null,
      p_nonce: nonce,
    });
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: "error" });
      return;
    }
    setToast({
      id: Date.now(),
      text: (data as { granted?: boolean } | null)?.granted
        ? t("Eğitim {m} dakika kısaldı", { m: adLeft?.minutes ?? 30 })
        : t("Ödül doğrulanıyor; birkaç saniye içinde geçer."),
      tone: "reward",
    });
    await refresh();
  }

  async function rush() {
    setBusy(true);
    const { data, error } = await supabase.rpc("rush_perk");
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: "error" });
      return;
    }
    setToast({
      id: Date.now(),
      text: t("Eğitim tamamlandı · −{g} altın", {
        g: formatGoldInt(Number(data)),
      }),
      tone: "reward",
    });
    await refresh();
  }

  return (
    <View style={{ flex: 1 }}>
      <Screen
        section="statlar"
        title={t("Statlar")}
        subtitle={
          t("Eğitim endeksi {e}", { e: edu }) +
          (premium ? t(" · premium ×2 hız") : "")
        }
      >
        <View style={styles.cols}>
          {(["strength", "education", "endurance"] as const).map((p) => {
            const level = player[p];
            const money = perkQuote(level + 1, edu, "money", premium, config);
            const gold = perkQuote(level + 1, edu, "gold", premium, config);
            const training = perk?.perk === p;
            return (
              <Panel
                key={p}
                style={[
                  styles.card,
                  training && { borderWidth: 2, borderColor: colors.xp },
                ]}
              >
                <View style={styles.rowBetween}>
                  <Text style={styles.name}>{perkNames[p]}</Text>
                  <Text style={styles.level}>{level}</Text>
                </View>
                <Text style={styles.muted}>{t(descriptions[p])}</Text>
                <View style={{ flex: 1 }} />
                {training && perk ? (
                  left > 0 ? (
                    <View style={styles.training}>
                      <View style={styles.rowBetween}>
                        <Text style={[styles.bold, { color: colors.xp }]}>
                          {t("Eğitimde → {n}", { n: perk.target_level })}
                        </Text>
                        <Text style={styles.timer}>{formatDuration(left)}</Text>
                      </View>
                      <ProgressBar
                        value={1 - left / total}
                        color={colors.xp}
                        height={10}
                      />
                      <GameButton
                        tone="gold"
                        label={t("Altınla bitir · {g} altın", {
                          g: formatGoldInt(rushCost),
                        })}
                        onPress={rush}
                        disabled={busy}
                      />
                      {ads && adLeft ? (
                        <GameButton
                          tone="xp"
                          label={
                            adLeft.left > 0
                              ? t("Reklam izle · −{m} dk ({n} hak)", {
                                  m: adLeft.minutes,
                                  n: adLeft.left,
                                })
                              : t("Bugünkü reklam hakkın bitti")
                          }
                          onPress={adRush}
                          disabled={busy || adLeft.left <= 0}
                        />
                      ) : null}
                    </View>
                  ) : (
                    <GameButton
                      tone="xp"
                      label={t("Eğitim bitti · {n}. seviyeyi al", {
                        n: perk.target_level,
                      })}
                      onPress={refresh}
                      disabled={busy}
                    />
                  )
                ) : (
                  <>
                    <GameButton
                      tone="friend"
                      label={t("Para · {d} · {m}", {
                        d: humanDuration(money.seconds),
                        m: formatMoney(money.money),
                      })}
                      onPress={() => start(p, "money")}
                      disabled={busy || !!perk}
                    />
                    <GameButton
                      tone="gold"
                      label={t("Altın · {d} · {g} altın", {
                        d: humanDuration(gold.seconds),
                        g: formatGoldInt(gold.gold),
                      })}
                      onPress={() => start(p, "gold")}
                      disabled={busy || !!perk}
                    />
                  </>
                )}
              </Panel>
            );
          })}
        </View>
        {perk ? (
          <Text style={styles.muted}>
            {t(
              "Aynı anda tek stat eğitilir. Bitince ya da altınla bitirince yenisini başlatabilirsin.",
            )}
          </Text>
        ) : null}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flex: 1, flexDirection: "row", gap: 10 },
  card: { flex: 1 },
  rowBetween: {
    flexDirection: "row",
    justifyContent: "space-between",
    alignItems: "center",
  },
  name: { color: colors.text, fontSize: 18, fontWeight: "800" },
  level: { color: colors.text, fontSize: 28, fontWeight: "800" },
  muted: { color: colors.muted, fontSize: 12 },
  bold: { color: colors.text, fontSize: 14, fontWeight: "700" },
  training: { gap: 8 },
  timer: {
    color: colors.text,
    fontSize: 18,
    fontWeight: "800",
    fontVariant: ["tabular-nums"],
  },
});
