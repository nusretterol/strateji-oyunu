import { withMoney } from "@/components/Money";
import { useEffect, useState } from "react";
import {
  ActivityIndicator,
  Alert,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
} from "react-native";

import { SelectField } from "@/components/SelectField";
import { GameButton, Panel, PanelTitle } from "@/components/ui";
import { DonateBox } from "@/features/DonateBox";
import {
  formatAmount,
  formatGold,
  formatGoldInt,
  formatMoney,
} from "@/game/format";
import { resourceNames } from "@/game/types";
import { t, trName } from "@/i18n";
import { supabase } from "@/lib/supabase";
import { colors, radius } from "@/theme";

export type Office = "economy" | "foreign" | "governor";
export type Government = {
  state: {
    id: number;
    name: string;
    gov_form: "presidential" | "parliamentary" | "dictatorship";
  } | null;
  is_leader: boolean;
  leader: { nickname: string; salary: number } | null;
  offices_all: {
    office: "economy" | "foreign";
    nickname: string | null;
    salary: number;
  }[];
  regions: {
    id: number;
    name: string;
    development: number;
    governor: string | null;
    salary: number;
    autonomy: string | null;
    is_center: boolean;
  }[];
  my_office: { office: Office; region: string | null; salary: number } | null;
  my_powers: string[];
  my_region_id: number | null;
  budget: Record<string, number> | null;
  top_donors: { nickname: string; item: string; total: number }[];
  my_storage: Record<string, number>;
};

type Run = (
  fn: string,
  args: Record<string, unknown>,
  ok: (d: unknown) => string,
) => Promise<boolean>;

export function officeName(office: Office, form?: string) {
  if (office === "economy")
    return form === "dictatorship"
      ? t("Ekonomi yardımcısı")
      : t("Ekonomi bakanı");
  if (office === "foreign") return t("Dışişleri bakanı");
  return t("Vali");
}
const officePowers: Record<Office, string> = {
  economy:
    "Vergi, pazar vergisi, bina, kaynak araştırması ve bütçe aktarımı kanunlarını oylamasız geçirir.",
  foreign: "Antlaşma, sınır ve seyahat ücreti kanunlarını oylamasız geçirir.",
  governor:
    "Kendi ilinde bina ve kaynak araştırması kanunlarını oylamasız geçirir.",
};
// Kalkınma endeksi kademesi (maaşı belirler): gerileyen 1-3, gelişen 4-7, gelişmiş 8-11
const tierColor = (d: number) =>
  d <= 3 ? colors.enemy : d <= 7 ? colors.money : colors.friend;
const itemName = (k: string) =>
  k === "money"
    ? t("Para")
    : ((resourceNames as Record<string, string>)[k] ?? k);

// Siyaset › Hükümet: lider, bakanlar, valiler, görevim, devlet bütçesine bağış
export function GovernmentTab({
  gov,
  busy,
  run,
  money,
  gold,
}: {
  gov: Government | null;
  busy: boolean;
  run: Run;
  money: number;
  gold: number;
}) {
  if (!gov)
    return <ActivityIndicator color={colors.gold} style={{ marginTop: 30 }} />;
  if (!gov.state) {
    return (
      <Panel>
        <Text style={styles.muted}>
          {t("Bir devletin vatandaşı değilsin.")}
        </Text>
      </Panel>
    );
  }
  const form = gov.state.gov_form;
  return (
    <View style={styles.cols}>
      <View style={{ flex: 1, gap: 10 }}>
        <Panel>
          <PanelTitle>{t("Hükümet")}</PanelTitle>
          <Row
            label={form === "dictatorship" ? t("Lider") : t("Başkan")}
            who={gov.leader?.nickname ?? null}
            salary={gov.leader?.salary}
          />
          {gov.offices_all.map((o) => (
            <Row
              key={o.office}
              label={officeName(o.office, form)}
              who={o.nickname}
              salary={o.salary}
            />
          ))}
          {form === "dictatorship" ? (
            <Text style={styles.small}>
              {t("Diktatörlükte dışişleri bakanlığı yoktur.")}
            </Text>
          ) : null}
          <Text style={styles.small}>
            {t(
              "Maaşlar her gece altın olarak ödenir; devletin illeri ne kadar gelişmişse (kalkınma endeksi) o kadar yüksektir. Lider değişince bakanlar ve valiler görevden düşer.",
            )}
          </Text>
          {gov.is_leader ? (
            <AppointMinister gov={gov} busy={busy} run={run} />
          ) : null}
        </Panel>

        <Governors gov={gov} busy={busy} run={run} />
      </View>

      <View style={{ width: 300, gap: 10 }}>
        {gov.my_office ? (
          <Panel style={{ borderWidth: 2, borderColor: colors.gold }}>
            <PanelTitle>{t("Görevin")}</PanelTitle>
            <Text style={styles.title}>
              {officeName(gov.my_office.office, form)}
              {gov.my_office.region ? ` · ${gov.my_office.region}` : ""}
            </Text>
            <Text style={styles.muted}>
              {t(officePowers[gov.my_office.office])}
            </Text>
            <Text style={[styles.bold, { color: colors.gold }]}>
              {t("Günlük maaş: {g} altın", {
                g: formatGoldInt(gov.my_office.salary),
              })}
            </Text>
            <GameButton
              tone="enemy"
              label={t("Görevden ayrıl")}
              disabled={busy}
              onPress={() =>
                Alert.alert(
                  t("Görevden ayrıl"),
                  t(
                    "Görevini bırakırsan lider seni yeniden atayana kadar yetkin ve maaşın olmaz.",
                  ),
                  [
                    { text: t("Vazgeç"), style: "cancel" },
                    {
                      text: t("Ayrıl"),
                      style: "destructive",
                      onPress: () =>
                        run("resign_office", {}, () => t("Görevden ayrıldın")),
                    },
                  ],
                )
              }
            />
          </Panel>
        ) : null}
        <Donate gov={gov} busy={busy} run={run} />
      </View>
    </View>
  );
}

// Siyaset › Diplomasi'de lider için: bakan ve vali atama (Hükümet sekmesindekiyle aynı)
export function LeaderAppointments({
  gov,
  busy,
  run,
}: {
  gov: Government;
  busy: boolean;
  run: Run;
}) {
  if (!gov.state || !gov.is_leader) return null;
  return (
    <View style={styles.cols}>
      <Panel style={{ flex: 1 }}>
        <PanelTitle>{t("Bakanlar")}</PanelTitle>
        {gov.offices_all.map((o) => (
          <Row
            key={o.office}
            label={officeName(o.office, gov.state?.gov_form)}
            who={o.nickname}
            salary={o.salary}
          />
        ))}
        <AppointMinister gov={gov} busy={busy} run={run} />
      </Panel>
      <View style={{ flex: 1 }}>
        <Governors gov={gov} busy={busy} run={run} />
      </View>
    </View>
  );
}

function Row({
  label,
  who,
  salary,
}: {
  label: string;
  who: string | null;
  salary?: number;
}) {
  return (
    <View style={styles.rowBetween}>
      <View style={{ flex: 1 }}>
        <Text style={styles.small}>{label}</Text>
        <Text style={[styles.bold, !who && { color: colors.faint }]}>
          {who ?? t("atanmadı")}
        </Text>
      </View>
      {salary !== undefined ? (
        <Text style={[styles.small, { color: colors.gold }]}>
          {t("{g} altın/gün", { g: formatGoldInt(salary) })}
        </Text>
      ) : null}
    </View>
  );
}

function AppointMinister({
  gov,
  busy,
  run,
}: {
  gov: Government;
  busy: boolean;
  run: Run;
}) {
  const [office, setOffice] = useState<"economy" | "foreign">("economy");
  const [nick, setNick] = useState<string | null>(null);
  const current =
    gov.offices_all.find((o) => o.office === office)?.nickname ?? null;
  return (
    <View style={styles.form}>
      <Text style={styles.small}>{t("BAKAN ATA")}</Text>
      <View style={styles.chips}>
        {gov.offices_all.map((o) => (
          <Chip
            key={o.office}
            label={officeName(o.office, gov.state?.gov_form)}
            active={office === o.office}
            onPress={() => setOffice(o.office)}
          />
        ))}
      </View>
      <CandidatePicker
        kind="minister"
        value={nick}
        onChange={setNick}
        reloadKey={gov.offices_all.map((o) => o.nickname).join()}
        empty={t(
          "Mecliste henüz milletvekili yok. Bakanlar milletvekilleri arasından seçilir; meclis seçimi bitince atayabilirsin.",
        )}
      />
      <View style={{ flexDirection: "row", gap: 8 }}>
        <GameButton
          style={{ flex: 1 }}
          tone="gold"
          label={
            nick ? t("{n} kişisini ata", { n: nick }) : t("Milletvekili seç")
          }
          disabled={busy || !nick}
          onPress={async () => {
            if (
              nick &&
              (await run(
                "appoint_minister",
                { p_office: office, p_nickname: nick },
                () => t("{n} atandı", { n: nick }),
              ))
            )
              setNick(null);
          }}
        />
        {current ? (
          <GameButton
            style={{ flex: 1 }}
            tone="enemy"
            label={t("Görevden al")}
            disabled={busy}
            onPress={() =>
              run(
                "appoint_minister",
                { p_office: office, p_nickname: null },
                () => t("{n} görevden alındı", { n: current }),
              )
            }
          />
        ) : null}
      </View>
    </View>
  );
}

function Governors({
  gov,
  busy,
  run,
}: {
  gov: Government;
  busy: boolean;
  run: Run;
}) {
  const [region, setRegion] = useState<number | null>(null);
  const [nick, setNick] = useState<string | null>(null);
  const appointed = gov.regions.filter((r) => r.governor);
  const sel = gov.regions.find((r) => r.id === region);
  return (
    <Panel>
      <PanelTitle
        right={
          <Text style={styles.small}>
            {t("{a}/{b} il", { a: appointed.length, b: gov.regions.length })}
          </Text>
        }
      >
        {t("Valiler")}
      </PanelTitle>
      {appointed.length === 0 ? (
        <Text style={styles.small}>{t("Henüz vali atanmadı.")}</Text>
      ) : null}
      {appointed.map((r) => (
        <View key={r.id} style={styles.rowBetween}>
          <Text style={styles.bold} numberOfLines={1}>
            {r.name}
            {r.is_center ? ` (${t("özerklik")})` : ""} ·{" "}
            <Text style={{ color: colors.text }}>{r.governor}</Text>
          </Text>
          <Text style={[styles.small, { color: colors.gold }]}>
            {t("{g} altın/gün", { g: formatGoldInt(r.salary) })}
          </Text>
        </View>
      ))}
      {gov.is_leader ? (
        <View style={styles.form}>
          <Text style={styles.small}>{t("VALİ ATA")}</Text>
          <SelectField
            label={t("İl")}
            value={region}
            placeholder={t("İl seç")}
            searchable
            options={gov.regions
              .filter((r) => !r.autonomy || r.is_center)
              .map((r) => ({
                key: r.id,
                label: r.name,
                sub: r.governor
                  ? t("Vali: {n}", { n: r.governor })
                  : t("Kalkınma {d}", { d: r.development }),
                color: tierColor(r.development),
              }))}
            onChange={(r) => {
              setRegion(r);
              setNick(null);
            }}
          />
          {region ? (
            <CandidatePicker
              kind="governor"
              region={region}
              value={nick}
              onChange={setNick}
              reloadKey={sel?.governor ?? ""}
              empty={t(
                "Bu ilde ikamet eden vatandaş yok. Vali o ilde ikamet edenler arasından seçilir.",
              )}
            />
          ) : null}
          <View style={{ flexDirection: "row", gap: 8 }}>
            <GameButton
              style={{ flex: 1 }}
              tone="gold"
              label={
                nick ? t("{n} kişisini vali ata", { n: nick }) : t("Vali ata")
              }
              disabled={busy || !region || !nick}
              onPress={async () => {
                if (
                  nick &&
                  (await run(
                    "appoint_governor",
                    { p_region: region, p_nickname: nick },
                    () => t("{n} vali atandı", { n: nick }),
                  ))
                )
                  setNick(null);
              }}
            />
            {sel?.governor ? (
              <GameButton
                style={{ flex: 1 }}
                tone="enemy"
                label={t("Görevden al")}
                disabled={busy}
                onPress={() =>
                  run(
                    "appoint_governor",
                    { p_region: sel.id, p_nickname: null },
                    () => t("{n} görevden alındı", { n: sel.governor ?? "" }),
                  )
                }
              />
            ) : null}
          </View>
        </View>
      ) : (
        <Text style={styles.small}>{t("Valileri devlet lideri atar.")}</Text>
      )}
    </Panel>
  );
}

function Donate({
  gov,
  busy,
  run,
}: {
  gov: Government;
  busy: boolean;
  run: Run;
}) {
  const budget = gov.budget ?? {};
  const entries = Object.entries(budget).filter(([, v]) => Number(v) > 0);
  return (
    <Panel>
      <PanelTitle>{t("Bütçeye bağış")}</PanelTitle>
      <Text style={styles.small}>
        {t(
          "{s} bütçesine para, altın ya da kaynak bağışla. Bütçe binalar, savaşlar ve araştırmalar için harcanır.",
          { s: trName(gov.state?.name ?? "") },
        )}
      </Text>
      <Text style={styles.small}>
        {withMoney(
          t("Bütçede: {b}", {
            b: entries.length
              ? entries
                  .map(([k, v]) =>
                    k === "money"
                      ? formatMoney(Number(v))
                      : `${k === "gold" ? formatGoldInt(Number(v)) : formatAmount(Number(v))} ${itemName(k)}`,
                  )
                  .join(" · ")
              : t("boş"),
          }),
        )}
      </Text>
      <DonateBox
        target="state"
        id={gov.state?.id ?? null}
        busy={busy}
        run={run}
      />
      {gov.top_donors.length ? (
        <>
          <Text style={styles.small}>{t("SON 30 GÜNÜN BAĞIŞÇILARI")}</Text>
          {gov.top_donors.map((d, i) => (
            <View
              key={`${d.nickname}-${d.item}-${i}`}
              style={styles.rowBetween}
            >
              <Text style={styles.muted}>{d.nickname}</Text>
              <Text style={styles.small}>
                {d.item === "money"
                  ? withMoney(formatMoney(d.total))
                  : `${d.item === "gold" ? formatGoldInt(d.total) : formatAmount(d.total)} ${itemName(d.item)}`}
              </Text>
            </View>
          ))}
        </>
      ) : null}
    </Panel>
  );
}

function Chip({
  label,
  active,
  onPress,
}: {
  label: string;
  active: boolean;
  onPress: () => void;
}) {
  return (
    <Pressable
      accessibilityRole="radio"
      accessibilityState={{ selected: active }}
      onPress={onPress}
      style={[
        styles.chip,
        active && {
          borderColor: colors.gold,
          backgroundColor: colors.panelAlt,
        },
      ]}
    >
      <Text
        style={[
          styles.chipText,
          { color: active ? colors.gold : colors.muted },
        ]}
      >
        {label}
      </Text>
    </Pressable>
  );
}

type Candidate = {
  nickname: string;
  level: number;
  party: string | null;
  region?: string;
  office: Office | null;
};

// Atama için aday listesi: bakanlar milletvekilleri, valiler o ilde ikamet edenler arasından seçilir
function CandidatePicker({
  kind,
  region,
  value,
  onChange,
  reloadKey,
  empty,
}: {
  kind: "minister" | "governor";
  region?: number;
  value: string | null;
  onChange: (n: string | null) => void;
  reloadKey: string;
  empty: string;
}) {
  const [list, setList] = useState<Candidate[] | null>(null);
  const [q, setQ] = useState("");
  useEffect(() => {
    let alive = true;
    setList(null);
    supabase
      .rpc("appointment_candidates", { p_kind: kind, p_region: region ?? null })
      .then(({ data }) => {
        if (alive) setList((data as Candidate[] | null) ?? []);
      });
    return () => {
      alive = false;
    };
  }, [kind, region, reloadKey]);
  if (!list) return <ActivityIndicator color={colors.gold} />;
  if (list.length === 0) return <Text style={styles.small}>{empty}</Text>;
  const needle = q.trim().toLocaleLowerCase("tr");
  const shown = needle
    ? list.filter((c) => c.nickname.toLocaleLowerCase("tr").includes(needle))
    : list;
  return (
    <View style={{ gap: 6 }}>
      <Text style={styles.small}>
        {kind === "minister"
          ? t("{n} milletvekili", { n: list.length })
          : t("Bu ilde ikamet eden {n} vatandaş", { n: list.length })}
      </Text>
      {list.length > 8 ? (
        <TextInput
          accessibilityLabel={t("Ara")}
          value={q}
          onChangeText={setQ}
          placeholder={t("Ara")}
          placeholderTextColor={colors.faint}
          autoCapitalize="none"
          style={styles.input}
        />
      ) : null}
      <ScrollView
        style={{ maxHeight: 220 }}
        nestedScrollEnabled
        keyboardShouldPersistTaps="handled"
      >
        {shown.slice(0, 40).map((c) => {
          const on = value === c.nickname;
          const busyOffice = c.office !== null;
          return (
            <Pressable
              key={c.nickname}
              accessibilityRole="radio"
              accessibilityState={{ selected: on, disabled: busyOffice }}
              disabled={busyOffice}
              onPress={() => onChange(on ? null : c.nickname)}
              style={[
                styles.pick,
                on && styles.pickOn,
                busyOffice && { opacity: 0.45 },
              ]}
            >
              <View style={{ flex: 1 }}>
                <Text style={styles.bold} numberOfLines={1}>
                  {c.nickname}{" "}
                  <Text style={styles.small}>
                    {t("Sv {l}", { l: c.level })}
                  </Text>
                </Text>
                <Text style={styles.small} numberOfLines={1}>
                  {[
                    c.party ?? t("Partisiz"),
                    c.region,
                    busyOffice
                      ? t("Görevli: {o}", { o: officeName(c.office as Office) })
                      : null,
                  ]
                    .filter(Boolean)
                    .join(" · ")}
                </Text>
              </View>
              {on ? (
                <Text style={{ color: colors.friend, fontWeight: "900" }}>
                  ✓
                </Text>
              ) : null}
            </Pressable>
          );
        })}
      </ScrollView>
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: "row", gap: 10, alignItems: "flex-start" },
  title: { color: colors.text, fontSize: 18, fontWeight: "800" },
  bold: { color: colors.text, fontSize: 14, fontWeight: "700" },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  rowBetween: {
    flexDirection: "row",
    justifyContent: "space-between",
    alignItems: "center",
    gap: 6,
    minHeight: 36,
  },
  form: {
    gap: 8,
    borderTopWidth: 1,
    borderTopColor: colors.line,
    paddingTop: 10,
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
  pick: {
    flexDirection: "row",
    alignItems: "center",
    gap: 8,
    minHeight: 44,
    paddingHorizontal: 10,
    paddingVertical: 4,
    borderRadius: radius.sm,
    borderWidth: 2,
    borderColor: "transparent",
  },
  pickOn: { borderColor: colors.friend, backgroundColor: colors.panelAlt },
  max: {
    minHeight: 44,
    paddingHorizontal: 12,
    borderRadius: radius.sm,
    backgroundColor: colors.panelAlt,
    justifyContent: "center",
  },
});
