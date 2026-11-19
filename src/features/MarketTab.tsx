import { withMoney } from '@/components/Money';
import { useCallback, useEffect, useState } from 'react';
import { ActivityIndicator, Pressable, StyleSheet, Text, TextInput, View } from 'react-native';

import { GameButton, Panel, PanelTitle } from '@/components/ui';
import { formatGold, formatMoneyFull } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import { resourceColors } from '@/game/resourceColors';
import { resourceNames, resourceUnits, type ResourceKey } from '@/game/types';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { colors } from '@/theme';

type Offer = { id: number; amount: number; price: number; mine: boolean; seller?: string; buyer?: string };
type Book = {
  item: ResourceKey;
  unit_value: number;
  have: number;
  last_price: number | null;
  sells: Offer[];
  buys: Offer[];
  mine: { id: number; side: 'sell' | 'buy'; item: ResourceKey; amount: number; price: number }[];
};

const items: ResourceKey[] = ['gold', 'oil', 'ore', 'coal', 'gas', 'uranium', 'diamonds', 'tanks', 'aircraft', 'missiles'];

// "12,5" ya da "12.5" yazılabilsin.
function parseNum(s: string) {
  const n = Number(s.replace(/\s/g, '').replace(',', '.'));
  return Number.isFinite(n) ? n : NaN;
}

type Notify = (text: string, tone: 'reward' | 'error') => void;

// Sayıyı kutuya yazılacak biçime çevirir (12,5).
function toInput(n: number) {
  return String(Math.floor(n * 100) / 100).replace('.', ',');
}

// Pazarda fiyat ve tutarlar kısaltılmadan yazılır; yanlış okumayı önler.
const full = formatGold;

export function MarketTab({ notify }: { notify: Notify }) {
  const { player, refresh } = useGame();
  const [item, setItem] = useState<ResourceKey>('gold');
  const [book, setBook] = useState<Book | null>(null);
  const [busy, setBusy] = useState(false);
  // Listeden seçilen teklif ve alınacak/satılacak miktar
  const [picked, setPicked] = useState<{ side: 'sell' | 'buy'; offer: Offer } | null>(null);
  const [takeAmount, setTakeAmount] = useState('');
  // Yeni teklif formu
  const [side, setSide] = useState<'sell' | 'buy'>('sell');
  const [amount, setAmount] = useState('');
  const [price, setPrice] = useState('');

  const load = useCallback(async () => {
    const { data, error } = await supabase.rpc('market_book', { p_item: item });
    if (error) {
      notify(errorText(error), 'error');
      return;
    }
    setBook(data as Book);
  }, [item, notify]);

  useEffect(() => {
    setBook(null);
    setPicked(null);
    load();
  }, [load]);

  async function run(fn: string, args: Record<string, unknown>, ok: string) {
    setBusy(true);
    const { error } = await supabase.rpc(fn, args);
    setBusy(false);
    if (error) {
      notify(errorText(error), 'error');
      return false;
    }
    notify(ok, 'reward');
    await Promise.all([load(), refresh()]);
    return true;
  }

  if (!player) return null;
  const unit = resourceUnits[item];
  const name = resourceNames[item];
  // Altın ve silahlar tam adet alınıp satılır
  const whole = item === 'gold' || item === 'tanks' || item === 'aircraft' || item === 'missiles';

  async function take() {
    if (!picked) return;
    const n = whole ? Math.floor(parseNum(takeAmount)) : parseNum(takeAmount);
    if (!(n > 0)) return notify(t('Miktar yaz'), 'error');
    const verb = picked.side === 'sell' ? t('Aldın') : t('Sattın');
    const ok = await run('take_offer', { p_offer: picked.offer.id, p_amount: n }, `${verb}: ${full(n)} ${unit} ${name}`);
    if (ok) {
      setPicked(null);
      setTakeAmount('');
    }
  }

  async function place() {
    const a = whole ? Math.floor(parseNum(amount)) : parseNum(amount);
    const p = parseNum(price);
    if (!(a > 0) || !(p > 0)) return notify(t('Miktar ve fiyat yaz'), 'error');
    const ok = await run(
      'place_offer',
      { p_side: side, p_item: item, p_amount: a, p_price: p },
      side === 'sell' ? t('Satış teklifin pazarda') : t('Alış teklifin pazarda'),
    );
    if (ok) {
      setAmount('');
      setPrice('');
    }
  }

  const takeN = parseNum(takeAmount);
  // Alırken paranın yettiği, satarken elindeki kadar
  const takeMax = picked
    ? picked.side === 'sell'
      ? Math.min(picked.offer.amount, Math.floor((player.money / picked.offer.price) * 100) / 100)
      : Math.min(picked.offer.amount, Number(book?.have ?? 0))
    : 0;
  const priceNow = parseNum(price);
  const pricePresets = book
    ? [
        { label: 'Referans', value: Number(book.unit_value) },
        ...(book.last_price ? [{ label: 'Son işlem', value: Number(book.last_price) }] : []),
        ...(book.sells[0] ? [{ label: 'En ucuz satış', value: Number(book.sells[0].price) }] : []),
        ...(book.buys[0] ? [{ label: 'En yüksek alış', value: Number(book.buys[0].price) }] : []),
      ]
    : [];
  const have = Number(book?.have ?? 0);
  const buyMax = priceNow > 0 ? Math.floor((player.money / priceNow) * 100) / 100 : 0;
  const amountPresets =
    side === 'sell'
      ? [
          { label: 'Hepsi', value: have },
          { label: '%50', value: have / 2 },
          { label: '%25', value: have / 4 },
        ]
      : [
          ...(item === 'gold' ? [1, 10, 100] : [100, 1000, 10000]).map((v) => ({ label: full(v), value: v })),
          ...(buyMax > 0 ? [{ label: 'Param kadar', value: buyMax }] : []),
        ];
  const takeTotal = picked && takeN > 0 ? Math.ceil(Math.min(takeN, picked.offer.amount) * picked.offer.price) : 0;
  const placeTotal = parseNum(amount) > 0 && parseNum(price) > 0 ? Math.ceil(parseNum(amount) * parseNum(price)) : 0;

  return (
    <View style={{ gap: 10 }}>
      <View style={styles.chips}>
        {items.map((k) => (
          <Pressable
            key={k}
            accessibilityRole="radio"
            accessibilityState={{ selected: item === k }}
            onPress={() => setItem(k)}
            style={[styles.chip, item === k && { borderColor: resourceColors[k], backgroundColor: colors.panel }]}>
            <Text style={[styles.chipText, { color: item === k ? resourceColors[k] : colors.muted }]}>
              {k === 'gold' ? t('Altın · döviz') : resourceNames[k]}
            </Text>
          </Pressable>
        ))}
      </View>

      {!book ? (
        <ActivityIndicator color={colors.shop} />
      ) : (
        <View style={styles.cols}>
          <OfferList
            title={t('Satanlar')}
            hint={t('En ucuz en üstte · seçip al')}
            offers={book.sells}
            unit={unit}
            who={(o) => o.seller ?? ''}
            picked={picked?.side === 'sell' ? picked.offer.id : null}
            onPick={(o) => {
              setPicked({ side: 'sell', offer: o });
              setTakeAmount(String(o.amount).replace('.', ','));
            }}
          />
          <OfferList
            title={t('Alanlar')}
            hint={t('En yüksek en üstte · seçip sat')}
            offers={book.buys}
            unit={unit}
            who={(o) => o.buyer ?? ''}
            picked={picked?.side === 'buy' ? picked.offer.id : null}
            onPick={(o) => {
              setPicked({ side: 'buy', offer: o });
              setTakeAmount(String(Math.min(o.amount, Number(book.have))).replace('.', ','));
            }}
          />

          <View style={{ width: 250, gap: 10 }}>
            {picked ? (
              <Panel style={{ borderWidth: 2, borderColor: picked.side === 'sell' ? colors.friend : colors.gold }}>
                <PanelTitle>{picked.side === 'sell' ? t('{n} al', { n: name }) : t('{n} sat', { n: name })}</PanelTitle>
                <Text style={styles.muted}>
                  {t('Birim fiyat {p} · en fazla {a} {u}', { p: full(picked.offer.price), a: full(picked.offer.amount), u: unit })}
                </Text>
                <NumInput label={t('Miktar')} value={takeAmount} onChange={setTakeAmount} />
                <Presets
                  options={[
                    { label: 'Hepsi', value: takeMax },
                    { label: 'Yarısı', value: takeMax / 2 },
                    { label: '¼', value: takeMax / 4 },
                  ]}
                  onPick={(v) => setTakeAmount(toInput(v))}
                />
                <Text style={styles.bold}>
                  {picked.side === 'sell' ? t('Ödeyeceğin') : t('Alacağın')}: {withMoney(formatMoneyFull(takeTotal))}
                </Text>
                <View style={{ flexDirection: 'row', gap: 6 }}>
                  <GameButton
                    style={{ flex: 1 }}
                    tone={picked.side === 'sell' ? 'friend' : 'gold'}
                    label={picked.side === 'sell' ? t('Satın al') : t('Sat')}
                    onPress={take}
                    disabled={busy}
                  />
                  <GameButton tone="xp" label={t('Vazgeç')} onPress={() => setPicked(null)} disabled={busy} />
                </View>
              </Panel>
            ) : (
              <Panel>
                <PanelTitle>{t('Teklif ver')}</PanelTitle>
                <View style={{ flexDirection: 'row', gap: 6 }}>
                  {(['sell', 'buy'] as const).map((s) => (
                    <Pressable
                      key={s}
                      accessibilityRole="radio"
                      accessibilityState={{ selected: side === s }}
                      onPress={() => setSide(s)}
                      style={[styles.chip, { flex: 1, alignItems: 'center' }, side === s && { borderColor: colors.shop, backgroundColor: colors.panelAlt }]}>
                      <Text style={[styles.chipText, { color: side === s ? colors.shop : colors.muted }]}>{s === 'sell' ? t('Sat') : t('Al ')}</Text>
                    </Pressable>
                  ))}
                </View>
                <Text style={styles.small}>
                  {t('Elinde: {h} {u}', { h: full(book.have), u: unit })}
                  {book.last_price ? ` · ${t('son işlem')} ${full(book.last_price)}` : ''} · {t('referans')} {full(book.unit_value)}
                </Text>
                <NumInput label={t('Birim fiyat (para)')} value={price} onChange={setPrice} />
                <Presets options={pricePresets} onPick={(v) => setPrice(toInput(v))} />
                {priceNow > 0 ? (
                  <Presets
                    options={[
                      { label: '−%5', value: priceNow * 0.95 },
                      { label: '−%1', value: priceNow * 0.99 },
                      { label: '+%1', value: priceNow * 1.01 },
                      { label: '+%5', value: priceNow * 1.05 },
                    ]}
                    onPick={(v) => setPrice(toInput(Math.max(0.01, v)))}
                  />
                ) : null}
                <NumInput label={t('Miktar ({u})', { u: unit })} value={amount} onChange={setAmount} />
                <Presets options={amountPresets.filter((o) => o.value > 0)} onPick={(v) => setAmount(toInput(v))} />
                <Text style={styles.muted}>
                  {side === 'sell'
                    ? t('Mal emanete alınır. Satılınca {m} para alırsın.', { m: full(placeTotal) })
                    : t('{m} para emanete alınır.', { m: full(placeTotal) })}
                </Text>
                <GameButton tone={side === 'sell' ? 'gold' : 'friend'} label={t('Pazara koy')} onPress={place} disabled={busy} />
              </Panel>
            )}

            {book.mine.length > 0 ? (
              <Panel>
                <PanelTitle>{t('Açık tekliflerim')}</PanelTitle>
                {book.mine.map((m) => (
                  <View key={m.id} style={styles.mineRow}>
                    <Text style={[styles.small, { flex: 1 }]} numberOfLines={1}>
                      {m.side === 'sell' ? t('Satış') : t('Alış')} · {resourceNames[m.item]} {full(m.amount)} × {full(m.price)}
                    </Text>
                    <Pressable
                      accessibilityRole="button"
                      accessibilityLabel={t('Teklifi iptal et')}
                      disabled={busy}
                      onPress={() => run('cancel_offer', { p_offer: m.id }, t('Teklif iptal edildi, emanet geri döndü'))}
                      style={styles.cancel}>
                      <Text style={{ color: colors.enemy, fontWeight: '800', fontSize: 12 }}>{t('İptal')}</Text>
                    </Pressable>
                  </View>
                ))}
              </Panel>
            ) : null}
          </View>
        </View>
      )}
    </View>
  );
}

function OfferList({
  title,
  hint,
  offers,
  unit,
  who,
  picked,
  onPick,
}: {
  title: string;
  hint: string;
  offers: Offer[];
  unit: string;
  who: (o: Offer) => string;
  picked: number | null;
  onPick: (o: Offer) => void;
}) {
  return (
    <Panel style={{ flex: 1 }}>
      <PanelTitle>{title}</PanelTitle>
      <Text style={styles.small}>{hint}</Text>
      {offers.length === 0 ? <Text style={styles.muted}>{t('Teklif yok.')}</Text> : null}
      {offers.map((o) => (
        <Pressable
          key={o.id}
          accessibilityRole="button"
          disabled={o.mine}
          onPress={() => onPick(o)}
          style={[styles.offer, picked === o.id && { borderColor: colors.shop }, o.mine && { opacity: 0.5 }]}>
          <Text style={[styles.bold, { width: 86 }]} numberOfLines={1}>
            {withMoney(formatMoneyFull(o.price))}
          </Text>
          <Text style={[styles.muted, { flex: 1 }]} numberOfLines={1}>
            {full(o.amount)} {unit}
          </Text>
          <Text style={styles.small} numberOfLines={1}>
            {o.mine ? t('sen') : who(o)}
          </Text>
        </Pressable>
      ))}
    </Panel>
  );
}

// Hazır değer düğmeleri: oyuncu elle yazmak zorunda kalmaz.
function Presets({ options, onPick }: { options: { label: string; value: number }[]; onPick: (v: number) => void }) {
  if (options.length === 0) return null;
  return (
    <View style={styles.presets}>
      {options.map((o) => (
        <Pressable key={o.label} accessibilityRole="button" onPress={() => onPick(o.value)} style={styles.preset}>
          <Text style={styles.presetText} numberOfLines={1}>
            {t(o.label)}
          </Text>
        </Pressable>
      ))}
    </View>
  );
}

function NumInput({ label, value, onChange }: { label: string; value: string; onChange: (s: string) => void }) {
  return (
    <View style={{ gap: 3 }}>
      <Text style={styles.small}>{label}</Text>
      <TextInput
        accessibilityLabel={label}
        value={value}
        onChangeText={onChange}
        keyboardType="decimal-pad"
        placeholder="0"
        placeholderTextColor={colors.faint}
        style={styles.input}
      />
    </View>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  chips: { flexDirection: 'row', flexWrap: 'wrap', gap: 6 },
  chip: { minHeight: 40, paddingHorizontal: 12, borderRadius: 10, borderWidth: 2, borderColor: colors.line, justifyContent: 'center' },
  chipText: { fontSize: 13, fontWeight: '800' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  offer: {
    minHeight: 44,
    flexDirection: 'row',
    alignItems: 'center',
    gap: 6,
    paddingHorizontal: 8,
    borderRadius: 10,
    borderWidth: 2,
    borderColor: 'transparent',
    backgroundColor: colors.panelAlt,
  },
  input: {
    minHeight: 44,
    borderRadius: 10,
    backgroundColor: colors.bg,
    borderWidth: 1,
    borderColor: colors.line,
    color: colors.text,
    paddingHorizontal: 12,
    fontSize: 15,
  },
  presets: { flexDirection: 'row', flexWrap: 'wrap', gap: 4 },
  preset: {
    minHeight: 34,
    paddingHorizontal: 9,
    borderRadius: 8,
    backgroundColor: colors.panelAlt,
    borderWidth: 1,
    borderColor: colors.line,
    justifyContent: 'center',
  },
  presetText: { color: colors.text, fontSize: 12, fontWeight: '700' },
  mineRow: { flexDirection: 'row', alignItems: 'center', gap: 6 },
  cancel: { minHeight: 44, minWidth: 56, alignItems: 'center', justifyContent: 'center' },
});
