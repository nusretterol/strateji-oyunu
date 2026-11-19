import { withMoney } from "@/components/Money";
import { router, useFocusEffect } from "expo-router";
import { useCallback, useEffect, useState } from "react";
import {
  ActivityIndicator,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
} from "react-native";

import { Screen } from "@/components/Screen";
import { SelectField } from "@/components/SelectField";
import { Toast, type ToastMsg } from "@/components/Toast";
import {
  GameButton,
  Loading,
  Panel,
  PanelTitle,
  ProgressBar,
} from "@/components/ui";
import { DiplomacyTab } from "@/features/DiplomacyTab";
import {
  GovernmentTab,
  LeaderAppointments,
  type Government,
} from "@/features/GovernmentTab";
import { devColor } from "@/game/devScore";
import { formatGold, formatGoldInt, formatMoney } from "@/game/format";
import { resourceColors } from "@/game/resourceColors";
import { errorText, useGame } from "@/game/GameProvider";
import { resourceNames, type ResourceKey } from "@/game/types";
import { formatDuration, useNow } from "@/game/useNow";
import { t, translateError, translateTitle, trName } from "@/i18n";
import { supabase } from "@/lib/supabase";
import { colors, radius } from "@/theme";

type Law = {
  id: number;
  kind: LawKind;
  title: string;
  status: "voting" | "passed" | "rejected" | "failed";
  note: string | null;
  yes: number;
  no: number;
  ends_at: string;
  proposer: string | null;
  my_vote: boolean | null;
};
type LawKind =
  | "war"
  | "tax"
  | "build"
  | "develop"
  | "transfer"
  | "impeach"
  | "gov_form"
  | "rename"
  | "capital"
  | "early_election"
  | "parliament_size"
  | "market_tax"
  | "borders"
  | "travel_fee"
  | "independence"
  | "autonomy"
  | "autonomy_add"
  | "explore";
type GovForm = "presidential" | "parliamentary" | "dictatorship";
type MyRegion = {
  id: number;
  name: string;
  dev_score: number;
  health: number;
  education: number;
  military: number;
  development: number;
  resources: Record<string, number>;
};
type Election = {
  id: number;
  kind: "parliament" | "president";
  ends_at: string;
  my_vote: string | null;
  i_am_candidate: boolean;
  turnout: number;
  eligible?: number;
  tally?: Record<string, number>;
  candidates: {
    id: string;
    nickname: string;
    level: number;
    party: string | null;
  }[];
};
type Party = {
  id: number;
  name: string;
  color: string;
  description: string | null;
  leader: string | null;
  members: number;
  seats: number;
};
type Politics = {
  residence: { id: number; name: string } | null;
  location: { id: number; name: string; state: string | null } | null;
  residence_next: string | null;
  state: {
    id: number;
    name: string;
    color: string;
    tax_pct: number;
    president: string | null;
    is_president: boolean;
    capital: string | null;
    regions: number;
    citizens: number;
    budget: Record<string, number>;
    market_tax_pct: number;
    borders_open: boolean;
    travel_fee: number;
    parliament_seats: number;
    capital_id: number | null;
    capital_move_at: string | null;
  } | null;
  can_legislate: boolean;
  seats_total: number;
  parliament: {
    party: string;
    color: string;
    deputies: string[];
    seats: number;
  }[];
  parties: Party[];
  my_party: {
    id: number;
    name: string;
    is_leader: boolean;
    members: {
      nickname: string;
      level: number;
      leader: boolean;
      deputy: boolean;
    }[];
  } | null;
  party_create_gold: number;
  elections: Election[];
  last_results: {
    kind: Election["kind"];
    finished_at: string;
    result:
      | {
          party?: string;
          candidate?: string;
          votes: number;
          seats?: number;
          winner?: boolean;
        }[]
      | null;
  }[];
  laws: Law[];
  my_regions: MyRegion[];
  war_targets: { id: number; name: string; state: string | null }[];
  costs: {
    war_gold: number;
    build_gold: number;
    build_ore: number;
    develop_gold: number;
  };
};

type Tab = "devlet" | "hukumet" | "secim" | "parti" | "diplomasi";
const tabLabels: Record<Tab, string> = {
  devlet: "Devlet ve kanunlar",
  hukumet: "Hükümet",
  secim: "Seçimler",
  parti: "Partiler",
  diplomasi: "Diplomasi",
};
const lawKinds: { key: LawKind; label: string }[] = [
  { key: "war", label: "Savaş ilanı" },
  { key: "tax", label: "Vergi" },
  { key: "build", label: "Bina" },
  { key: "develop", label: "Kaynak araştırması" },
  { key: "explore", label: "Kaynak yenileme (tükenen kaynağı doldur)" },
  { key: "transfer", label: "Bütçe aktarımı" },
  { key: "impeach", label: "Gensoru (başkanı görevden al)" },
  { key: "gov_form", label: "Yönetim biçimi" },
  { key: "market_tax", label: "Pazar satış vergisi" },
  { key: "borders", label: "Sınırlar (aç/kapa)" },
  { key: "travel_fee", label: "Seyahat ücreti" },
  { key: "capital", label: "Başkenti taşı" },
  { key: "rename", label: "Devletin adını değiştir" },
  { key: "parliament_size", label: "Meclis büyüklüğü" },
  { key: "early_election", label: "Erken meclis seçimi" },
  { key: "independence", label: "Bir ile bağımsızlık ver" },
  { key: "autonomy", label: "Özerklik ver / kaldır" },
  { key: "autonomy_add", label: "Özerkliğe il ekle" },
];
const govForms: { key: GovForm; label: string; desc: string }[] = [
  {
    key: "presidential",
    label: "Başkanlık sistemi",
    desc: "Başkan seçimle gelir; meclis kanun yapar ve gensoruyla başkanı düşürebilir.",
  },
  {
    key: "parliamentary",
    label: "Parlamenter sistem",
    desc: "Başkanlık seçimi yapılmaz; meclisteki en büyük partinin genel başkanı devletin başına geçer.",
  },
  {
    key: "dictatorship",
    label: "Diktatörlük",
    desc: "Seçim yapılmaz; kanunu yalnız lider önerir ve hemen yürürlüğe girer. Lider ancak devrimle devrilir.",
  },
];
const indexNames: Record<string, string> = {
  health: "Sağlık",
  education: "Eğitim",
  military: "Askeri",
  development: "Kalkınma",
};
const budgetNames: Record<string, string> = { money: "Para", ...resourceNames };
const partyColors = [
  "#2EE6A6",
  "#FFC83D",
  "#4DB8FF",
  "#FF5A6E",
  "#A98BFF",
  "#FF8FD0",
  "#E0915A",
];

export default function Siyaset() {
  const { player, refresh } = useGame();
  const now = useNow();
  const [tab, setTab] = useState<Tab>("devlet");
  const [data, setData] = useState<Politics | null>(null);
  const [gov, setGov] = useState<Government | null>(null);
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);

  const [failed, setFailed] = useState(false);
  const load = useCallback(async () => {
    const [{ data: d, error }, g] = await Promise.all([
      supabase.rpc("politics_overview"),
      supabase.rpc("government_overview"),
    ]);
    if (g.data) setGov(g.data as Government);
    setFailed(!!error);
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: "error" });
      return;
    }
    setData(d as Politics);
  }, []);

  useFocusEffect(
    useCallback(() => {
      load();
    }, [load]),
  );

  const run = useCallback(
    async (
      fn: string,
      args: Record<string, unknown>,
      ok: (d: unknown) => string,
    ) => {
      setBusy(true);
      const { data: d, error } = await supabase.rpc(fn, args);
      setBusy(false);
      if (error) {
        setToast({ id: Date.now(), text: errorText(error), tone: "error" });
        return false;
      }
      setToast({ id: Date.now(), text: ok(d), tone: "reward" });
      await Promise.all([load(), refresh()]);
      return true;
    },
    [load, refresh],
  );

  if (!player) return null;
  const openVotes = data
    ? data.laws.filter(
        (l) =>
          l.status === "voting" && data.can_legislate && l.my_vote === null,
      ).length
    : 0;
  const openElections = data
    ? data.elections.filter((e) => e.my_vote === null).length
    : 0;

  return (
    <View style={{ flex: 1 }}>
      <Screen
        section="siyaset"
        title={t("Siyaset")}
        subtitle={
          data?.state
            ? t("{s} · Başkan {p}", {
                s: trName(data.state.name),
                p: data.state.president ?? t("yok"),
              })
            : t("Devletsiz bölge")
        }
      >
        <ScrollView
          horizontal
          showsHorizontalScrollIndicator={false}
          style={{ flexGrow: 0 }}
          contentContainerStyle={styles.tabs}
        >
          {(["devlet", "hukumet", "secim", "parti", "diplomasi"] as const).map(
            (tb) => {
              const badge =
                tb === "devlet"
                  ? openVotes
                  : tb === "secim"
                    ? openElections
                    : 0;
              return (
                <Pressable
                  key={tb}
                  accessibilityRole="tab"
                  accessibilityState={{ selected: tab === tb }}
                  onPress={() => setTab(tb)}
                  style={[styles.tab, tab === tb && styles.tabActive]}
                >
                  <Text
                    style={[
                      styles.tabText,
                      tab === tb && { color: colors.gold },
                    ]}
                  >
                    {t(tabLabels[tb])}
                    {badge > 0 ? ` · ${badge}` : ""}
                  </Text>
                </Pressable>
              );
            },
          )}
        </ScrollView>

        {!data ? (
          <Loading failed={failed} onRetry={load} color={colors.gold} />
        ) : !data.state ? (
          <Panel>
            <Text style={styles.bold}>
              {t("İkamet ettiğin il bir devlete bağlı değil.")}
            </Text>
            <Text style={styles.muted}>
              {t(
                "Siyasete katılmak için bir devletin iline taşınıp orada ikamet etmelisin (Harita).",
              )}
            </Text>
          </Panel>
        ) : tab === "devlet" ? (
          <StateTab
            data={data}
            powers={gov?.my_powers ?? []}
            gov={gov}
            busy={busy}
            now={now}
            run={run}
          />
        ) : tab === "hukumet" ? (
          <GovernmentTab
            gov={gov}
            busy={busy}
            run={run}
            money={Number(player.money)}
            gold={Number(player.gold)}
          />
        ) : tab === "secim" ? (
          <ElectionTab data={data} busy={busy} now={now} run={run} />
        ) : tab === "diplomasi" ? (
          <View style={{ gap: 10 }}>
            {gov?.is_leader ? (
              <LeaderAppointments gov={gov} busy={busy} run={run} />
            ) : null}
            <DiplomacyTab busy={busy} now={now} run={run} />
          </View>
        ) : (
          <PartyTab data={data} busy={busy} run={run} gold={player.gold} />
        )}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

type Run = (
  fn: string,
  args: Record<string, unknown>,
  ok: (d: unknown) => string,
) => Promise<boolean>;

function StateTab({
  data,
  powers,
  gov,
  busy,
  now,
  run,
}: {
  data: Politics;
  powers: string[];
  gov: Government | null;
  busy: boolean;
  now: number;
  run: Run;
}) {
  const st = data.state!;
  const budget = Object.entries(st.budget).filter(([, v]) => Number(v) > 0);
  return (
    <View style={styles.cols}>
      <View style={{ width: 250, gap: 10 }}>
        <Panel style={{ borderLeftWidth: 4, borderLeftColor: st.color }}>
          <Text style={styles.title}>{trName(st.name)}</Text>
          <Text style={styles.muted}>
            {t("Başkan {p}", { p: st.president ?? t("yok") })}
            {st.is_president ? ` (${t("sen")})` : ""}
          </Text>
          <Text style={styles.small}>
            {t("Başkent {c} · {r} il · {n} vatandaş · Vergi %{x}", {
              c: st.capital ?? "—",
              r: st.regions,
              n: st.citizens,
              x: st.tax_pct,
            })}
          </Text>
          <Text style={styles.small}>
            {withMoney(
              t("Pazar vergisi %{m} · Sınırlar {b} · Seyahat ücreti {f}", {
                m: st.market_tax_pct,
                b: st.borders_open ? t("açık") : t("kapalı"),
                f: formatMoney(st.travel_fee),
              }),
            )}
          </Text>
          <Pressable
            accessibilityRole="link"
            onPress={() =>
              router.navigate({
                pathname: "/devlet/[id]",
                params: { id: String(st.id) },
              })
            }
            style={{ minHeight: 44, justifyContent: "center" }}
          >
            <Text
              style={{ color: colors.gold, fontWeight: "800", fontSize: 12 }}
            >
              {t("Devlet sayfası ›")}
            </Text>
          </Pressable>
          <Text style={styles.small}>{t("BÜTÇE")}</Text>
          {budget.length === 0 ? (
            <Text style={styles.small}>{t("Bütçe boş")}</Text>
          ) : null}
          {budget.map(([k, v]) => (
            <View key={k} style={styles.rowBetween}>
              <Text style={styles.muted}>{t(budgetNames[k] ?? k)}</Text>
              <Text style={styles.bold}>{formatGold(v)}</Text>
            </View>
          ))}
          <Text style={styles.small}>
            {t("Bütçe vergiden ve devlet fabrikalarından dolar.")}
          </Text>
        </Panel>

        <Panel>
          <PanelTitle>
            {t("Meclis · {n} sandalye", { n: data.seats_total })}
          </PanelTitle>
          {data.parliament.length === 0 ? (
            <Text style={styles.small}>
              {t("Meclis boş. İlk meclis seçimini bekle.")}
            </Text>
          ) : null}
          <View style={styles.seatBar}>
            {data.parliament.map((p) => (
              <View
                key={p.party}
                style={{ flex: p.seats, backgroundColor: p.color }}
              />
            ))}
          </View>
          {data.parliament.map((p) => (
            <Text key={p.party} style={styles.small} numberOfLines={2}>
              <Text style={{ color: p.color, fontWeight: "800" }}>
                {p.party === "Bağımsız" ? t("Bağımsız") : p.party}
              </Text>{" "}
              · {p.seats} · {p.deputies.join(", ")}
            </Text>
          ))}
        </Panel>

        <Panel>
          <PanelTitle>{t("İkamet")}</PanelTitle>
          <Text style={styles.muted}>
            {t("İkamet: {r}", { r: data.residence?.name ?? "—" })}
          </Text>
          <Text style={styles.small}>
            {t(
              'Oy ve parti hakkın ikamet ettiğin ilin devletinde. Taşınmak için Harita\'da bir ile git ve "Burada ikamet et" de.',
            )}
          </Text>
        </Panel>
      </View>

      <View style={{ flex: 1, gap: 10 }}>
        {data.can_legislate ||
        powers.some((p) => lawKinds.some((k) => k.key === p)) ? (
          <ProposeLaw
            data={data}
            gov={gov}
            powers={data.can_legislate ? null : powers}
            busy={busy}
            run={run}
          />
        ) : null}
        <Panel>
          <PanelTitle>{t("Kanunlar")}</PanelTitle>
          {!data.can_legislate ? (
            <Text style={styles.small}>
              {t(
                "Kanunları milletvekilleri ve başkan önerir ve oylar. Meclise girmek için partiye katıl, seçimi kazan.",
              )}
            </Text>
          ) : null}
          {data.laws.length === 0 ? (
            <Text style={styles.small}>{t("Henüz kanun yok.")}</Text>
          ) : null}
          {data.laws.map((l) => (
            <LawCard
              key={l.id}
              law={l}
              canVote={data.can_legislate}
              busy={busy}
              now={now}
              run={run}
            />
          ))}
        </Panel>
      </View>
    </View>
  );
}

const statusText: Record<Law["status"], { label: string; color: string }> = {
  voting: { label: "Oylamada", color: colors.gold },
  passed: { label: "Kabul edildi", color: colors.friend },
  rejected: { label: "Reddedildi", color: colors.enemy },
  failed: { label: "Uygulanamadı", color: colors.enemy },
};

function LawCard({
  law,
  canVote,
  busy,
  now,
  run,
}: {
  law: Law;
  canVote: boolean;
  busy: boolean;
  now: number;
  run: Run;
}) {
  const st = statusText[law.status];
  const voteDone = (s: unknown) =>
    s === "passed"
      ? t("Kanun kabul edildi")
      : s === "rejected"
        ? t("Kanun reddedildi")
        : t("Oyun kaydedildi");
  return (
    <View style={styles.law}>
      <View style={styles.rowBetween}>
        <Text style={[styles.bold, { flex: 1 }]} numberOfLines={2}>
          {translateTitle(law.title)}
        </Text>
        <Text style={{ color: st.color, fontWeight: "800", fontSize: 12 }}>
          {t(st.label)}
        </Text>
      </View>
      <Text style={styles.small}>
        {t("{p} önerdi · Evet {y} · Hayır {n}", {
          p: law.proposer ?? "—",
          y: law.yes,
          n: law.no,
        })}
        {law.status === "voting"
          ? ` · ${formatDuration(new Date(law.ends_at).getTime() - now)}`
          : ""}
      </Text>
      {law.note ? (
        <Text style={[styles.small, { color: colors.enemy }]}>
          {translateError(law.note)}
        </Text>
      ) : null}
      {law.status === "voting" && canVote ? (
        law.my_vote === null ? (
          <View style={{ flexDirection: "row", gap: 6 }}>
            <GameButton
              style={{ flex: 1 }}
              label={t("Evet")}
              onPress={() =>
                run("vote_law", { p_law: law.id, p_yes: true }, voteDone)
              }
              disabled={busy}
            />
            <GameButton
              style={{ flex: 1 }}
              tone="enemy"
              label={t("Hayır")}
              onPress={() =>
                run("vote_law", { p_law: law.id, p_yes: false }, voteDone)
              }
              disabled={busy}
            />
          </View>
        ) : (
          <Text style={styles.small}>
            {t("Oyun:")} {law.my_vote ? t("Evet") : t("Hayır")}
          </Text>
        )
      ) : null}
    </View>
  );
}

function Chip({
  label,
  active,
  color = colors.gold,
  onPress,
}: {
  label: string;
  active: boolean;
  color?: string;
  onPress: () => void;
}) {
  return (
    <Pressable
      accessibilityRole="radio"
      accessibilityState={{ selected: active }}
      onPress={onPress}
      style={[
        styles.chip,
        active && { borderColor: color, backgroundColor: colors.panelAlt },
      ]}
    >
      <Text
        style={[styles.chipText, { color: active ? color : colors.muted }]}
        numberOfLines={1}
      >
        {label}
      </Text>
    </Pressable>
  );
}

// powers: milletvekili/lider değilse bakan ya da valinin önerebildiği türler (null = hepsi)
function ProposeLaw({
  data,
  gov,
  powers,
  busy,
  run,
}: {
  data: Politics;
  gov: Government | null;
  powers: string[] | null;
  busy: boolean;
  run: Run;
}) {
  const { config } = useGame();
  const kinds = powers
    ? lawKinds.filter((k) => powers.includes(k.key))
    : lawKinds;
  const [kind, setKind] = useState<LawKind>(kinds[0]?.key ?? "tax");
  const [region, setRegion] = useState<number | null>(null);
  const [pct, setPct] = useState(data.state?.tax_pct ?? 10);
  const [index, setIndex] = useState<
    "health" | "education" | "military" | "development"
  >("health");
  const [resource, setResource] = useState<ResourceKey>("gold");
  const [target, setTarget] = useState<"region" | "state">("region");
  const [toState, setToState] = useState<number | null>(null);
  const [states, setStates] = useState<{ id: number; name: string }[]>([]);
  useEffect(() => {
    if (kind !== "transfer" || target !== "state" || states.length) return;
    supabase.rpc("state_market_overview").then(({ data: d }) => {
      const list = (d as { states?: { id: number; name: string }[] } | null)
        ?.states;
      if (list) setStates(list);
    });
  }, [kind, target, states.length]);
  const [item, setItem] = useState("gold");
  const [amount, setAmount] = useState(10);
  const [form, setForm] = useState<GovForm>("parliamentary");
  const [newName, setNewName] = useState("");
  const [mtax, setMtax] = useState(data.state?.market_tax_pct ?? 0);
  const [open, setOpen] = useState(!(data.state?.borders_open ?? true));
  const [fee, setFee] = useState(data.state?.travel_fee ?? 0);
  const [seats, setSeats] = useState(data.state?.parliament_seats ?? 15);
  const [autoOn, setAutoOn] = useState(true);
  const [center, setCenter] = useState<number | null>(null);
  const govRegions = gov?.regions ?? [];
  const centers = govRegions.filter((r) => r.is_center);

  const regionList =
    kind === "war"
      ? data.war_targets.map((w) => ({
          id: w.id,
          name: `${w.name} · ${w.state ? trName(w.state) : t("devletsiz")}`,
          score: 0,
        }))
      : data.my_regions.map((r) => ({
          id: r.id,
          name: r.name,
          score: r.dev_score,
        }));
  const sel = data.my_regions.find((r) => r.id === region);
  const nextLevel = sel ? Number(sel[index]) + 1 : 0;
  const nextRes = sel ? (sel.resources?.[resource] ?? 0) + 1 : 0;

  let cost = "";
  if (kind === "war")
    cost = t("Bütçeden {g} altın", { g: data.costs.war_gold });
  if (kind === "build" && sel)
    cost =
      t("Bütçeden {g} altın + {o} cevher", {
        g: formatGoldInt(data.costs.build_gold * nextLevel),
        o: formatGoldInt(data.costs.build_ore * nextLevel),
      }) + ` · ${t(indexNames[index])} ${nextLevel - 1} → ${nextLevel}`;
  if (kind === "develop" && sel)
    cost =
      t("Bütçeden {g} altın", {
        g: formatGoldInt(data.costs.develop_gold * nextRes),
      }) + ` · ${resourceNames[resource]} ${nextRes - 1} → ${nextRes}`;

  function submit() {
    const params: Record<string, unknown> =
      kind === "tax"
        ? { pct }
        : kind === "war"
          ? { region_id: region }
          : kind === "build"
            ? { region_id: region, index }
            : kind === "develop"
              ? { region_id: region, resource }
              : kind === "impeach" || kind === "early_election"
                ? {}
                : kind === "gov_form"
                  ? { form }
                  : kind === "rename"
                    ? { name: newName.trim() }
                    : kind === "capital" || kind === "independence"
                      ? { region_id: region }
                      : kind === "autonomy"
                        ? { region_id: region, on: autoOn }
                        : kind === "autonomy_add"
                          ? { region_id: region, center_id: center }
                          : kind === "parliament_size"
                            ? { seats }
                            : kind === "market_tax"
                              ? { pct: mtax }
                              : kind === "borders"
                                ? { open }
                                : kind === "travel_fee"
                                  ? { fee }
                                  : kind === "explore"
                                    ? { region_id: region, resource }
                                    : target === "state"
                                      ? {
                                          target,
                                          state_id: toState,
                                          item,
                                          amount,
                                        }
                                      : {
                                          target,
                                          region_id: region,
                                          item,
                                          amount,
                                        };
    run("propose_law", { p_kind: kind, p_params: params }, () =>
      powers
        ? t("Görev yetkinle kanun hemen sonuçlandı")
        : t("Kanun önerildi, oylamada"),
    );
  }

  return (
    <Panel>
      <PanelTitle>{t("Kanun öner")}</PanelTitle>
      <SelectField
        label={t("Kanun türü")}
        value={kind}
        options={kinds.map((k) => ({
          key: k.key,
          label: t(k.label),
          color: k.key === "war" ? colors.enemy : undefined,
        }))}
        onChange={(k) => {
          setKind(k);
          setRegion(null);
        }}
      />

      {kind === "tax" ? (
        <SelectField
          label={t("Çalışma vergisi")}
          value={pct}
          options={[0, 5, 10, 15, 20, 25, 30, 40, 50].map((v) => ({
            key: v,
            label: `%${v}`,
            sub: v === data.state?.tax_pct ? t("şu anki") : undefined,
          }))}
          onChange={setPct}
        />
      ) : null}

      {kind === "war" ||
      kind === "build" ||
      kind === "develop" ||
      kind === "explore" ||
      (kind === "transfer" && target === "region") ? (
        regionList.length === 0 ? (
          <Text style={styles.small}>
            {kind === "war"
              ? t("Saldırılabilecek komşu il yok (başka devlet olmalı).")
              : t("İl yok.")}
          </Text>
        ) : (
          <SelectField
            label={kind === "war" ? t("Hedef il") : t("İl")}
            value={region}
            placeholder={t("İl seç")}
            searchable
            accent={kind === "war" ? colors.enemy : colors.gold}
            options={regionList.map((r) => ({
              key: r.id,
              label: r.name,
              sub: kind === "war" ? undefined : t("Puan {s}", { s: r.score }),
              color: kind === "war" ? colors.enemy : devColor(r.score),
            }))}
            onChange={setRegion}
          />
        )
      ) : null}

      {kind === "build" ? (
        <SelectField
          label={t("Bina")}
          value={index}
          options={(
            ["health", "education", "military", "development"] as const
          ).map((k) => ({
            key: k,
            label: t(indexNames[k]),
            sub: sel ? t("Seviye {l}", { l: sel[k] }) : undefined,
          }))}
          onChange={setIndex}
        />
      ) : null}

      {kind === "explore" ? (
        <>
          <SelectField
            label={t("Kaynak")}
            value={resource}
            options={(
              [
                "gold",
                "oil",
                "ore",
                "coal",
                "gas",
                "uranium",
                "diamonds",
              ] as const
            )
              .filter((k) => !sel || (sel.resources?.[k] ?? 0) > 0)
              .map((k) => ({
                key: k,
                label: resourceNames[k],
                sub: sel
                  ? t("Endeks {l}", { l: sel.resources?.[k] ?? 0 })
                  : undefined,
                color: resourceColors[k],
              }))}
            onChange={setResource}
          />
          <Text style={styles.small}>
            {t(
              "İldeki kaynak rezervini hemen en üst seviyeye doldurur (normalde her gün kendiliğinden dolar).",
            )}
            {sel
              ? ` ${t("Bedel: {g} altın (önce il bütçesinden).", { g: (config.explore_gold_per_idx ?? 20) * (sel.resources?.[resource] ?? 0) })}`
              : ""}
          </Text>
        </>
      ) : null}

      {kind === "develop" ? (
        <SelectField
          label={t("Kaynak")}
          value={resource}
          options={(
            [
              "gold",
              "oil",
              "ore",
              "coal",
              "gas",
              "uranium",
              "diamonds",
            ] as const
          ).map((k) => ({
            key: k,
            label: resourceNames[k],
            sub: sel
              ? t("Seviye {l}", { l: sel.resources?.[k] ?? 0 })
              : undefined,
            color: resourceColors[k],
          }))}
          onChange={setResource}
        />
      ) : null}

      {kind === "transfer" ? (
        <>
          <View style={styles.chips}>
            <Chip
              label={t("Kendi ilimize")}
              active={target === "region"}
              onPress={() => setTarget("region")}
            />
            <Chip
              label={t("Başka devlete")}
              active={target === "state"}
              onPress={() => setTarget("state")}
            />
          </View>
          {target === "state" ? (
            <SelectField
              label={t("Devlet")}
              value={toState}
              placeholder={t("Devlet seç")}
              options={states.map((s) => ({
                key: s.id,
                label: trName(s.name),
              }))}
              onChange={setToState}
            />
          ) : null}
          <Text style={styles.small}>
            {t(
              "Bütçe oyunculara aktarılamaz; yalnız kendi illerimizin bütçesine ya da başka bir devlete gönderilir.",
            )}
          </Text>
          <SelectField
            label={t("Aktarılacak")}
            value={item}
            options={[
              "gold",
              "money",
              "oil",
              "ore",
              "coal",
              "gas",
              "uranium",
              "diamonds",
            ].map((k) => ({
              key: k,
              label: t(budgetNames[k]),
              sub: formatGoldInt(Number(data.state?.budget?.[k] ?? 0)),
            }))}
            onChange={(k) => {
              setItem(k);
              setAmount(k === "gold" ? 10 : 1000);
            }}
          />
          <View style={styles.chips}>
            {(item === "gold"
              ? [1, 5, 10, 50, 100]
              : [100, 1000, 10000, 100000]
            ).map((v) => (
              <Chip
                key={v}
                label={formatGold(v)}
                active={amount === v}
                onPress={() => setAmount(v)}
              />
            ))}
          </View>
        </>
      ) : null}

      {kind === "capital" || kind === "independence" ? (
        <SelectField
          label={t("İl")}
          value={region}
          placeholder={t("İl seç")}
          searchable
          options={data.my_regions
            .filter((r) => r.id !== data.state?.capital_id)
            .map((r) => ({
              key: r.id,
              label: r.name,
              sub: t("Puan {s}", { s: r.dev_score }),
              color: devColor(r.dev_score),
            }))}
          onChange={setRegion}
        />
      ) : null}
      {kind === "capital" ? (
        <Text style={styles.small}>
          {t("Başkent 5 günde bir taşınabilir.")}
          {data.state?.capital_move_at &&
          new Date(data.state.capital_move_at).getTime() > Date.now()
            ? ` ${t("Sonraki taşıma: {d}", { d: new Date(data.state.capital_move_at).toLocaleDateString() })}`
            : ""}
        </Text>
      ) : null}
      {kind === "independence" ? (
        <Text style={styles.small}>
          {t(
            "İl devletten ayrılır ve devletsiz olur; orada ikamet edenler vatandaşlığını kaybeder. Başkente verilemez.",
          )}
        </Text>
      ) : null}
      {kind === "rename" ? (
        <TextInput
          accessibilityLabel={t("Yeni devlet adı")}
          value={newName}
          onChangeText={setNewName}
          placeholder={t("Yeni devlet adı (3-22 karakter)")}
          placeholderTextColor={colors.faint}
          maxLength={22}
          style={styles.input}
        />
      ) : null}
      {kind === "parliament_size" ? (
        <View style={styles.chips}>
          {[15, 30, 60, 80, 100, 150].map((v) => (
            <Chip
              key={v}
              label={t("{n} sandalye", { n: v })}
              active={seats === v}
              onPress={() => setSeats(v)}
            />
          ))}
        </View>
      ) : null}
      {kind === "market_tax" ? (
        <>
          <View style={styles.chips}>
            {[0, 5, 10, 15, 20, 30, 50].map((v) => (
              <Chip
                key={v}
                label={`%${v}`}
                active={mtax === v}
                onPress={() => setMtax(v)}
              />
            ))}
          </View>
          <Text style={styles.small}>
            {t(
              "Vatandaşların pazar satışlarından alınır, devlet bütçesine gider. Şu an %{x}.",
              { x: data.state?.market_tax_pct ?? 0 },
            )}
          </Text>
        </>
      ) : null}
      {kind === "borders" ? (
        <>
          <View style={styles.chips}>
            <Chip
              label={t("Açık")}
              active={open}
              color={colors.friend}
              onPress={() => setOpen(true)}
            />
            <Chip
              label={t("Kapalı")}
              active={!open}
              color={colors.enemy}
              onPress={() => setOpen(false)}
            />
          </View>
          <Text style={styles.small}>
            {t(
              "Sınırlar kapalıyken yalnız vatandaşlar devletin illerine gidebilir.",
            )}
          </Text>
        </>
      ) : null}
      {kind === "travel_fee" ? (
        <>
          <View style={styles.chips}>
            {[0, 500, 1000, 5000, 10000, 50000].map((v) => (
              <Chip
                key={v}
                label={formatGold(v)}
                active={fee === v}
                onPress={() => setFee(v)}
              />
            ))}
          </View>
          <Text style={styles.small}>
            {t(
              "Vatandaş olmayanlar devletin bir iline giderken bu ücreti devlet bütçesine öder.",
            )}
          </Text>
        </>
      ) : null}
      {kind === "early_election" ? (
        <Text style={styles.small}>
          {t("Hemen yeni bir meclis seçimi açılır.")}
        </Text>
      ) : null}
      {kind === "autonomy" ? (
        <>
          <View style={styles.chips}>
            <Chip
              label={t("Özerklik ver")}
              active={autoOn}
              onPress={() => setAutoOn(true)}
            />
            <Chip
              label={t("Özerkliği kaldır")}
              active={!autoOn}
              color={colors.enemy}
              onPress={() => setAutoOn(false)}
            />
          </View>
          <SelectField
            label={t("İl")}
            value={region}
            placeholder={t("İl seç")}
            searchable
            options={govRegions
              .filter((r) =>
                autoOn
                  ? !r.autonomy && r.id !== data.state?.capital_id
                  : !!r.autonomy,
              )
              .map((r) => ({
                key: r.id,
                label: r.name,
                sub: r.autonomy
                  ? t("Özerklik: {a}", { a: r.autonomy })
                  : undefined,
              }))}
            onChange={setRegion}
          />
          <Text style={styles.small}>
            {t(
              "Özerk ilin bütçesi özerklik bütçesidir; valisi özerkliğin tüm illerinde bina ve araştırma kanunlarını oylamasız geçirir ve her il için maaş alır. Merkez kaldırılırsa özerklik dağılır.",
            )}
          </Text>
        </>
      ) : null}
      {kind === "autonomy_add" ? (
        centers.length === 0 ? (
          <Text style={styles.small}>
            {t("Önce bir ile özerklik verilmeli.")}
          </Text>
        ) : (
          <>
            <SelectField
              label={t("Özerklik")}
              value={center}
              placeholder={t("Özerklik seç")}
              options={centers.map((r) => ({ key: r.id, label: r.name }))}
              onChange={setCenter}
            />
            <SelectField
              label={t("Eklenecek il")}
              value={region}
              placeholder={t("İl seç")}
              searchable
              options={govRegions
                .filter((r) => !r.autonomy && r.id !== data.state?.capital_id)
                .map((r) => ({ key: r.id, label: r.name }))}
              onChange={setRegion}
            />
            <Text style={styles.small}>
              {t(
                "İl özerkliğe komşu ya da merkezine 500 km'den yakın olmalı. Bir özerklik en fazla 5 ilden oluşur.",
              )}
            </Text>
          </>
        )
      ) : null}

      {kind === "impeach" ? (
        <Text style={styles.muted}>
          {t(
            "Başkanlık sisteminde başkanı görevden alır. Oy hakkı olanların üçte ikisi evet derse geçer ve hemen yeni başkanlık seçimi açılır.",
          )}
        </Text>
      ) : null}
      {kind === "gov_form" ? (
        <>
          <SelectField
            label={t("Yeni yönetim biçimi")}
            value={form}
            options={govForms.map((g) => ({ key: g.key, label: t(g.label) }))}
            onChange={setForm}
          />
          <Text style={styles.muted}>
            {t(govForms.find((g) => g.key === form)?.desc ?? "")}
          </Text>
          <Text style={styles.small}>
            {t("Oy hakkı olanların üçte ikisi evet derse geçer.")}
          </Text>
        </>
      ) : null}

      {cost ? <Text style={styles.small}>{cost}</Text> : null}
      <GameButton
        tone="gold"
        label={t("Öner (evet oyunla)")}
        onPress={submit}
        disabled={
          busy ||
          ((kind === "war" ||
            kind === "build" ||
            kind === "develop" ||
            kind === "capital" ||
            kind === "independence" ||
            kind === "autonomy" ||
            kind === "autonomy_add") &&
            !region) ||
          (kind === "autonomy_add" && !center) ||
          (kind === "transfer" && (target === "state" ? !toState : !region)) ||
          (kind === "explore" && !region) ||
          (kind === "rename" && newName.trim().length < 3)
        }
      />
    </Panel>
  );
}

// Seçimde bir parti/adayın canlı oy çubuğu: oy sayısı ve yüzdesi
function VoteBar({
  votes,
  total,
  color,
}: {
  votes: number;
  total: number;
  color: string;
}) {
  const pct = total > 0 ? votes / total : 0;
  return (
    <View style={{ flexDirection: "row", alignItems: "center", gap: 6 }}>
      <View style={{ flex: 1 }}>
        <ProgressBar value={pct} color={color} height={6} />
      </View>
      <Text style={[styles.small, { width: 92, textAlign: "right" }]}>
        {t("{n} oy · %{p}", { n: votes, p: Math.round(pct * 100) })}
      </Text>
    </View>
  );
}

function ElectionTab({
  data,
  busy,
  now,
  run,
}: {
  data: Politics;
  busy: boolean;
  now: number;
  run: Run;
}) {
  return (
    <View style={styles.cols}>
      <View style={{ flex: 1, gap: 10 }}>
        {data.elections.length === 0 ? (
          <Panel>
            <Text style={styles.muted}>
              {t(
                "Şu an açık seçim yok. Sonraki seçim zamanı gelince burada açılır.",
              )}
            </Text>
          </Panel>
        ) : null}
        {data.elections.map((e) => (
          <Panel key={e.id}>
            <PanelTitle
              right={
                <Text style={[styles.bold, { color: colors.gold }]}>
                  {formatDuration(new Date(e.ends_at).getTime() - now)}
                </Text>
              }
            >
              {e.kind === "parliament"
                ? t("Meclis seçimi")
                : t("Başkanlık seçimi")}
            </PanelTitle>
            <Text style={styles.small}>
              {e.eligible
                ? t(
                    "{n} / {m} seçmen oy kullandı (%{p}) · oylar canlı sayılır, kimin kime oy verdiği gizlidir",
                    {
                      n: e.turnout,
                      m: e.eligible,
                      p: Math.round(
                        (e.turnout / Math.max(1, e.eligible)) * 100,
                      ),
                    },
                  )
                : t("{n} oy kullanıldı", { n: e.turnout })}
            </Text>
            {e.kind === "parliament" ? (
              data.parties.length === 0 ? (
                <Text style={styles.small}>
                  {t("Henüz parti yok. Partiler sekmesinden kur.")}
                </Text>
              ) : (
                [...data.parties]
                  .sort(
                    (a, b) =>
                      (e.tally?.[String(b.id)] ?? 0) -
                      (e.tally?.[String(a.id)] ?? 0),
                  )
                  .map((p) => (
                    <View key={p.id} style={styles.voteRow}>
                      <View
                        style={[styles.dot, { backgroundColor: p.color }]}
                      />
                      <View style={{ flex: 1, gap: 3 }}>
                        <Text style={styles.bold} numberOfLines={1}>
                          {p.name}{" "}
                          <Text style={styles.small}>
                            {t("{n} üye", { n: p.members })}
                          </Text>
                        </Text>
                        <VoteBar
                          votes={e.tally?.[String(p.id)] ?? 0}
                          total={e.turnout}
                          color={p.color}
                        />
                      </View>
                      {e.my_vote === null ? (
                        <GameButton
                          label={t("Oy ver")}
                          onPress={() =>
                            run(
                              "vote_election",
                              { p_election: e.id, p_party: p.id },
                              () => t("{p} partisine oy verdin", { p: p.name }),
                            )
                          }
                          disabled={busy}
                        />
                      ) : e.my_vote === String(p.id) ? (
                        <Text
                          style={{ color: colors.friend, fontWeight: "800" }}
                        >
                          Oyun ✓
                        </Text>
                      ) : null}
                    </View>
                  ))
              )
            ) : (
              <>
                {e.candidates.length === 0 ? (
                  <Text style={styles.small}>{t("Henüz aday yok.")}</Text>
                ) : null}
                {[...e.candidates]
                  .sort(
                    (a, b) => (e.tally?.[b.id] ?? 0) - (e.tally?.[a.id] ?? 0),
                  )
                  .map((c) => (
                    <View key={c.id} style={styles.voteRow}>
                      <View style={{ flex: 1, gap: 3 }}>
                        <Text style={styles.bold} numberOfLines={1}>
                          {c.nickname}{" "}
                          <Text style={styles.small}>
                            {t("Sv {l}", { l: c.level })}
                            {c.party ? ` · ${c.party}` : ""}
                          </Text>
                        </Text>
                        <VoteBar
                          votes={e.tally?.[c.id] ?? 0}
                          total={e.turnout}
                          color={colors.gold}
                        />
                      </View>
                      {e.my_vote === null ? (
                        <GameButton
                          label={t("Oy ver")}
                          onPress={() =>
                            run(
                              "vote_election",
                              { p_election: e.id, p_candidate: c.id },
                              () =>
                                t("{c} adayına oy verdin", { c: c.nickname }),
                            )
                          }
                          disabled={busy}
                        />
                      ) : e.my_vote === c.id ? (
                        <Text
                          style={{ color: colors.friend, fontWeight: "800" }}
                        >
                          Oyun ✓
                        </Text>
                      ) : null}
                    </View>
                  ))}
                {!e.i_am_candidate ? (
                  <GameButton
                    tone="gold"
                    label={t("Aday ol")}
                    onPress={() =>
                      run("register_candidate", { p_election: e.id }, () =>
                        t("Adaylığın alındı"),
                      )
                    }
                    disabled={busy}
                  />
                ) : (
                  <Text style={styles.small}>{t("Adaysın.")}</Text>
                )}
              </>
            )}
          </Panel>
        ))}
      </View>
      <Panel style={{ width: 250 }}>
        <PanelTitle>{t("Son sonuçlar")}</PanelTitle>
        {data.last_results.length === 0 ? (
          <Text style={styles.small}>{t("Henüz seçim sonuçlanmadı.")}</Text>
        ) : null}
        {data.last_results.map((r, i) => (
          <View key={i} style={{ gap: 2 }}>
            <Text style={styles.bold}>
              {r.kind === "parliament" ? t("Meclis") : t("Başkanlık")}
            </Text>
            {(r.result ?? []).length === 0 ? (
              <Text style={styles.small}>{t("Oy kullanılmadı.")}</Text>
            ) : null}
            {(r.result ?? []).map((x, j) => (
              <Text key={j} style={styles.small}>
                {x.party ?? x.candidate} · {t("{n} oy", { n: x.votes })}
                {x.seats !== undefined
                  ? ` · ${t("{n} sandalye", { n: x.seats })}`
                  : ""}
                {x.winner ? ` · ${t("kazandı")}` : ""}
              </Text>
            ))}
          </View>
        ))}
      </Panel>
    </View>
  );
}

function PartyTab({
  data,
  busy,
  run,
  gold,
}: {
  data: Politics;
  busy: boolean;
  run: Run;
  gold: number;
}) {
  const [name, setName] = useState("");
  const [desc, setDesc] = useState("");
  const [color, setColor] = useState(partyColors[0]);

  if (data.my_party) {
    const mp = data.my_party;
    return (
      <View style={styles.cols}>
        <Panel style={{ flex: 1 }}>
          <PanelTitle>{mp.name}</PanelTitle>
          {mp.members.map((m) => (
            <Text key={m.nickname} style={styles.muted}>
              {m.nickname} · {t("Sv {l}", { l: m.level })}
              {m.leader ? ` · ${t("başkan")}` : ""}
              {m.deputy ? ` · ${t("milletvekili")}` : ""}
            </Text>
          ))}
          <Text style={styles.small}>
            {t(
              "Meclis seçiminde partin oy alırsa sandalyeler önce başkana, sonra en eski üyelere verilir.",
            )}
          </Text>
          <Pressable
            accessibilityRole="button"
            onPress={() => run("leave_party", {}, () => t("Partiden ayrıldın"))}
            style={{ minHeight: 40, justifyContent: "center" }}
          >
            <Text style={{ color: colors.faint, fontSize: 12 }}>
              {t("Partiden ayrıl")}
            </Text>
          </Pressable>
        </Panel>
        <PartyList parties={data.parties} />
      </View>
    );
  }

  return (
    <View style={styles.cols}>
      <View style={{ flex: 1, gap: 8 }}>
        {data.parties.length === 0 ? (
          <Panel>
            <Text style={styles.muted}>
              {t("Bu devlette henüz parti yok. İlk partiyi sen kur.")}
            </Text>
          </Panel>
        ) : null}
        {data.parties.map((p) => (
          <Panel key={p.id} style={styles.voteRow}>
            <View style={[styles.dot, { backgroundColor: p.color }]} />
            <View style={{ flex: 1 }}>
              <Text style={styles.bold} numberOfLines={1}>
                {p.name}
              </Text>
              <Text style={styles.small} numberOfLines={1}>
                {t("Başkan {l} · {m} üye · {s} sandalye", {
                  l: p.leader ?? "—",
                  m: p.members,
                  s: p.seats,
                })}
                {p.description ? ` · ${p.description}` : ""}
              </Text>
            </View>
            <GameButton
              label={t("Katıl")}
              onPress={() =>
                run("join_party", { p_party: p.id }, () =>
                  t("{p} partisine katıldın", { p: p.name }),
                )
              }
              disabled={busy}
            />
          </Panel>
        ))}
      </View>
      <Panel style={{ width: 260 }}>
        <PanelTitle>{t("Parti kur")}</PanelTitle>
        <TextInput
          accessibilityLabel={t("Parti adı")}
          value={name}
          onChangeText={setName}
          placeholder={t("Parti adı")}
          placeholderTextColor={colors.faint}
          maxLength={30}
          style={styles.input}
        />
        <TextInput
          accessibilityLabel={t("Kısa açıklama")}
          value={desc}
          onChangeText={setDesc}
          placeholder={t("Kısa açıklama (isteğe bağlı)")}
          placeholderTextColor={colors.faint}
          maxLength={140}
          style={styles.input}
        />
        <View style={styles.chips}>
          {partyColors.map((c) => (
            <Pressable
              key={c}
              accessibilityRole="radio"
              accessibilityLabel={t("Renk {c}", { c })}
              accessibilityState={{ selected: color === c }}
              onPress={() => setColor(c)}
              style={[
                styles.swatch,
                { backgroundColor: c },
                color === c && { borderColor: colors.text },
              ]}
            />
          ))}
        </View>
        <GameButton
          tone="gold"
          label={t("Kur · {g} altın", {
            g: formatGoldInt(data.party_create_gold),
          })}
          onPress={async () => {
            if (
              await run(
                "create_party",
                { p_name: name, p_color: color, p_description: desc },
                () => t("{f} kuruldu", { f: name.trim() }),
              )
            ) {
              setName("");
              setDesc("");
            }
          }}
          disabled={
            busy || name.trim().length < 3 || gold < data.party_create_gold
          }
        />
      </Panel>
    </View>
  );
}

function PartyList({ parties }: { parties: Party[] }) {
  return (
    <Panel style={{ width: 260 }}>
      <PanelTitle>{t("Devletteki partiler")}</PanelTitle>
      {parties.map((p) => (
        <Pressable
          key={p.id}
          accessibilityRole="link"
          onPress={() =>
            router.navigate({
              pathname: "/parti/[id]",
              params: { id: String(p.id) },
            })
          }
          style={styles.voteRow}
        >
          <View style={[styles.dot, { backgroundColor: p.color }]} />
          <Text style={[styles.muted, { flex: 1 }]} numberOfLines={1}>
            {p.name}
          </Text>
          <Text style={styles.small}>
            {t("{m} üye · {s} sandalye", { m: p.members, s: p.seats })} ›
          </Text>
        </Pressable>
      ))}
    </Panel>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: "row", gap: 10, alignItems: "flex-start" },
  tabs: { flexDirection: "row", gap: 6 },
  tab: {
    minHeight: 40,
    paddingHorizontal: 14,
    borderRadius: radius.pill,
    borderWidth: 2,
    borderColor: colors.line,
    justifyContent: "center",
  },
  tabActive: { borderColor: colors.gold, backgroundColor: colors.panel },
  tabText: { color: colors.muted, fontWeight: "800", fontSize: 13 },
  title: { color: colors.text, fontSize: 18, fontWeight: "800" },
  bold: { color: colors.text, fontSize: 14, fontWeight: "700" },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  rowBetween: {
    flexDirection: "row",
    justifyContent: "space-between",
    alignItems: "center",
    gap: 6,
  },
  seatBar: {
    height: 12,
    borderRadius: 6,
    overflow: "hidden",
    flexDirection: "row",
    backgroundColor: colors.line,
  },
  law: {
    backgroundColor: colors.panelAlt,
    borderRadius: 12,
    padding: 10,
    gap: 4,
  },
  chips: { flexDirection: "row", flexWrap: "wrap", gap: 6 },
  chip: {
    minHeight: 38,
    paddingHorizontal: 10,
    borderRadius: 10,
    borderWidth: 2,
    borderColor: colors.line,
    justifyContent: "center",
  },
  chipText: { fontSize: 12, fontWeight: "800" },
  input: {
    minHeight: 44,
    borderRadius: 10,
    backgroundColor: colors.bg,
    borderWidth: 1,
    borderColor: colors.line,
    color: colors.text,
    paddingHorizontal: 12,
    fontSize: 14,
  },
  voteRow: {
    flexDirection: "row",
    alignItems: "center",
    gap: 8,
    minHeight: 44,
  },
  dot: { width: 12, height: 12, borderRadius: 6 },
  swatch: {
    width: 34,
    height: 34,
    borderRadius: 17,
    borderWidth: 3,
    borderColor: "transparent",
  },
});
