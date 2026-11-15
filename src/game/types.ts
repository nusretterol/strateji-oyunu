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
};

export type PerkTraining = {
  perk: 'strength' | 'education' | 'endurance';
  target_level: number;
  paid_with: 'money' | 'gold';
  started_at: string;
  ends_at: string;
};

export type Region = { id: number; name: string; is_starter: boolean; health_index: number; education_index: number };

export const perkNames: Record<PerkTraining['perk'], string> = {
  strength: 'Güç',
  education: 'Eğitim',
  endurance: 'Dayanıklılık',
};

export type ResourceKey = 'gold' | 'oil' | 'ore' | 'uranium' | 'diamonds';

export const resourceNames: Record<ResourceKey, string> = {
  gold: 'Altın',
  oil: 'Petrol',
  ore: 'Cevher',
  uranium: 'Uranyum',
  diamonds: 'Elmas',
};

export const resourceUnits: Record<ResourceKey, string> = {
  gold: 'altın',
  oil: 'varil',
  ore: 'ton',
  uranium: 'gr',
  diamonds: 'karat',
};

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
export type MyFactory = { id: number; name: string; resource: ResourceKey; level: number; wage_pct: number; region: string; workers: number };
export type Economy = {
  region: { id: number; name: string };
  tax_pct: number;
  employed_factory_id: number | null;
  resources: RegionResource[];
  factories: FactoryRow[];
  storage: { resource: ResourceKey; amount: number }[];
  my_factories: MyFactory[];
};
