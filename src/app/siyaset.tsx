import { useFocusEffect } from 'expo-router';
import { useCallback, useState } from 'react';
import { ActivityIndicator, Pressable, ScrollView, StyleSheet, Text, TextInput, View } from 'react-native';

import { Screen } from '@/components/Screen';
import { Toast, type ToastMsg } from '@/components/Toast';
import { GameButton, Panel, PanelTitle } from '@/components/ui';
import { devColor } from '@/game/devScore';
import { formatGold } from '@/game/format';
import { errorText, useGame } from '@/game/GameProvider';
import { resourceNames, type ResourceKey } from '@/game/types';
import { formatDuration, useNow } from '@/game/useNow';
import { supabase } from '@/lib/supabase';
import { colors, radius } from '@/theme';

type Law = {
  id: number;
  kind: LawKind;
  title: string;
  status: 'voting' | 'passed' | 'rejected' | 'failed';
  note: string | null;
  yes: number;
  no: number;
  ends_at: string;
  proposer: string | null;
  my_vote: boolean | null;
};
type LawKind = 'war' | 'tax' | 'build' | 'develop' | 'transfer';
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
  kind: 'parliament' | 'president';
  ends_at: string;
  my_vote: string | null;
  i_am_candidate: boolean;
  turnout: number;
  candidates: { id: string; nickname: string; level: number; party: string | null }[];
};
type Party = { id: number; name: string; color: string; description: string | null; leader: string | null; members: number; seats: number };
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
  } | null;
  can_legislate: boolean;
  seats_total: number;
  parliament: { party: string; color: string; deputies: string[]; seats: number }[];
  parties: Party[];
  my_party: {
    id: number;
    name: string;
    is_leader: boolean;
    members: { nickname: string; level: number; leader: boolean; deputy: boolean }[];
  } | null;
  party_create_gold: number;
  elections: Election[];
  last_results: { kind: Election['kind']; finished_at: string; result: { party?: string; candidate?: string; votes: number; seats?: number; winner?: boolean }[] | null }[];
  laws: Law[];
  my_regions: MyRegion[];
  war_targets: { id: number; name: string; state: string | null }[];
  costs: { war_gold: number; build_gold: number; build_ore: number; develop_gold: number };
};

type Tab = 'devlet' | 'secim' | 'parti';
const tabLabels: Record<Tab, string> = { devlet: 'Devlet ve kanunlar', secim: 'Seçimler', parti: 'Partiler' };
const lawKinds: { key: LawKind; label: string }[] = [
  { key: 'war', label: 'Savaş ilanı' },
  { key: 'tax', label: 'Vergi' },
  { key: 'build', label: 'Bina' },
  { key: 'develop', label: 'Kaynak araştırması' },
  { key: 'transfer', label: 'Bütçe aktarımı' },
];
const indexNames: Record<string, string> = { health: 'Sağlık', education: 'Eğitim', military: 'Askeri', development: 'Kalkınma' };
const budgetNames: Record<string, string> = { money: 'Para', ...resourceNames };
const partyColors = ['#2EE6A6', '#FFC83D', '#4DB8FF', '#FF5A6E', '#A98BFF', '#FF8FD0', '#E0915A'];

export default function Siyaset() {
  const { player, refresh } = useGame();
  const now = useNow();
  const [tab, setTab] = useState<Tab>('devlet');
  const [data, setData] = useState<Politics | null>(null);
  const [busy, setBusy] = useState(false);
  const [toast, setToast] = useState<ToastMsg | null>(null);
  const clearToast = useCallback(() => setToast(null), []);

  const load = useCallback(async () => {
    const { data: d, error } = await supabase.rpc('politics_overview');
    if (error) {
      setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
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
    async (fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) => {
      setBusy(true);
      const { data: d, error } = await supabase.rpc(fn, args);
      setBusy(false);
      if (error) {
        setToast({ id: Date.now(), text: errorText(error), tone: 'error' });
        return false;
      }
      setToast({ id: Date.now(), text: ok(d), tone: 'reward' });
      await Promise.all([load(), refresh()]);
      return true;
    },
    [load, refresh],
  );

  if (!player) return null;
  const openVotes = data ? data.laws.filter((l) => l.status === 'voting' && data.can_legislate && l.my_vote === null).length : 0;
  const openElections = data ? data.elections.filter((e) => e.my_vote === null).length : 0;

  return (
    <View style={{ flex: 1 }}>
      <Screen
        section="siyaset"
        title="Siyaset"
        subtitle={data?.state ? `${data.state.name} · Başkan ${data.state.president ?? 'yok'}` : 'Devletsiz bölge'}>
        <View style={styles.tabs}>
          {(['devlet', 'secim', 'parti'] as const).map((t) => {
            const badge = t === 'devlet' ? openVotes : t === 'secim' ? openElections : 0;
            return (
              <Pressable
                key={t}
                accessibilityRole="tab"
                accessibilityState={{ selected: tab === t }}
                onPress={() => setTab(t)}
                style={[styles.tab, tab === t && styles.tabActive]}>
                <Text style={[styles.tabText, tab === t && { color: colors.gold }]}>
                  {tabLabels[t]}
                  {badge > 0 ? ` · ${badge}` : ''}
                </Text>
              </Pressable>
            );
          })}
        </View>

        {!data ? (
          <ActivityIndicator color={colors.gold} />
        ) : !data.state ? (
          <Panel>
            <Text style={styles.bold}>İkamet ettiğin il bir devlete bağlı değil.</Text>
            <Text style={styles.muted}>Siyasete katılmak için bir devletin iline taşınıp orada ikamet etmelisin (Harita).</Text>
          </Panel>
        ) : tab === 'devlet' ? (
          <StateTab data={data} busy={busy} now={now} run={run} />
        ) : tab === 'secim' ? (
          <ElectionTab data={data} busy={busy} now={now} run={run} />
        ) : (
          <PartyTab data={data} busy={busy} run={run} gold={player.gold} />
        )}
      </Screen>
      <Toast msg={toast} onDone={clearToast} />
    </View>
  );
}

type Run = (fn: string, args: Record<string, unknown>, ok: (d: unknown) => string) => Promise<boolean>;

function StateTab({ data, busy, now, run }: { data: Politics; busy: boolean; now: number; run: Run }) {
  const st = data.state!;
  const budget = Object.entries(st.budget).filter(([, v]) => Number(v) > 0);
  return (
    <View style={styles.cols}>
      <View style={{ width: 250, gap: 10 }}>
        <Panel style={{ borderLeftWidth: 4, borderLeftColor: st.color }}>
          <Text style={styles.title}>{st.name}</Text>
          <Text style={styles.muted}>
            Başkan {st.president ?? 'yok'}
            {st.is_president ? ' (sen)' : ''}
          </Text>
          <Text style={styles.small}>
            Başkent {st.capital ?? '—'} · {st.regions} il · {st.citizens} vatandaş · Vergi %{st.tax_pct}
          </Text>
          <Text style={styles.small}>BÜTÇE</Text>
          {budget.length === 0 ? <Text style={styles.small}>Bütçe boş</Text> : null}
          {budget.map(([k, v]) => (
            <View key={k} style={styles.rowBetween}>
              <Text style={styles.muted}>{budgetNames[k] ?? k}</Text>
              <Text style={styles.bold}>{formatGold(v)}</Text>
            </View>
          ))}
          <Text style={styles.small}>Bütçe vergiden ve devlet fabrikalarından dolar.</Text>
        </Panel>

        <Panel>
          <PanelTitle>Meclis · {data.seats_total} sandalye</PanelTitle>
          {data.parliament.length === 0 ? <Text style={styles.small}>Meclis boş. İlk meclis seçimini bekle.</Text> : null}
          <View style={styles.seatBar}>
            {data.parliament.map((p) => (
              <View key={p.party} style={{ flex: p.seats, backgroundColor: p.color }} />
            ))}
          </View>
          {data.parliament.map((p) => (
            <Text key={p.party} style={styles.small} numberOfLines={2}>
              <Text style={{ color: p.color, fontWeight: '800' }}>{p.party}</Text> · {p.seats} · {p.deputies.join(', ')}
            </Text>
          ))}
        </Panel>

        <Panel>
          <PanelTitle>İkamet</PanelTitle>
          <Text style={styles.muted}>İkamet: {data.residence?.name ?? '—'}</Text>
          <Text style={styles.small}>
            Oy ve parti hakkın ikamet ettiğin ilin devletinde. Taşınmak için Harita'da bir ile git ve "Burada ikamet et" de.
          </Text>
        </Panel>
      </View>

      <View style={{ flex: 1, gap: 10 }}>
        {data.can_legislate ? <ProposeLaw data={data} busy={busy} run={run} /> : null}
        <Panel>
          <PanelTitle>Kanunlar</PanelTitle>
          {!data.can_legislate ? (
            <Text style={styles.small}>Kanunları milletvekilleri ve başkan önerir ve oylar. Meclise girmek için partiye katıl, seçimi kazan.</Text>
          ) : null}
          {data.laws.length === 0 ? <Text style={styles.small}>Henüz kanun yok.</Text> : null}
          {data.laws.map((l) => (
            <LawCard key={l.id} law={l} canVote={data.can_legislate} busy={busy} now={now} run={run} />
          ))}
        </Panel>
      </View>
    </View>
  );
}

const statusText: Record<Law['status'], { label: string; color: string }> = {
  voting: { label: 'Oylamada', color: colors.gold },
  passed: { label: 'Kabul edildi', color: colors.friend },
  rejected: { label: 'Reddedildi', color: colors.enemy },
  failed: { label: 'Uygulanamadı', color: colors.enemy },
};

function LawCard({ law, canVote, busy, now, run }: { law: Law; canVote: boolean; busy: boolean; now: number; run: Run }) {
  const st = statusText[law.status];
  const voteDone = (s: unknown) => (s === 'passed' ? 'Kanun kabul edildi' : s === 'rejected' ? 'Kanun reddedildi' : 'Oyun kaydedildi');
  return (
    <View style={styles.law}>
      <View style={styles.rowBetween}>
        <Text style={[styles.bold, { flex: 1 }]} numberOfLines={2}>
          {law.title}
        </Text>
        <Text style={{ color: st.color, fontWeight: '800', fontSize: 12 }}>{st.label}</Text>
      </View>
      <Text style={styles.small}>
        {law.proposer ?? '—'} önerdi · Evet {law.yes} · Hayır {law.no}
        {law.status === 'voting' ? ` · ${formatDuration(new Date(law.ends_at).getTime() - now)}` : ''}
      </Text>
      {law.note ? <Text style={[styles.small, { color: colors.enemy }]}>{law.note}</Text> : null}
      {law.status === 'voting' && canVote ? (
        law.my_vote === null ? (
          <View style={{ flexDirection: 'row', gap: 6 }}>
            <GameButton style={{ flex: 1 }} label="Evet" onPress={() => run('vote_law', { p_law: law.id, p_yes: true }, voteDone)} disabled={busy} />
            <GameButton style={{ flex: 1 }} tone="enemy" label="Hayır" onPress={() => run('vote_law', { p_law: law.id, p_yes: false }, voteDone)} disabled={busy} />
          </View>
        ) : (
          <Text style={styles.small}>Oyun: {law.my_vote ? 'Evet' : 'Hayır'}</Text>
        )
      ) : null}
    </View>
  );
}

function Chip({ label, active, color = colors.gold, onPress }: { label: string; active: boolean; color?: string; onPress: () => void }) {
  return (
    <Pressable
      accessibilityRole="radio"
      accessibilityState={{ selected: active }}
      onPress={onPress}
      style={[styles.chip, active && { borderColor: color, backgroundColor: colors.panelAlt }]}>
      <Text style={[styles.chipText, { color: active ? color : colors.muted }]} numberOfLines={1}>
        {label}
      </Text>
    </Pressable>
  );
}

function ProposeLaw({ data, busy, run }: { data: Politics; busy: boolean; run: Run }) {
  const [kind, setKind] = useState<LawKind>('tax');
  const [region, setRegion] = useState<number | null>(null);
  const [pct, setPct] = useState(data.state?.tax_pct ?? 10);
  const [index, setIndex] = useState<'health' | 'education' | 'military' | 'development'>('health');
  const [resource, setResource] = useState<ResourceKey>('gold');
  const [nickname, setNickname] = useState('');
  const [item, setItem] = useState('gold');
  const [amount, setAmount] = useState(10);

  const regionList = kind === 'war' ? data.war_targets.map((t) => ({ id: t.id, name: `${t.name} · ${t.state ?? 'devletsiz'}`, score: 0 })) : data.my_regions.map((r) => ({ id: r.id, name: r.name, score: r.dev_score }));
  const sel = data.my_regions.find((r) => r.id === region);
  const nextLevel = sel ? Number(sel[index]) + 1 : 0;
  const nextRes = sel ? (sel.resources?.[resource] ?? 0) + 1 : 0;

  let cost = '';
  if (kind === 'war') cost = `Bütçeden ${data.costs.war_gold} altın`;
  if (kind === 'build' && sel) cost = `Bütçeden ${formatGold(data.costs.build_gold * nextLevel)} altın + ${formatGold(data.costs.build_ore * nextLevel)} cevher · ${indexNames[index]} ${nextLevel - 1} → ${nextLevel}`;
  if (kind === 'develop' && sel) cost = `Bütçeden ${formatGold(data.costs.develop_gold * nextRes)} altın · ${resourceNames[resource]} ${nextRes - 1} → ${nextRes}`;

  function submit() {
    const params: Record<string, unknown> =
      kind === 'tax'
        ? { pct }
        : kind === 'war'
          ? { region_id: region }
          : kind === 'build'
            ? { region_id: region, index }
            : kind === 'develop'
              ? { region_id: region, resource }
              : { nickname, item, amount };
    run('propose_law', { p_kind: kind, p_params: params }, () => 'Kanun önerildi, oylamada');
  }

  return (
    <Panel>
      <PanelTitle>Kanun öner</PanelTitle>
      <View style={styles.chips}>
        {lawKinds.map((k) => (
          <Chip key={k.key} label={k.label} active={kind === k.key} onPress={() => setKind(k.key)} />
        ))}
      </View>

      {kind === 'tax' ? (
        <View style={styles.chips}>
          {[0, 5, 10, 15, 20, 25, 30, 40, 50].map((v) => (
            <Chip key={v} label={`%${v}`} active={pct === v} onPress={() => setPct(v)} />
          ))}
        </View>
      ) : null}

      {kind === 'war' || kind === 'build' || kind === 'develop' ? (
        regionList.length === 0 ? (
          <Text style={styles.small}>{kind === 'war' ? 'Saldırılabilecek komşu il yok (başka devlet olmalı).' : 'İl yok.'}</Text>
        ) : (
          <ScrollView horizontal showsHorizontalScrollIndicator={false} contentContainerStyle={{ gap: 6 }}>
            {regionList.map((r) => (
              <Chip key={r.id} label={r.name} active={region === r.id} color={kind === 'war' ? colors.enemy : devColor(r.score)} onPress={() => setRegion(r.id)} />
            ))}
          </ScrollView>
        )
      ) : null}

      {kind === 'build' ? (
        <View style={styles.chips}>
          {(['health', 'education', 'military', 'development'] as const).map((k) => (
            <Chip key={k} label={`${indexNames[k]}${sel ? ` ${sel[k]}` : ''}`} active={index === k} onPress={() => setIndex(k)} />
          ))}
        </View>
      ) : null}

      {kind === 'develop' ? (
        <View style={styles.chips}>
          {(['gold', 'oil', 'ore', 'uranium', 'diamonds'] as const).map((k) => (
            <Chip key={k} label={`${resourceNames[k]}${sel ? ` ${sel.resources?.[k] ?? 0}` : ''}`} active={resource === k} onPress={() => setResource(k)} />
          ))}
        </View>
      ) : null}

      {kind === 'transfer' ? (
        <>
          <TextInput
            accessibilityLabel="Oyuncu adı"
            value={nickname}
            onChangeText={setNickname}
            placeholder="Oyuncu adı"
            placeholderTextColor={colors.faint}
            autoCapitalize="none"
            style={styles.input}
          />
          <View style={styles.chips}>
            {['gold', 'money', 'oil', 'ore', 'uranium'].map((k) => (
              <Chip key={k} label={budgetNames[k]} active={item === k} onPress={() => setItem(k)} />
            ))}
          </View>
          <View style={styles.chips}>
            {(item === 'gold' ? [1, 5, 10, 50, 100] : [100, 1000, 10000, 100000]).map((v) => (
              <Chip key={v} label={formatGold(v)} active={amount === v} onPress={() => setAmount(v)} />
            ))}
          </View>
        </>
      ) : null}

      {cost ? <Text style={styles.small}>{cost}</Text> : null}
      <GameButton
        tone="gold"
        label="Öner (evet oyunla)"
        onPress={submit}
        disabled={busy || ((kind === 'war' || kind === 'build' || kind === 'develop') && !region) || (kind === 'transfer' && nickname.trim().length < 3)}
      />
    </Panel>
  );
}

function ElectionTab({ data, busy, now, run }: { data: Politics; busy: boolean; now: number; run: Run }) {
  return (
    <View style={styles.cols}>
      <View style={{ flex: 1, gap: 10 }}>
        {data.elections.length === 0 ? (
          <Panel>
            <Text style={styles.muted}>Şu an açık seçim yok. Sonraki seçim zamanı gelince burada açılır.</Text>
          </Panel>
        ) : null}
        {data.elections.map((e) => (
          <Panel key={e.id}>
            <PanelTitle right={<Text style={[styles.bold, { color: colors.gold }]}>{formatDuration(new Date(e.ends_at).getTime() - now)}</Text>}>
              {e.kind === 'parliament' ? 'Meclis seçimi' : 'Başkanlık seçimi'}
            </PanelTitle>
            <Text style={styles.small}>{e.turnout} oy kullanıldı · oylar gizli, sonuç seçim bitince açıklanır</Text>
            {e.kind === 'parliament' ? (
              data.parties.length === 0 ? (
                <Text style={styles.small}>Henüz parti yok. Partiler sekmesinden kur.</Text>
              ) : (
                data.parties.map((p) => (
                  <View key={p.id} style={styles.voteRow}>
                    <View style={[styles.dot, { backgroundColor: p.color }]} />
                    <Text style={[styles.bold, { flex: 1 }]} numberOfLines={1}>
                      {p.name}
                    </Text>
                    <Text style={styles.small}>{p.members} üye</Text>
                    {e.my_vote === null ? (
                      <GameButton label="Oy ver" onPress={() => run('vote_election', { p_election: e.id, p_party: p.id }, () => `${p.name} partisine oy verdin`)} disabled={busy} />
                    ) : e.my_vote === String(p.id) ? (
                      <Text style={{ color: colors.friend, fontWeight: '800' }}>Oyun ✓</Text>
                    ) : null}
                  </View>
                ))
              )
            ) : (
              <>
                {e.candidates.length === 0 ? <Text style={styles.small}>Henüz aday yok.</Text> : null}
                {e.candidates.map((c) => (
                  <View key={c.id} style={styles.voteRow}>
                    <Text style={[styles.bold, { flex: 1 }]} numberOfLines={1}>
                      {c.nickname} <Text style={styles.small}>Sv {c.level}{c.party ? ` · ${c.party}` : ''}</Text>
                    </Text>
                    {e.my_vote === null ? (
                      <GameButton label="Oy ver" onPress={() => run('vote_election', { p_election: e.id, p_candidate: c.id }, () => `${c.nickname} adayına oy verdin`)} disabled={busy} />
                    ) : e.my_vote === c.id ? (
                      <Text style={{ color: colors.friend, fontWeight: '800' }}>Oyun ✓</Text>
                    ) : null}
                  </View>
                ))}
                {!e.i_am_candidate ? (
                  <GameButton tone="gold" label="Aday ol" onPress={() => run('register_candidate', { p_election: e.id }, () => 'Adaylığın alındı')} disabled={busy} />
                ) : (
                  <Text style={styles.small}>Adaysın.</Text>
                )}
              </>
            )}
          </Panel>
        ))}
      </View>
      <Panel style={{ width: 250 }}>
        <PanelTitle>Son sonuçlar</PanelTitle>
        {data.last_results.length === 0 ? <Text style={styles.small}>Henüz seçim sonuçlanmadı.</Text> : null}
        {data.last_results.map((r, i) => (
          <View key={i} style={{ gap: 2 }}>
            <Text style={styles.bold}>{r.kind === 'parliament' ? 'Meclis' : 'Başkanlık'}</Text>
            {(r.result ?? []).length === 0 ? <Text style={styles.small}>Oy kullanılmadı.</Text> : null}
            {(r.result ?? []).map((x, j) => (
              <Text key={j} style={styles.small}>
                {x.party ?? x.candidate} · {x.votes} oy{x.seats !== undefined ? ` · ${x.seats} sandalye` : ''}
                {x.winner ? ' · kazandı' : ''}
              </Text>
            ))}
          </View>
        ))}
      </Panel>
    </View>
  );
}

function PartyTab({ data, busy, run, gold }: { data: Politics; busy: boolean; run: Run; gold: number }) {
  const [name, setName] = useState('');
  const [desc, setDesc] = useState('');
  const [color, setColor] = useState(partyColors[0]);

  if (data.my_party) {
    const mp = data.my_party;
    return (
      <View style={styles.cols}>
        <Panel style={{ flex: 1 }}>
          <PanelTitle>{mp.name}</PanelTitle>
          {mp.members.map((m) => (
            <Text key={m.nickname} style={styles.muted}>
              {m.nickname} · Sv {m.level}
              {m.leader ? ' · başkan' : ''}
              {m.deputy ? ' · milletvekili' : ''}
            </Text>
          ))}
          <Text style={styles.small}>Meclis seçiminde partin oy alırsa sandalyeler önce başkana, sonra en eski üyelere verilir.</Text>
          <Pressable accessibilityRole="button" onPress={() => run('leave_party', {}, () => 'Partiden ayrıldın')} style={{ minHeight: 40, justifyContent: 'center' }}>
            <Text style={{ color: colors.faint, fontSize: 12 }}>Partiden ayrıl</Text>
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
            <Text style={styles.muted}>Bu devlette henüz parti yok. İlk partiyi sen kur.</Text>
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
                Başkan {p.leader ?? '—'} · {p.members} üye · {p.seats} sandalye{p.description ? ` · ${p.description}` : ''}
              </Text>
            </View>
            <GameButton label="Katıl" onPress={() => run('join_party', { p_party: p.id }, () => `${p.name} partisine katıldın`)} disabled={busy} />
          </Panel>
        ))}
      </View>
      <Panel style={{ width: 260 }}>
        <PanelTitle>Parti kur</PanelTitle>
        <TextInput accessibilityLabel="Parti adı" value={name} onChangeText={setName} placeholder="Parti adı" placeholderTextColor={colors.faint} maxLength={30} style={styles.input} />
        <TextInput accessibilityLabel="Kısa açıklama" value={desc} onChangeText={setDesc} placeholder="Kısa açıklama (isteğe bağlı)" placeholderTextColor={colors.faint} maxLength={140} style={styles.input} />
        <View style={styles.chips}>
          {partyColors.map((c) => (
            <Pressable
              key={c}
              accessibilityRole="radio"
              accessibilityLabel={`Renk ${c}`}
              accessibilityState={{ selected: color === c }}
              onPress={() => setColor(c)}
              style={[styles.swatch, { backgroundColor: c }, color === c && { borderColor: colors.text }]}
            />
          ))}
        </View>
        <GameButton
          tone="gold"
          label={`Kur · ${formatGold(data.party_create_gold)} altın`}
          onPress={async () => {
            if (await run('create_party', { p_name: name, p_color: color, p_description: desc }, () => `${name.trim()} kuruldu`)) {
              setName('');
              setDesc('');
            }
          }}
          disabled={busy || name.trim().length < 3 || gold < data.party_create_gold}
        />
      </Panel>
    </View>
  );
}

function PartyList({ parties }: { parties: Party[] }) {
  return (
    <Panel style={{ width: 260 }}>
      <PanelTitle>Devletteki partiler</PanelTitle>
      {parties.map((p) => (
        <View key={p.id} style={styles.voteRow}>
          <View style={[styles.dot, { backgroundColor: p.color }]} />
          <Text style={[styles.muted, { flex: 1 }]} numberOfLines={1}>
            {p.name}
          </Text>
          <Text style={styles.small}>
            {p.members} üye · {p.seats} sandalye
          </Text>
        </View>
      ))}
    </Panel>
  );
}

const styles = StyleSheet.create({
  cols: { flexDirection: 'row', gap: 10, alignItems: 'flex-start' },
  tabs: { flexDirection: 'row', gap: 6 },
  tab: { minHeight: 40, paddingHorizontal: 14, borderRadius: radius.pill, borderWidth: 2, borderColor: colors.line, justifyContent: 'center' },
  tabActive: { borderColor: colors.gold, backgroundColor: colors.panel },
  tabText: { color: colors.muted, fontWeight: '800', fontSize: 13 },
  title: { color: colors.text, fontSize: 18, fontWeight: '800' },
  bold: { color: colors.text, fontSize: 14, fontWeight: '700' },
  muted: { color: colors.muted, fontSize: 12 },
  small: { color: colors.faint, fontSize: 11 },
  rowBetween: { flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', gap: 6 },
  seatBar: { height: 12, borderRadius: 6, overflow: 'hidden', flexDirection: 'row', backgroundColor: colors.line },
  law: { backgroundColor: colors.panelAlt, borderRadius: 12, padding: 10, gap: 4 },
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
  voteRow: { flexDirection: 'row', alignItems: 'center', gap: 8, minHeight: 44 },
  dot: { width: 12, height: 12, borderRadius: 6 },
  swatch: { width: 34, height: 34, borderRadius: 17, borderWidth: 3, borderColor: 'transparent' },
});
