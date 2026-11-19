import { router, useFocusEffect, useLocalSearchParams } from "expo-router";
import { useCallback, useState } from "react";
import { Pressable, StyleSheet, Text, View } from "react-native";

import { withMoney } from "@/components/Money";
import { Screen } from "@/components/Screen";
import { Loading, Panel, PanelTitle, ProgressBar } from "@/components/ui";
import { devColor, devLabel } from "@/game/devScore";
import { formatAmount, formatGoldInt, formatMoney } from "@/game/format";
import { resourceColors } from "@/game/resourceColors";
import { resourceNames, resourceUnits, type ResourceKey } from "@/game/types";
import { formatDuration, useNow } from "@/game/useNow";
import { t, trName } from "@/i18n";
import { supabase } from "@/lib/supabase";
import { colors } from "@/theme";

type IndexKey = "health" | "education" | "military" | "development";
type RegionProfile = {
  id: number;
  name: string;
  country: string;
  dev_score: number;
  state: { id: number; name: string; color: string } | null;
  is_capital: boolean;
  is_home: boolean;
  is_here: boolean;
  governor: string | null;
  autonomy: string | null;
  residents: number;
  present: number;
  energy_regen: number | null;
  index_max: number;
  indexes: Record<IndexKey, { value: number; decays_at: string | null }>;
  index_log: {
    key: IndexKey;
    delta: number;
    value: number;
    reason: "build" | "war" | "occupation" | "decay" | "admin";
    at: string;
  }[];
  resources: {
    key: ResourceKey;
    idx: number;
    reserve: number;
    reserve_max: number;
  }[];
  factories: {
    id: number;
    name: string;
    resource: ResourceKey;
    level: number;
    wage_pct: number;
    owner: string | null;
    workers: number;
  }[];
  factory_count: number;
  budget: Record<string, number>;
  war: {
    id: number;
    kind: string;
    ends_at: string | null;
    attacker: string | null;
    defender: string | null;
    attacker_damage: number;
    defender_damage: number;
  } | null;
  war_history: {
    kind: string;
    winner: "attacker" | "defender" | null;
    at: string;
    attacker: string | null;
    defender: string | null;
  }[];
  neighbors: { id: number; name: string; state: string | null; dev: number }[];
};

const indexNames: Record<IndexKey, string> = {
  health: "Sağlık",
  education: "Eğitim",
  military: "Askeri",
  development: "Kalkınma",
};
const indexHints: Record<IndexKey, string> = {
  health: "Enerji dolum hızını belirler",
  education: "Stat eğitimini hızlandırır",
  military: "Savunmaya hasar bonusu verir",
  development: "Maaşları ve gelişmişlik puanını artırır",
};
const reasonNames: Record<
  RegionProfile["index_log"][number]["reason"],
  string
> = {
  build: "bina",
  war: "savaş",
  occupation: "işgal",
  decay: "bakımsızlık",
  admin: "yönetim",
};

// İl sayfası: yönetim, endeksler (ve neden düştükleri), kaynaklar, fabrikalar, savaşlar, komşular
export default function BolgeSayfasi() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const now = useNow(30000);
  const [g, setG] = useState<RegionProfile | null | undefined>(undefined);
  const [failed, setFailed] = useState(false);

  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc("region_profile", {
      p_region: Number(id),
    });
    setFailed(!!error);
    if (!error) setG((data as RegionProfile | null) ?? null);
  }, [id]);
  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );
  const goRegion = (rid: number) =>
    router.push({ pathname: "/bolge/[id]", params: { id: String(rid) } });

  return (
    <Screen
      section="siyaset"
      title={g ? trName(g.name) : t("İl")}
      subtitle={g ? (g.state ? trName(g.state.name) : t("Devletsiz il")) : ""}
    >
      {g === undefined ? (
        <Loading failed={failed} onRetry={load} color={colors.gold} />
      ) : g === null ? (
        <Panel>
          <Text style={styles.muted}>{t("Bu il bulunamadı.")}</Text>
        </Panel>
      ) : (
        <View style={styles.cols}>
          <View style={{ width: 260, gap: 10 }}>
            <Panel
              style={{
                borderLeftWidth: 4,
                borderLeftColor: g.state?.color ?? colors.line,
              }}
            >
              <View style={styles.rowBetween}>
                <Text style={styles.title} numberOfLines={1}>
                  {trName(g.name)}
                </Text>
                <View
                  style={[
                    styles.badge,
                    { backgroundColor: devColor(g.dev_score) },
                  ]}
                >
                  <Text style={styles.badgeText}>{g.dev_score}</Text>
                </View>
              </View>
              <Text style={[styles.small, { color: devColor(g.dev_score) }]}>
                {devLabel(g.dev_score)}
              </Text>
              {g.is_home || g.is_here ? (
                <Text style={[styles.small, { color: colors.friend }]}>
                  {[
                    g.is_home ? t("İkamet ettiğin il") : null,
                    g.is_here ? t("Şu an buradasın") : null,
                  ]
                    .filter(Boolean)
                    .join(" · ")}
                </Text>
              ) : null}
              <Row
                label={t("Devlet")}
                value={
                  g.state
                    ? trName(g.state.name) +
                      (g.is_capital ? ` · ${t("Başkent")}` : "")
                    : t("yok")
                }
                onPress={
                  g.state
                    ? () =>
                        router.navigate({
                          pathname: "/devlet/[id]",
                          params: { id: String(g.state!.id) },
                        })
                    : undefined
                }
              />
              <Row label={t("Ülke")} value={t(g.country)} />
              <Row
                label={t("Vali")}
                value={g.governor ?? t("atanmadı")}
                onPress={
                  g.governor
                    ? () =>
                        router.navigate({
                          pathname: "/oyuncu/[nick]",
                          params: { nick: g.governor! },
                        })
                    : undefined
                }
              />
              {g.autonomy ? (
                <Row label={t("Özerklik")} value={g.autonomy} />
              ) : null}
              <Row label={t("İkamet eden")} value={String(g.residents)} />
              <Row label={t("Şu an burada")} value={String(g.present)} />
              <Row label={t("Fabrika")} value={String(g.factory_count)} />
              {g.energy_regen ? (
                <Row
                  label={t("Enerji dolumu")}
                  value={t("+{r} / 10 dk", { r: g.energy_regen })}
                />
              ) : null}
            </Panel>
            <Panel>
              <PanelTitle>{t("İl bütçesi")}</PanelTitle>
              {Object.keys(g.budget).length === 0 ? (
                <Text style={styles.small}>{t("Bütçe boş.")}</Text>
              ) : null}
              {Object.entries(g.budget).map(([k, v]) => (
                <Row
                  key={k}
                  label={
                    k === "money"
                      ? t("Para")
                      : k === "gold"
                        ? t("Altın")
                        : (resourceNames[k as ResourceKey] ?? k)
                  }
                  value={
                    k === "money"
                      ? formatMoney(v)
                      : k === "gold"
                        ? formatGoldInt(v)
                        : formatAmount(v)
                  }
                />
              ))}
            </Panel>
            {g.neighbors.length ? (
              <Panel>
                <PanelTitle
                  right={<Text style={styles.small}>{g.neighbors.length}</Text>}
                >
                  {t("Komşu iller")}
                </PanelTitle>
                <View style={styles.chips}>
                  {g.neighbors.map((n) => (
                    <Pressable
                      key={n.id}
                      accessibilityRole="link"
                      accessibilityLabel={`${n.name}${n.state ? `, ${n.state}` : ""}`}
                      onPress={() => goRegion(n.id)}
                      style={[styles.chip, { borderColor: devColor(n.dev) }]}
                    >
                      <Text style={styles.chipText}>{trName(n.name)}</Text>
                    </Pressable>
                  ))}
                </View>
              </Panel>
            ) : null}
          </View>

          <View style={{ flex: 1, gap: 10 }}>
            {g.war ? (
              <Panel style={{ borderWidth: 1, borderColor: colors.enemy }}>
                <PanelTitle
                  right={
                    g.war.ends_at ? (
                      <Text style={styles.small}>
                        {formatDuration(
                          Math.max(0, new Date(g.war.ends_at).getTime() - now),
                        )}
                      </Text>
                    ) : undefined
                  }
                >
                  {g.war.kind === "revolution"
                    ? t("Devrim sürüyor")
                    : t("Savaş sürüyor")}
                </PanelTitle>
                <WarBar
                  a={g.war.attacker_damage}
                  d={g.war.defender_damage}
                  aName={
                    g.war.attacker ? trName(g.war.attacker) : t("Devrimciler")
                  }
                  dName={g.war.defender ? trName(g.war.defender) : "—"}
                />
                <Pressable
                  accessibilityRole="link"
                  onPress={() => router.navigate("/savas")}
                  style={{ minHeight: 44, justifyContent: "center" }}
                >
                  <Text style={{ color: colors.enemy, fontWeight: "800" }}>
                    {t("Cepheye git ›")}
                  </Text>
                </Pressable>
              </Panel>
            ) : null}

            <Panel>
              <PanelTitle
                right={
                  <Text style={styles.small}>
                    {t("en fazla {m}", { m: g.index_max })}
                  </Text>
                }
              >
                {t("Endeksler")}
              </PanelTitle>
              {(
                ["health", "education", "military", "development"] as IndexKey[]
              ).map((k) => {
                const ix = g.indexes[k];
                const left = ix.decays_at
                  ? new Date(ix.decays_at).getTime() - now
                  : null;
                return (
                  <View key={k} style={{ gap: 3 }}>
                    <View style={styles.rowBetween}>
                      <Text style={styles.bold}>
                        {t(indexNames[k])}{" "}
                        <Text style={styles.small}>· {t(indexHints[k])}</Text>
                      </Text>
                      <Text style={styles.bold}>
                        {ix.value}/{g.index_max}
                      </Text>
                    </View>
                    <ProgressBar
                      value={ix.value / g.index_max}
                      color={indexColor(ix.value)}
                      height={8}
                    />
                    {left !== null ? (
                      <Text style={styles.small}>
                        {left > 0
                          ? t("Yatırım yapılmazsa {t} sonra 1 düşer", {
                              t:
                                left > 172800000
                                  ? t("{d} gün", {
                                      d: Math.ceil(left / 86400000),
                                    })
                                  : formatDuration(left),
                            })
                          : t("Bakımsız: yakında 1 düşecek")}
                      </Text>
                    ) : null}
                  </View>
                );
              })}
              <Text style={styles.small}>
                {t(
                  "Savaş biten ilde sağlık ve askeri 1 düşer; il el değiştirirse kalkınma da düşer. 6 ve üstündeki endeksler 14 gün yatırım almazsa 1 puan aşınır.",
                )}
              </Text>
            </Panel>

            {g.index_log.length ? (
              <Panel>
                <PanelTitle>{t("Son değişiklikler")}</PanelTitle>
                {g.index_log.map((l, i) => (
                  <View key={i} style={styles.rowBetween}>
                    <Text
                      style={[
                        styles.bold,
                        { color: l.delta > 0 ? colors.friend : colors.enemy },
                      ]}
                    >
                      {t(indexNames[l.key])}{" "}
                      {l.delta > 0 ? `+${l.delta}` : l.delta} → {l.value}
                    </Text>
                    <Text style={styles.small}>
                      {t(reasonNames[l.reason])} · {timeAgo(l.at, now)}
                    </Text>
                  </View>
                ))}
              </Panel>
            ) : null}

            <Panel>
              <PanelTitle>{t("Kaynaklar")}</PanelTitle>
              {g.resources.length === 0 ? (
                <Text style={styles.small}>{t("Bu ilde kaynak yok.")}</Text>
              ) : null}
              {g.resources.map((r) => (
                <View key={r.key} style={{ gap: 3 }}>
                  <View style={styles.rowBetween}>
                    <Text
                      style={[styles.bold, { color: resourceColors[r.key] }]}
                    >
                      {resourceNames[r.key]}{" "}
                      <Text style={styles.small}>
                        {t("Endeks {l}", { l: r.idx })}
                      </Text>
                    </Text>
                    <Text style={styles.small}>
                      {formatAmount(r.reserve)} / {formatAmount(r.reserve_max)}{" "}
                      {resourceUnits[r.key]}
                    </Text>
                  </View>
                  <ProgressBar
                    value={r.reserve_max > 0 ? r.reserve / r.reserve_max : 0}
                    color={resourceColors[r.key]}
                    height={6}
                  />
                </View>
              ))}
            </Panel>

            <Panel>
              <PanelTitle
                right={<Text style={styles.small}>{g.factory_count}</Text>}
              >
                {t("Fabrikalar")}
              </PanelTitle>
              {g.factories.length === 0 ? (
                <Text style={styles.small}>{t("Bu ilde fabrika yok.")}</Text>
              ) : null}
              {g.factories.map((f) => (
                <View key={f.id} style={styles.row}>
                  <View
                    style={[
                      styles.dot,
                      { backgroundColor: resourceColors[f.resource] },
                    ]}
                  />
                  <Text style={[styles.bold, { flex: 1 }]} numberOfLines={1}>
                    {f.name}{" "}
                    <Text style={styles.small}>
                      {t("Sv {l}", { l: f.level })}
                    </Text>
                  </Text>
                  <Text style={styles.small} numberOfLines={1}>
                    {withMoney(
                      t("{o} · {w} işçi · maaş %{p}", {
                        o: f.owner ?? t("Devlet"),
                        w: f.workers,
                        p: f.wage_pct,
                      }),
                    )}
                  </Text>
                </View>
              ))}
            </Panel>

            {g.war_history.length ? (
              <Panel>
                <PanelTitle>{t("Geçmiş savaşlar")}</PanelTitle>
                {g.war_history.map((w, i) => (
                  <View key={i} style={styles.rowBetween}>
                    <Text style={styles.bold} numberOfLines={1}>
                      {w.kind === "revolution"
                        ? t("Devrim")
                        : `${trName(w.attacker ?? "—")} → ${trName(w.defender ?? "—")}`}
                    </Text>
                    <Text style={styles.small}>
                      {w.winner === "attacker"
                        ? t("saldıran kazandı")
                        : w.winner === "defender"
                          ? t("savunan kazandı")
                          : "—"}{" "}
                      · {timeAgo(w.at, now)}
                    </Text>
                  </View>
                ))}
              </Panel>
            ) : null}
          </View>
        </View>
      )}
    </Screen>
  );
}

function indexColor(v: number) {
  return v >= 8 ? colors.friend : v >= 5 ? colors.gold : colors.enemy;
}

function timeAgo(at: string, now: number) {
  const m = Math.max(1, Math.round((now - new Date(at).getTime()) / 60000));
  if (m < 60) return t("{m} dk önce", { m });
  const h = Math.round(m / 60);
  if (h < 48) return t("{h} sa önce", { h });
  return t("{d} gün önce", { d: Math.round(h / 24) });
}

function WarBar({
  a,
  d,
  aName,
  dName,
}: {
  a: number;
  d: number;
  aName: string;
  dName: string;
}) {
  const total = Math.max(1, Number(a) + Number(d));
  return (
    <View style={{ gap: 4 }}>
      <View style={styles.rowBetween}>
        <Text style={[styles.bold, { color: colors.enemy }]}>
          {aName} · {formatAmount(a)}
        </Text>
        <Text style={[styles.bold, { color: colors.friend }]}>
          {formatAmount(d)} · {dName}
        </Text>
      </View>
      <View style={styles.warTrack}>
        <View
          style={{ flex: Number(a) / total, backgroundColor: colors.enemy }}
        />
        <View
          style={{ flex: Number(d) / total, backgroundColor: colors.friend }}
        />
      </View>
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
        {value}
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
  title: { color: colors.text, fontSize: 20, fontWeight: "900", flexShrink: 1 },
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
  row: { minHeight: 40, flexDirection: "row", alignItems: "center", gap: 8 },
  dot: { width: 12, height: 12, borderRadius: 6 },
  chips: { flexDirection: "row", flexWrap: "wrap", gap: 6 },
  chip: {
    minHeight: 36,
    justifyContent: "center",
    paddingHorizontal: 10,
    borderRadius: 8,
    borderWidth: 1,
    backgroundColor: colors.panelAlt,
  },
  chipText: { color: colors.text, fontSize: 12, fontWeight: "700" },
  badge: {
    minWidth: 30,
    height: 30,
    borderRadius: 15,
    alignItems: "center",
    justifyContent: "center",
  },
  badgeText: { color: "#110E24", fontWeight: "900", fontSize: 14 },
  warTrack: {
    height: 10,
    borderRadius: 5,
    overflow: "hidden",
    flexDirection: "row",
    backgroundColor: colors.panelAlt,
  },
});
