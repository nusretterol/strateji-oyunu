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
