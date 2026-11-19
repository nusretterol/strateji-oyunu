import { t } from '@/i18n';

// Veritabanındaki public.players satırının istemcideki karşılığı (get_me() dönüşü).
export type Player = {
  id: string;
  nickname: string;
  level: number;
  xp: number;
  strength: number;
  education: number;
  endurance: number;
  energy: number;
  energy_updated_at: string;
  money: number;
  gold: number;
  premium_until: string | null;
  home_region_id: number;
  region_id: number;
  factory_id: number | null;
  work_exp: number;
  travel_to: number | null;
  travel_started_at: string | null;
  travel_arrives_at: string | null;
  role: 'player' | 'moderator' | 'admin';
  muted_until: string | null;
  auto_work: boolean;
  auto_work_at?: string | null;
  auto_work_note?: string | null;
};

export type PerkTraining = {
  perk: 'strength' | 'education' | 'endurance';
  target_level: number;
  paid_with: 'money' | 'gold';
  started_at: string;
  ends_at: string;
};

export type Region = { id: number; name: string; is_starter: boolean; health_index: number; education_index: number };

export const perkNames: Record<PerkTraining['perk'], string> = translated({
  strength: 'Güç',
  education: 'Eğitim',
  endurance: 'Dayanıklılık',
});

export type ResourceKey = 'gold' | 'oil' | 'ore' | 'uranium' | 'diamonds' | 'coal' | 'gas' | WeaponKey;
export type WeaponKey = 'tanks' | 'aircraft' | 'missiles';

export const resourceNames: Record<ResourceKey, string> = translated({
  gold: 'Altın',
  oil: 'Petrol',
  ore: 'Cevher',
  uranium: 'Uranyum',
  diamonds: 'Elmas',
  coal: 'Kömür',
  gas: 'Doğalgaz',
  tanks: 'Tank',
  aircraft: 'Uçak',
  missiles: 'Füze',
});

export const resourceUnits: Record<ResourceKey, string> = translated({
  gold: 'altın',
  oil: 'varil',
  ore: 'ton',
  uranium: 'gr',
  diamonds: 'karat',
  coal: 'ton',
  gas: 'm³',
  tanks: 'adet',
  aircraft: 'adet',
  missiles: 'adet',
});

// economy_overview() dönüşü
export type RegionResource = { key: ResourceKey; name: string; unit_value: number; idx: number; reserve: number; reserve_max: number };
export type FactoryRow = {
  id: number;
  name: string;
  resource: ResourceKey;
  level: number;
  wage_pct: number;
  is_state: boolean;
  is_own: boolean;
  owner: string | null;
  workers: number;
  per10_units: number;
  per10_wage: number; // altın madeninde altın, diğerlerinde para
};
export type MyFactory = {
  id: number;
  name: string;
  resource: ResourceKey;
  level: number;
  wage_pct: number;
  region: string;
  workers: number;
  upgrade_until?: string | null;
};
export type Economy = {
  region: { id: number; name: string };
  tax_pct: number;
  employed_factory_id: number | null;
  resources: RegionResource[];
  factories: FactoryRow[];
  storage: { resource: ResourceKey; amount: number }[];
  my_factories: MyFactory[];
};

// region_info() dönüşü
export type RegionInfo = {
  id: number;
  name: string;
  state: string | null;
  is_capital: boolean;
  indexes: { health: number; education: number; military: number; development: number };
  resources: { key: ResourceKey; idx: number }[];
  factories: number;
  present: number;
  residents: number;
  neighbors: string[];
  travel: { km: number; seconds: number; money: number; fee?: number; blocked?: boolean };
  governor?: string | null;
  autonomy?: string | null;
  budget?: Record<string, number>;
  state_id: number | null;
  dev_score: number;
  war_id: number | null;
  can_attack: boolean;
  can_revolt: boolean;
};

// wars_overview() dönüşü
export type WeaponInfo = {
  key: WeaponKey;
  name: string;
  damage: number;
  cost_oil: number;
  cost_ore: number;
  cost_uranium: number;
  cost_money: number;
  have: number;
};
export type WarRow = {
  id: number;
  kind: 'training' | 'attack' | 'revolution';
  region: string | null;
  region_id: number | null;
  attacker: string | null;
  defender: string | null;
  ends_at: string | null;
  attacker_damage: number;
  defender_damage: number;
  my_attacker: number;
  my_defender: number;
};
export type FinishedWar = {
  id: number;
  kind: WarRow['kind'];
  region: string | null;
  attacker: string | null;
  defender: string | null;
  winner: 'attacker' | 'defender';
  finished_at: string;
  attacker_damage: number;
  defender_damage: number;
};
export type WarsOverview = {
  my_state: { id: number; name: string } | null;
  damage_per_10: number;
  weapons: WeaponInfo[];
  active: WarRow[];
  recent: FinishedWar[];
};

// Ad haritaları okunurken geçerli dile çevrilir (Türkçe değer kaynak metindir).
function translated<T extends Record<string, string>>(base: T): T {
  return new Proxy(base, { get: (o, k) => (typeof k === 'string' && k in o ? t(o[k as keyof T]) : undefined) }) as T;
}
