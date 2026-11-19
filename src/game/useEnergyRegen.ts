import { useEffect, useState } from 'react';

import { useGame } from '@/game/GameProvider';
import { t } from '@/i18n';
import { supabase } from '@/lib/supabase';

// Bulunduğun ilin sağlık endeksine göre 10 dakikada dolan enerji (il başına önbellekli).
const cache = new Map<number, number>();
let table: Promise<Map<number, number>> | null = null;

function regenTable() {
  table ??= Promise.resolve(supabase.from('energy_regen').select('health_index,per_10min')).then(({ data }) => {
    const m = new Map<number, number>();
    for (const r of (data as { health_index: number; per_10min: number }[] | null) ?? []) m.set(r.health_index, r.per_10min);
    if (m.size === 0) table = null;
    return m;
  });
  return table;
}

export function useEnergyRegen(): number | null {
  const { player } = useGame();
  const region = player?.region_id ?? null;
  const [rate, setRate] = useState<number | null>(region !== null ? cache.get(region) ?? null : null);
  useEffect(() => {
    if (region === null) return;
    const hit = cache.get(region);
    if (hit !== undefined) {
      setRate(hit);
      return;
    }
    let alive = true;
    Promise.all([regenTable(), supabase.from('regions').select('health_index').eq('id', region).single()]).then(([m, { data }]) => {
      const r = data ? m.get((data as { health_index: number }).health_index) : undefined;
      if (r === undefined) return;
      cache.set(region, r);
      if (alive) setRate(r);
    });
    return () => {
      alive = false;
    };
  }, [region]);
  return rate;
}

// "1 sa 20 dk" / "8 dk" / "1 dk"
export function shortDuration(ms: number) {
  const m = Math.max(1, Math.ceil(ms / 60000));
  const h = Math.floor(m / 60);
  return h > 0 ? t('{h} sa {m} dk', { h, m: m % 60 }) : t('{m} dk', { m });
}
