import { router, type Href } from "expo-router";
import {
  useCallback,
  useEffect,
  useRef,
  useState,
  useSyncExternalStore,
} from "react";
import {
  AppState,
  Modal,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  View,
} from "react-native";

import { GameButton, Panel, PanelTitle } from "@/components/ui";
import {
  HeadlineTicker,
  headlineText,
  timeAgo,
  type Headline,
} from "@/features/Headlines";
import { formatGold, formatGoldInt } from "@/game/format";
import { errorText, useGame } from "@/game/GameProvider";
import { resourceColors } from "@/game/resourceColors";
import {
  perkNames,
  resourceNames,
  type PerkTraining,
  type ResourceKey,
} from "@/game/types";
import { t, translateTitle } from "@/i18n";
import { adsAvailable, newNonce, showRewarded } from "@/lib/ads";
import { supabase } from "@/lib/supabase";
import { colors, radius, touch } from "@/theme";

type Earning = { reason: string; item: string; amount: number };
type Duty =
  | {
      kind: "laws_to_vote" | "elections_to_vote" | "state_wars" | "reports";
      n: number;
      route: string;
    }
  | { kind: "state_budget"; gold: number; money: number; route: string }
  | {
      kind: "army_order";
      army: string;
      region: string | null;
      war: string;
      side: "attacker" | "defender";
      route: string;
    }
  | { kind: "army_no_order"; army: string; route: string };
type Report = {
  show: true;
  since: string;
  earnings: Earning[];
  events: {
    kind: string;
    params: { stat?: PerkTraining["perk"]; level?: number };
    at: string;
  }[];
  laws: {
    title: string;
    status: "passed" | "rejected" | "failed" | "voting";
  }[];
  duties: Duty[];
  headlines: Headline[];
  auto_energy?: number;
  offline?: { id: number; amount: number; hours: number } | null;
};

const HEARTBEAT_MS = 120_000;

// "Sen yokken" penceresi açıkken diğer açılış pencereleri (duyurular) bekler
let awayVisible = false;
const awayListeners = new Set<() => void>();
function setAwayVisible(v: boolean) {
  if (awayVisible === v) return;
  awayVisible = v;
  awayListeners.forEach((l) => l());
}
export function useAwayVisible() {
  return useSyncExternalStore(
    (l) => {
      awayListeners.add(l);
      return () => awayListeners.delete(l);
    },
    () => awayVisible,
    () => awayVisible,
  );
}

const reasonNames: Record<string, string> = {
  auto_work: "Otomatik çalışma",
  factory_output: "Fabrika üretimi",
  market_sell: "Pazar satışı",
  market_buy: "Pazar alımı",
  market_refund: "Pazar iadesi",
  state_transfer: "Devlet aktarımı",
  offline_income: "Çevrimdışı kazanç",
};
const lawStatus: Record<string, { label: string; color: string }> = {
  passed: { label: "Kabul edildi", color: colors.friend },
  rejected: { label: "Reddedildi", color: colors.enemy },
  failed: { label: "Uygulanamadı", color: colors.enemy },
  voting: { label: "Oylamada", color: colors.gold },
};

function itemName(item: string) {
  if (item === "money") return t("para");
  return resourceNames[item as ResourceKey] ?? item;
}
function itemColor(item: string) {
  if (item === "money") return colors.money;
  return resourceColors[item as ResourceKey] ?? colors.text;
}

function awayFor(since: string) {
  const s = Math.max(0, (Date.now() - new Date(since).getTime()) / 1000);
  const d = Math.floor(s / 86400);
  const h = Math.floor((s % 86400) / 3600);
  const m = Math.floor((s % 3600) / 60);
  if (d > 0) return t("{d} gün {h} saat", { d, h });
  if (h > 0) return t("{h} saat {m} dakika", { h, m });
  return t("{m} dakika", { m: Math.max(1, m) });
}

function dutyText(d: Duty): { text: string; color: string; icon: string } {
  switch (d.kind) {
    case "laws_to_vote":
      return {
        text: t("Oy vermeni bekleyen {n} kanun var", { n: d.n }),
        color: colors.gold,
        icon: "⚖",
      };
    case "elections_to_vote":
      return {
        text: t("Oy vermediğin {n} seçim açık", { n: d.n }),
        color: colors.xp,
        icon: "☑",
      };
    case "state_wars":
      return {
        text: t("Devletin {n} cephede savaşıyor", { n: d.n }),
        color: colors.enemy,
        icon: "⚔",
      };
    case "reports":
      return {
        text: t("İncelenmeyi bekleyen {n} sohbet şikayeti var", { n: d.n }),
        color: colors.shop,
        icon: "⚑",
      };
    case "state_budget":
      return {
        text: t("Devlet bütçesi: {g} altın · {m} para", {
          g: formatGoldInt(d.gold),
          m: formatGoldInt(d.money),
        }),
        color: colors.money,
        icon: "◈",
      };
    case "army_order": {
      const target =
        d.war === "training"
          ? t("Eğitim savaşı")
          : d.war === "revolution"
            ? t("{r} devrimi", { r: d.region ?? "" })
            : t("{r} cephesi", { r: d.region ?? "" });
      return {
        text: t("{a} emri: {w} · {s}", {
          a: d.army,
          w: target,
          s: d.side === "attacker" ? t("saldır") : t("savun"),
        }),
        color: colors.enemy,
        icon: "➤",
      };
    }
    case "army_no_order":
      return {
        text: t("{a} ordunun emri yok; açık cepheler var", { a: d.army }),
        color: colors.gold,
        icon: "➤",
      };
  }
}

// Çevrimdışı kazancı ödüllü reklamla bir kez 2 katına çıkarma
function OfflineDouble({
  offline,
}: {
  offline: { id: number; amount: number; hours: number };
}) {
  const { player, refresh } = useGame();
  const [state, setState] = useState<"idle" | "busy" | "done" | "error">(
    "idle",
  );
  const [msg, setMsg] = useState("");
  if (!adsAvailable() || !player) return null;
  if (state === "done") {
    return (
      <Text style={[styles.small, { color: colors.friend, fontWeight: "800" }]}>
        {t("2 katına çıktı: +{m}", { m: formatGoldInt(offline.amount) })}
      </Text>
    );
  }
  return (
    <View style={{ gap: 4, marginTop: 4 }}>
      <GameButton
        tone="gold"
        label={
          state === "busy"
            ? t("Reklam açılıyor…")
            : t("Reklam izle, 2 katına çıkar (+{m})", {
                m: formatGoldInt(offline.amount),
              })
        }
        disabled={state === "busy"}
        onPress={async () => {
          setState("busy");
          const nonce = newNonce();
          const r = await showRewarded({
            userId: player.id,
            customData: JSON.stringify({
              k: "offline",
              r: offline.id,
              n: nonce,
            }),
          });
          if (r !== "earned") {
            setState("error");
            setMsg(
              r === "closed"
                ? t("Reklam yarıda kapandı, ödül verilmedi.")
                : t("Şu an reklam yok, biraz sonra tekrar dene."),
            );
            return;
          }
          const { data, error } = await supabase.rpc("claim_ad_reward", {
            p_kind: "offline",
            p_ref: offline.id,
            p_nonce: nonce,
          });
          if (error || !(data as { granted?: boolean } | null)?.granted) {
            setState("error");
            setMsg(
              error
                ? errorText(error)
                : t("Ödül doğrulanıyor; birkaç saniye içinde hesabına geçer."),
            );
            refresh();
            return;
          }
          setState("done");
          refresh();
        }}
      />
      {state === "error" ? <Text style={styles.small}>{msg}</Text> : null}
    </View>
  );
}

// Uygulama açılınca ve arka plandan dönünce "Sen yokken" raporunu ister; açıkken düzenli olarak "buradayım" der.
export function AwayReport() {
  const { player, refresh } = useGame();
  const playerId = player?.id;
  const [report, setReport] = useState<Report | null>(null);
  const asking = useRef(false);
  const refreshRef = useRef(refresh);
  useEffect(() => {
    refreshRef.current = refresh;
  }, [refresh]);

  const ask = useCallback(async () => {
    if (asking.current) return;
    asking.current = true;
    const { data } = await supabase.rpc("away_report");
    asking.current = false;
    const r = data as Report | { show: false } | null;
    if (!r || !r.show) return;
    const empty =
      (r.offline ? 1 : 0) +
        r.earnings.length +
        r.events.length +
        r.laws.length +
        r.duties.length +
        r.headlines.length ===
      0;
    if (!empty) {
      setReport(r);
      refreshRef.current();
    }
  }, []);

  useEffect(() => {
    if (!playerId) return;
    ask();
    const beat = setInterval(() => {
      if (AppState.currentState === "active") supabase.rpc("touch_seen");
    }, HEARTBEAT_MS);
    const sub = AppState.addEventListener("change", (s) => {
      if (s === "active") ask();
      else supabase.rpc("touch_seen");
    });
    return () => {
      clearInterval(beat);
      sub.remove();
    };
  }, [playerId, ask]);

  useEffect(() => {
    setAwayVisible(!!report);
  }, [report]);

  if (!report) return null;
  const close = () => setReport(null);
  const go = (route: string) => {
    close();
    router.navigate(route as Href);
  };

  return (
    <Modal
      visible
      transparent
      animationType="fade"
      supportedOrientations={["landscape", "portrait"]}
      onRequestClose={close}
    >
      <View style={styles.backdrop}>
        <View style={styles.sheet}>
          <View style={styles.head}>
            <View style={{ flex: 1 }}>
              <Text style={styles.kicker}>{t("SEN YOKKEN")}</Text>
              <Text style={styles.title}>
                {t("Tekrar hoş geldin, {n}", { n: player?.nickname ?? "" })}
              </Text>
              <Text style={styles.muted}>
                {t("{d} boyunca uzaktaydın. İşte olanlar:", {
                  d: awayFor(report.since),
                })}
              </Text>
            </View>
            <GameButton
              label={t("Oyuna dön")}
              onPress={close}
              style={{ minWidth: 150 }}
            />
          </View>

          <View style={styles.cols}>
            <Panel style={styles.col}>
              <PanelTitle>{t("Kazandıkların")}</PanelTitle>
              <ScrollView contentContainerStyle={{ gap: 6 }}>
                {report.earnings.length === 0 && report.events.length === 0 ? (
                  <Text style={styles.small}>
                    {t(
                      "Bu sürede kazanç yok. Fabrika kurup işçi çalıştırırsan ya da pazara satış teklifi koyarsan sen yokken de kazanırsın.",
                    )}
                  </Text>
                ) : null}
                {report.earnings.map((e, i) => (
                  <View key={`${e.reason}-${e.item}-${i}`} style={styles.row}>
                    <Text style={styles.rowLabel} numberOfLines={1}>
                      {e.reason.startsWith("admin:")
                        ? t("Yönetim hediyesi")
                        : e.reason === "auto_work" && report.auto_energy
                          ? t("Otomatik çalışma ({n} enerji)", {
                              n: report.auto_energy,
                            })
                          : t(reasonNames[e.reason] ?? e.reason)}
                    </Text>
                    <Text
                      style={[
                        styles.amount,
                        {
                          color:
                            e.amount < 0 ? colors.enemy : itemColor(e.item),
                        },
                      ]}
                    >
                      {e.amount > 0 ? "+" : ""}
                      {formatGold(e.amount)} {itemName(e.item)}
                    </Text>
                  </View>
                ))}
                {report.offline ? (
                  <OfflineDouble offline={report.offline} />
                ) : null}
                {report.events.map((ev, i) =>
                  ev.kind === "stat_done" && ev.params.stat ? (
                    <View key={`ev-${i}`} style={styles.row}>
                      <Text style={styles.rowLabel} numberOfLines={2}>
                        {t("{s} eğitimin bitti", {
                          s: perkNames[ev.params.stat],
                        })}
                      </Text>
                      <Text style={[styles.amount, { color: colors.xp }]}>
                        {t("Sv {l}", { l: ev.params.level ?? 0 })}
                      </Text>
                    </View>
                  ) : null,
                )}
              </ScrollView>
            </Panel>

            <Panel style={styles.col}>
              <PanelTitle>{t("Bilmen gerekenler")}</PanelTitle>
              <ScrollView contentContainerStyle={{ gap: 6 }}>
                {report.duties.length === 0 ? (
                  <Text style={styles.small}>
                    {t("Seni bekleyen bir iş yok.")}
                  </Text>
                ) : null}
                {report.duties.map((d, i) => {
                  const x = dutyText(d);
                  return (
                    <Pressable
                      key={`${d.kind}-${i}`}
                      accessibilityRole="button"
                      accessibilityHint={t("İlgili ekrana git")}
                      onPress={() => go(d.route)}
                      style={({ pressed }) => [
                        styles.duty,
                        { borderLeftColor: x.color },
                        pressed && { backgroundColor: colors.line },
                      ]}
                    >
                      <Text style={[styles.icon, { color: x.color }]}>
                        {x.icon}
                      </Text>
                      <Text style={styles.dutyText}>{x.text}</Text>
                      <Text style={styles.small}>›</Text>
                    </Pressable>
                  );
                })}
              </ScrollView>
            </Panel>

            <Panel style={styles.col}>
              <PanelTitle>{t("Devletinde")}</PanelTitle>
              <ScrollView contentContainerStyle={{ gap: 6 }}>
                {report.laws.length === 0 ? (
                  <Text style={styles.small}>
                    {t("Bu sürede sonuçlanan kanun yok.")}
                  </Text>
                ) : null}
                {report.laws.map((l, i) => {
                  const st = lawStatus[l.status] ?? lawStatus.voting;
                  return (
                    <View key={i} style={{ gap: 2 }}>
                      <Text style={styles.rowLabel} numberOfLines={2}>
                        {translateTitle(l.title)}
                      </Text>
                      <Text
                        style={{
                          color: st.color,
                          fontWeight: "800",
                          fontSize: 12,
                        }}
                      >
                        {t(st.label)}
                      </Text>
                    </View>
                  );
                })}
                {report.headlines.length > 0 ? (
                  <>
                    <Text style={[styles.small, { marginTop: 6 }]}>
                      {t("DÜNYADA")}
                    </Text>
                    {report.headlines.slice(0, 6).map((h, i) => {
                      const x = headlineText(h);
                      return (
                        <View
                          key={`h-${i}`}
                          style={{
                            flexDirection: "row",
                            gap: 6,
                            alignItems: "center",
                          }}
                        >
                          <View
                            style={[
                              styles.dotSmall,
                              { backgroundColor: x.color },
                            ]}
                          />
                          <Text
                            style={[
                              styles.small,
                              { flex: 1, color: colors.text },
                            ]}
                            numberOfLines={2}
                          >
                            {x.text}
                          </Text>
                          <Text style={styles.small}>{timeAgo(h.at)}</Text>
                        </View>
                      );
                    })}
                  </>
                ) : null}
              </ScrollView>
            </Panel>
          </View>

          <HeadlineTicker items={report.headlines} />
        </View>
      </View>
    </Modal>
  );
}

const styles = StyleSheet.create({
  backdrop: {
    flex: 1,
    backgroundColor: "rgba(8,6,20,0.85)",
    padding: 14,
    justifyContent: "center",
  },
  sheet: {
    flex: 1,
    maxHeight: 520,
    backgroundColor: colors.stage,
    borderRadius: radius.lg,
    padding: 14,
    gap: 10,
    borderWidth: 1,
    borderColor: colors.line,
  },
  head: { flexDirection: "row", alignItems: "center", gap: 12 },
  kicker: {
    color: colors.gold,
    fontWeight: "900",
    fontSize: 11,
    letterSpacing: 1.5,
  },
  title: { color: colors.text, fontWeight: "900", fontSize: 20 },
  muted: { color: colors.muted, fontSize: 13 },
  small: { color: colors.faint, fontSize: 12 },
  cols: { flex: 1, flexDirection: "row", gap: 10 },
  col: { flex: 1, gap: 8 },
  row: {
    flexDirection: "row",
    alignItems: "center",
    justifyContent: "space-between",
    gap: 8,
    minHeight: 28,
  },
  rowLabel: { flex: 1, color: colors.text, fontSize: 13, fontWeight: "700" },
  amount: { fontWeight: "900", fontSize: 13 },
  duty: {
    minHeight: touch,
    flexDirection: "row",
    alignItems: "center",
    gap: 8,
    paddingHorizontal: 10,
    paddingVertical: 6,
    borderRadius: radius.sm,
    backgroundColor: colors.panelAlt,
    borderLeftWidth: 4,
  },
  icon: { fontSize: 16, fontWeight: "900", width: 18, textAlign: "center" },
  dutyText: { flex: 1, color: colors.text, fontSize: 13, fontWeight: "700" },
  dotSmall: { width: 6, height: 6, borderRadius: 3 },
});
