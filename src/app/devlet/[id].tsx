import { withMoney } from "@/components/Money";
import { router, useFocusEffect, useLocalSearchParams } from "expo-router";
import { useCallback, useState } from "react";
import { Pressable, StyleSheet, Text, View } from "react-native";

import { Screen } from "@/components/Screen";
import { Toast, type ToastMsg } from "@/components/Toast";
import { Loading, Panel, PanelTitle } from "@/components/ui";
import { DonateBox } from "@/features/DonateBox";
import { devColor } from "@/game/devScore";
import {
  formatAmount,
  formatGold,
  formatGoldInt,
  formatMoney,
} from "@/game/format";
import { errorText, useGame } from "@/game/GameProvider";
import { formatDuration, useNow } from "@/game/useNow";
import { resourceNames, type ResourceKey } from "@/game/types";
import { t, trName } from "@/i18n";
import { supabase } from "@/lib/supabase";
import { colors } from "@/theme";

type StateProfile = {
  id: number;
  name: string;
  color: string;
  gov_form: string;
  tax_pct: number;
  is_mine: boolean;
  president: string | null;
  capital: { id: number; name: string } | null;
  citizens: number;
  budget: Record<string, number>;
  regions: { id: number; name: string; dev: number }[];
  parties: {
    id: number;
    name: string;
    color: string;
    seats: number;
    members: number;
  }[];
  treaties: {
    kind: "peace" | "alliance";
    ends_at: string;
    other: { id: number; name: string; color: string };
  }[];
  wars: {
    id: number;
    kind: string;
    ends_at: string | null;
    region: string;
    side: "attacker" | "defender";
    other: string | null;
  }[];
};

const govForms: Record<string, string> = {
  presidential: "Başkanlık sistemi",
  parliamentary: "Parlamenter sistem",
  dictatorship: "Diktatörlük",
  monarchy: "Monarşi",
  single_party: "Tek parti",
  neutral: "Tarafsız",
};

// Devlet profili: yönetim, iller, partiler, antlaşmalar ve süren savaşlar
export default function DevletProfili() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const now = useNow();
  const [s, setS] = useState<StateProfile | null | undefined>(undefined);
  const [failed, setFailed] = useState(false);
  const { refresh } = useGame();
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);
  // Bağış: herkes herhangi bir devletin bütçesine bağış yapabilir
  async function run(
    fn: string,
    args: Record<string, unknown>,
    ok: (d: unknown) => string,
  ) {
    setBusy(true);
    const { data, error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: "error" });
      return;
    }
    setToast({ id: Date.now(), text: ok(data), tone: "reward" });
    await Promise.all([load(), refresh()]);
  }

  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc("state_profile", {
      p_state: Number(id),
    });
    setFailed(!!error);
    if (!error) setS((data as StateProfile | null) ?? null);
  }, [id]);
  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );

  const go = (pathname: "/parti/[id]" | "/devlet/[id]", pid: number) =>
    router.navigate({ pathname, params: { id: String(pid) } });

  return (
    <View style={{ flex: 1 }}>
      <Screen
        section="siyaset"
        title={s ? trName(s.name) : t("Devlet")}
        subtitle={s ? t(govForms[s.gov_form] ?? s.gov_form) : ""}
      >
        {s === undefined ? (
          <Loading failed={failed} onRetry={load} color={colors.gold} />
        ) : s === null ? (
          <Panel>
            <Text style={styles.muted}>{t("Bu devlet artık yok.")}</Text>
          </Panel>
        ) : (
          <View style={styles.cols}>
            <View style={{ width: 260, gap: 10 }}>
              <Panel style={{ borderLeftWidth: 4, borderLeftColor: s.color }}>
                <Text style={styles.title}>{trName(s.name)}</Text>
                {s.is_mine ? (
                  <Text style={[styles.small, { color: colors.friend }]}>
                    {t("Vatandaşı olduğun devlet")}
                  </Text>
                ) : null}
                <Row
                  label={t("Başkan")}
                  value={s.president ?? t("yok")}
                  onPress={
                    s.president
                      ? () =>
                          router.navigate({
                            pathname: "/oyuncu/[nick]",
                            params: { nick: s.president! },
                          })
                      : undefined
                  }
                />
                <Row
                  label={t("Başkent")}
                  value={s.capital ? s.capital.name : "—"}
                  onPress={
                    s.capital
                      ? () =>
                          router.navigate({
                            pathname: "/bolge/[id]",
                            params: { id: String(s.capital!.id) },
                          })
                      : undefined
                  }
                />
                <Row label={t("Vatandaş")} value={String(s.citizens)} />
                <Row label={t("İl")} value={String(s.regions.length)} />
                <Row label={t("Çalışma vergisi")} value={`%${s.tax_pct}`} />
              </Panel>
              <Panel>
                <PanelTitle>{t("Bütçe")}</PanelTitle>
                {Object.keys(s.budget).length === 0 ? (
                  <Text style={styles.small}>{t("Bütçe boş.")}</Text>
                ) : null}
                {Object.entries(s.budget).map(([k, v]) => (
                  <Row
                    key={k}
                    label={
                      k === "money"
                        ? t("Para")
                        : k === "gold"
                          ? t("Altın")
                          : (resourceNames[k as ResourceKey] ?? k)
                    }
                    value={k === "money" ? formatMoney(v) : formatGoldInt(v)}
                  />
                ))}
              </Panel>
              <Panel>
                <PanelTitle>{t("Bütçeye bağış")}</PanelTitle>
                <DonateBox target="state" id={s.id} busy={busy} run={run} />
              </Panel>
            </View>

            <View style={{ flex: 1, gap: 10 }}>
              {s.wars.length ? (
                <Panel style={{ borderWidth: 1, borderColor: colors.enemy }}>
                  <PanelTitle>{t("Süren savaşlar")}</PanelTitle>
                  {s.wars.map((w) => (
                    <Pressable
                      key={w.id}
                      accessibilityRole="link"
                      onPress={() => router.navigate("/savas")}
                      style={styles.row}
                    >
                      <Text
                        style={[
                          styles.bold,
                          {
                            flex: 1,
                            color:
                              w.side === "attacker"
                                ? colors.enemy
                                : colors.friend,
                          },
                        ]}
                        numberOfLines={1}
                      >
                        {w.kind === "revolution"
                          ? t("{r} · devrim", { r: w.region })
                          : w.side === "attacker"
                            ? t("{r} iline saldırı", { r: w.region })
                            : t("{r} savunması", { r: w.region })}
                        {w.other ? ` · ${trName(w.other)}` : ""}
                      </Text>
                      {w.ends_at ? (
                        <Text style={styles.small}>
                          {formatDuration(
                            Math.max(0, new Date(w.ends_at).getTime() - now),
                          )}
                        </Text>
                      ) : null}
                    </Pressable>
                  ))}
                </Panel>
              ) : null}
              <Panel>
                <PanelTitle
                  right={<Text style={styles.small}>{s.parties.length}</Text>}
                >
                  {t("Partiler")}
                </PanelTitle>
                {s.parties.length === 0 ? (
                  <Text style={styles.small}>{t("Henüz parti yok.")}</Text>
                ) : null}
                {s.parties.map((p) => (
                  <Pressable
                    key={p.id}
                    accessibilityRole="link"
                    onPress={() => go("/parti/[id]", p.id)}
                    style={styles.row}
                  >
                    <View style={[styles.dot, { backgroundColor: p.color }]} />
                    <Text style={[styles.bold, { flex: 1 }]} numberOfLines={1}>
                      {p.name}
                    </Text>
                    <Text style={styles.small}>
                      {t("{m} üye · {s} sandalye", {
                        m: p.members,
                        s: p.seats,
                      })}{" "}
                      ›
                    </Text>
                  </Pressable>
                ))}
              </Panel>
              <Panel>
                <PanelTitle>{t("Antlaşmalar")}</PanelTitle>
                {s.treaties.length === 0 ? (
                  <Text style={styles.small}>
                    {t("Yürürlükte antlaşma yok.")}
                  </Text>
                ) : null}
                {s.treaties.map((x, i) => (
                  <Pressable
                    key={i}
                    accessibilityRole="link"
                    onPress={() => go("/devlet/[id]", x.other.id)}
                    style={styles.row}
                  >
                    <View
                      style={[styles.dot, { backgroundColor: x.other.color }]}
                    />
                    <Text style={[styles.bold, { flex: 1 }]} numberOfLines={1}>
                      {trName(x.other.name)}
                    </Text>
                    <Text
                      style={[
                        styles.small,
                        {
                          color:
                            x.kind === "alliance" ? colors.gold : colors.friend,
                        },
                      ]}
                    >
                      {x.kind === "alliance"
                        ? t("Askeri ittifak")
                        : t("Barış antlaşması")}{" "}
                      ·{" "}
                      {formatDuration(
                        Math.max(0, new Date(x.ends_at).getTime() - now),
                      )}
                    </Text>
                  </Pressable>
                ))}
              </Panel>
              <Panel>
                <PanelTitle
                  right={<Text style={styles.small}>{s.regions.length}</Text>}
                >
                  {t("İller")}
                </PanelTitle>
                <View style={styles.chips}>
                  {s.regions.map((g) => (
                    <Pressable
                      key={g.id}
                      accessibilityRole="link"
                      onPress={() =>
                        router.navigate({
                          pathname: "/bolge/[id]",
                          params: { id: String(g.id) },
                        })
                      }
                      style={[
                        styles.chip,
                        {
                          borderColor: devColor(g.dev),
                          minHeight: 36,
                          justifyContent: "center",
                        },
                      ]}
                    >
                      <Text style={styles.chipText}>
                        {g.name}
                        {s.capital?.id === g.id ? " ★" : ""}
                      </Text>
                    </Pressable>
                  ))}
                </View>
              </Panel>
            </View>
          </View>
        )}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

function Row({
  label,
  value,
  onPress,
}: {
  label: string;
  value: string;
  onPress?: () => void;
}) {
  const body = (
    <>
      <Text style={styles.muted}>{label}</Text>
      <Text
        style={[styles.bold, onPress && { color: colors.money }]}
        numberOfLines={1}
      >
        {withMoney(value)}
        {onPress ? " ›" : ""}
      </Text>
    </>
  );
  return onPress ? (
    <Pressable
      accessibilityRole="link"
      onPress={onPress}
      style={[styles.rowBetween, { minHeight: 44 }]}
    >
      {body}
    </Pressable>
  ) : (
    <View style={styles.rowBetween}>{body}</View>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: "row", gap: 10, alignItems: "flex-start" },
  title: { color: colors.text, fontSize: 20, fontWeight: "900" },
  bold: { color: colors.text, fontSize: 14, fontWeight: "700" },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  rowBetween: {
    flexDirection: "row",
    justifyContent: "space-between",
    alignItems: "center",
    gap: 6,
    minHeight: 28,
  },
  row: { minHeight: 44, flexDirection: "row", alignItems: "center", gap: 8 },
  dot: { width: 12, height: 12, borderRadius: 6 },
  chips: { flexDirection: "row", flexWrap: "wrap", gap: 6 },
  chip: {
    paddingHorizontal: 8,
    paddingVertical: 4,
    borderRadius: 8,
    borderWidth: 1,
    backgroundColor: colors.panelAlt,
  },
  chipText: { color: colors.text, fontSize: 12, fontWeight: "700" },
});
