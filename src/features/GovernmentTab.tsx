import { useState } from 'react';
import { ActivityIndicator, Alert, Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { SelectField } from '@/components/SelectField';
import { GameButton, Panel, PanelTitle } from '@/components/ui';
import { formatAmount, formatGold } from '@/game/format';
import { resourceNames } from '@/game/types';
import { t, trName } from '@/i18n';
import { colors, radius } from '@/theme';

export type Office = 'economy' | 'foreign' | 'governor';
export type Government = {
  state: { id: number; name: string; gov_form: 'presidential' | 'parliamentary' | 'dictatorship' } | null;
  is_leader: boolean;
  leader: { nickname: string; salary: number } | null;
  offices_all: { office: 'economy' | 'foreign'; nickname: string | null; salary: number }[];
  regions: { id: number; name: string; development: number; governor: string | null; salary: number; autonomy: string | null; is_center: boolean }[];
  my_office: { office: Office; region: string | null; salary: number } | null;
  my_powers: string[];
  my_region_id: number | null;
  budget: Record<string, number> | null;
  top_donors: { nickname: string; item: string; total: number }[];
  my_storage: Record<string, number>;
};

type Run = (fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) => Promise<boolean>;

export function officeName(office: Office, form?: string) {
  if (office === 'economy') return form === 'dictatorship' ? t('Ekonomi yardımcısı') : t('Ekonomi bakanı');
  if (office === 'foreign') return t('Dışişleri bakanı');
  return t('Vali');
}
const officePowers: Record<Office, string> = {
  economy: 'Vergi, pazar vergisi, bina, kaynak araştırması ve bütçe aktarımı kanunlarını oylamasız geçirir.',
  foreign: 'Antlaşma, sınır ve seyahat ücreti kanunlarını oylamasız geçirir.',
  governor: 'Kendi ilinde bina ve kaynak araştırması kanunlarını oylamasız geçirir.',
};
const donateItems = ['money', 'gold', 'oil', 'ore', 'uranium', 'diamonds'] as const;
type DonateItem = (typeof donateItems)[number];
// Kalkınma endeksi kademesi (maaşı belirler): gerileyen 1-3, gelişen 4-7, gelişmiş 8-11
const tierColor = (d: number) => (d <= 3 ? colors.enemy : d <= 7 ? colors.money : colors.friend);
const itemName = (k: string) => (k === 'money' ? t('Para') : (resourceNames as Record<string, string>)[k] ?? k);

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
  if (!gov) return <ActivityIndicator color={colors.gold} style={{ marginTop: 30 }} />;
  if (!gov.state) {
    return (
      <Panel>
        <Text style={styles.muted}>{t('Bir devletin vatandaşı değilsin.')}</Text>
      </Panel>
    );
  }
  const form = gov.state.gov_form;
  return (
    <View style={styles.cols}>
      <View style={{ flex: 1, gap: 10 }}>
        <Panel>
          <PanelTitle>{t('Hükümet')}</PanelTitle>
          <Row label={form === 'dictatorship' ? t('Lider') : t('Başkan')} who={gov.leader?.nickname ?? null} salary={gov.leader?.salary} />
          {gov.offices_all.map((o) => (
            <Row key={o.office} label={officeName(o.office, form)} who={o.nickname} salary={o.salary} />
          ))}
          {form === 'dictatorship' ? <Text style={styles.small}>{t('Diktatörlükte dışişleri bakanlığı yoktur.')}</Text> : null}
          <Text style={styles.small}>
            {t('Maaşlar her gece altın olarak ödenir; devletin illeri ne kadar gelişmişse (kalkınma endeksi) o kadar yüksektir. Lider değişince bakanlar ve valiler görevden düşer.')}
          </Text>
          {gov.is_leader ? <AppointMinister gov={gov} busy={busy} run={run} /> : null}
        </Panel>

        <Governors gov={gov} busy={busy} run={run} />
      </View>

      <View style={{ width: 300, gap: 10 }}>
        {gov.my_office ? (
          <Panel style={{ borderWidth: 2, borderColor: colors.gold }}>
            <PanelTitle>{t('Görevin')}</PanelTitle>
            <Text style={styles.title}>
              {officeName(gov.my_office.office, form)}
              {gov.my_office.region ? ` · ${gov.my_office.region}` : ''}
            </Text>
            <Text style={styles.muted}>{t(officePowers[gov.my_office.office])}</Text>
            <Text style={[styles.bold, { color: colors.gold }]}>{t('Günlük maaş: {g} altın', { g: formatGold(gov.my_office.salary) })}</Text>
            <GameButton
              tone="enemy"
              label={t('Görevden ayrıl')}
              disabled={busy}
              onPress={() =>
                Alert.alert(t('Görevden ayrıl'), t('Görevini bırakırsan lider seni yeniden atayana kadar yetkin ve maaşın olmaz.'), [
                  { text: t('Vazgeç'), style: 'cancel' },
                  { text: t('Ayrıl'), style: 'destructive', onPress: () => run('resign_office', {}, () => t('Görevden ayrıldın')) },
                ])
              }
            />
          </Panel>
        ) : null}
        <Donate gov={gov} busy={busy} run={run} money={money} gold={gold} />
      </View>
    </View>
  );
}

function Row({ label, who, salary }: { label: string; who: string | null; salary?: number }) {
  return (
    <View style={styles.rowBetween}>
      <View style={{ flex: 1 }}>
        <Text style={styles.small}>{label}</Text>
        <Text style={[styles.bold, !who && { color: colors.faint }]}>{who ?? t('atanmadı')}</Text>
      </View>
      {salary !== undefined ? <Text style={[styles.small, { color: colors.gold }]}>{t('{g} altın/gün', { g: formatGold(salary) })}</Text> : null}
    </View>
  );
}

function AppointMinister({ gov, busy, run }: { gov: Government; busy: boolean; run: Run }) {
  const [office, setOffice] = useState<'economy' | 'foreign'>('economy');
  const [nick, setNick] = useState('');
  const current = gov.offices_all.find((o) => o.office === office)?.nickname ?? null;
  return (
    <View style={styles.form}>
      <Text style={styles.small}>{t('BAKAN ATA')}</Text>
      <View style={styles.chips}>
        {gov.offices_all.map((o) => (
          <Chip key={o.office} label={officeName(o.office, gov.state?.gov_form)} active={office === o.office} onPress={() => setOffice(o.office)} />
        ))}
      </View>
      <TextInput
        accessibilityLabel={t('Oyuncu adı')}
        value={nick}
        onChangeText={setNick}
        placeholder={t('Oyuncu adı (vatandaşın olmalı)')}
        placeholderTextColor={colors.faint}
        autoCapitalize="none"
        style={styles.input}
      />
      <View style={{ flexDirection: 'row', gap: 8 }}>
        <GameButton
          style={{ flex: 1 }}
          tone="gold"
          label={t('Ata')}
          disabled={busy || nick.trim().length < 3}
          onPress={async () => {
            if (await run('appoint_minister', { p_office: office, p_nickname: nick.trim() }, () => t('{n} atandı', { n: nick.trim() }))) setNick('');
          }}
        />
        {current ? (
          <GameButton
            style={{ flex: 1 }}
            tone="enemy"
            label={t('Görevden al')}
            disabled={busy}
            onPress={() => run('appoint_minister', { p_office: office, p_nickname: null }, () => t('{n} görevden alındı', { n: current }))}
          />
        ) : null}
      </View>
    </View>
  );
}

function Governors({ gov, busy, run }: { gov: Government; busy: boolean; run: Run }) {
  const [region, setRegion] = useState<number | null>(null);
  const [nick, setNick] = useState('');
  const appointed = gov.regions.filter((r) => r.governor);
  const sel = gov.regions.find((r) => r.id === region);
  return (
    <Panel>
      <PanelTitle right={<Text style={styles.small}>{t('{a}/{b} il', { a: appointed.length, b: gov.regions.length })}</Text>}>{t('Valiler')}</PanelTitle>
      {appointed.length === 0 ? <Text style={styles.small}>{t('Henüz vali atanmadı.')}</Text> : null}
      {appointed.map((r) => (
        <View key={r.id} style={styles.rowBetween}>
          <Text style={styles.bold} numberOfLines={1}>
            {r.name}
            {r.is_center ? ` (${t('özerklik')})` : ''} · <Text style={{ color: colors.text }}>{r.governor}</Text>
          </Text>
          <Text style={[styles.small, { color: colors.gold }]}>{t('{g} altın/gün', { g: formatGold(r.salary) })}</Text>
        </View>
      ))}
      {gov.is_leader ? (
        <View style={styles.form}>
          <Text style={styles.small}>{t('VALİ ATA')}</Text>
          <SelectField
            label={t('İl')}
            value={region}
            placeholder={t('İl seç')}
            searchable
            options={gov.regions.filter((r) => !r.autonomy || r.is_center).map((r) => ({
              key: r.id,
              label: r.name,
              sub: r.governor ? t('Vali: {n}', { n: r.governor }) : t('Kalkınma {d}', { d: r.development }),
              color: tierColor(r.development),
            }))}
            onChange={setRegion}
          />
          <TextInput
            accessibilityLabel={t('Oyuncu adı')}
            value={nick}
            onChangeText={setNick}
            placeholder={t('Oyuncu adı (vatandaşın olmalı)')}
            placeholderTextColor={colors.faint}
            autoCapitalize="none"
            style={styles.input}
          />
          <View style={{ flexDirection: 'row', gap: 8 }}>
            <GameButton
              style={{ flex: 1 }}
              tone="gold"
              label={t('Vali ata')}
              disabled={busy || !region || nick.trim().length < 3}
              onPress={async () => {
                if (await run('appoint_governor', { p_region: region, p_nickname: nick.trim() }, () => t('{n} vali atandı', { n: nick.trim() }))) setNick('');
              }}
            />
            {sel?.governor ? (
              <GameButton
                style={{ flex: 1 }}
                tone="enemy"
                label={t('Görevden al')}
                disabled={busy}
                onPress={() => run('appoint_governor', { p_region: sel.id, p_nickname: null }, () => t('{n} görevden alındı', { n: sel.governor ?? '' }))}
              />
            ) : null}
          </View>
        </View>
      ) : (
        <Text style={styles.small}>{t('Valileri devlet lideri atar.')}</Text>
      )}
    </Panel>
  );
}

function Donate({ gov, busy, run, money, gold }: { gov: Government; busy: boolean; run: Run; money: number; gold: number }) {
  const [item, setItem] = useState<DonateItem>('money');
  const [amount, setAmount] = useState('');
  const have = item === 'money' ? money : item === 'gold' ? gold : Number(gov.my_storage[item] ?? 0);
  const value = Number(amount.replace(',', '.'));
  const budget = gov.budget ?? {};
  return (
    <Panel>
      <PanelTitle>{t('Bütçeye bağış')}</PanelTitle>
      <Text style={styles.small}>{t('{s} bütçesine para, altın ya da kaynak bağışla. Bütçe binalar, savaşlar ve araştırmalar için harcanır.', { s: trName(gov.state?.name ?? '') })}</Text>
      <View style={styles.chips}>
        {donateItems.map((k) => (
          <Chip key={k} label={itemName(k)} active={item === k} onPress={() => setItem(k)} />
        ))}
      </View>
      <Text style={styles.small}>
        {t('Sende: {h}', { h: item === 'money' ? formatAmount(have) : formatGold(have) })} · {t('Bütçede: {b}', { b: formatGold(Number(budget[item] ?? 0)) })}
      </Text>
      <View style={{ flexDirection: 'row', gap: 8 }}>
        <TextInput
          accessibilityLabel={t('Bağış miktarı')}
          value={amount}
          onChangeText={setAmount}
          placeholder={t('Miktar')}
          placeholderTextColor={colors.faint}
          keyboardType="decimal-pad"
          style={[styles.input, { flex: 1 }]}
        />
        <Pressable accessibilityRole="button" onPress={() => setAmount(String(Math.floor(have * 100) / 100))} style={styles.max}>
          <Text style={{ color: colors.muted, fontWeight: '800' }}>{t('Tümü')}</Text>
        </Pressable>
      </View>
      <GameButton
        tone="gold"
        label={t('Bağışla')}
        disabled={busy || !(value > 0) || value > have}
        onPress={async () => {
          if (await run('donate_to_state', { p_item: item, p_amount: value }, (d) => t('Bütçeye bağışlandı · {a} {i}', { a: formatGold(Number(d)), i: itemName(item) }))) setAmount('');
        }}
      />
      {gov.top_donors.length ? (
        <>
          <Text style={styles.small}>{t('SON 30 GÜNÜN BAĞIŞÇILARI')}</Text>
          {gov.top_donors.map((d, i) => (
            <View key={`${d.nickname}-${d.item}-${i}`} style={styles.rowBetween}>
              <Text style={styles.muted}>{d.nickname}</Text>
              <Text style={styles.small}>
                {formatGold(d.total)} {itemName(d.item)}
              </Text>
            </View>
          ))}
        </>
      ) : null}
    </Panel>
  );
}

function Chip({ label, active, onPress }: { label: string; active: boolean; onPress: () => void }) {
  return (
    <Pressable
      accessibilityRole="radio"
      accessibilityState={{ selected: active }}
      onPress={onPress}
      style={[styles.chip, active && { borderColor: colors.gold, backgroundColor: colors.panelAlt }]}>
      <Text style={[styles.chipText, { color: active ? colors.gold : colors.muted }]}>{label}</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  title: { color: colors.text, fontSize: 18, fontWeight: '800' },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  rowBetween: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', gap: 6, minHeight: 36 },
  form: { gap: 8, borderTopWidth: 1, borderTopColor: colors.line, paddingTop: 10 },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  chip: { minHeight: 38, paddingHorizontal: 10, borderRadius: 10, borderWidth: 2, borderColor: colors.line, justifyContent: 'center' },
  chipText: { fontSize: 12, fontWeight: '800' },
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
  max: { minHeight: 44, paddingHorizontal: 12, borderRadius: radius.sm, backgroundColor: colors.panelAlt, justifyContent: 'center' },
});
