import type { Session } from '@supabase/supabase-js';
import { createContext, useCallback, useContext, useEffect, useMemo, useRef, useState, type ReactNode } from 'react';

import { celebrateLevel } from '@/components/Effects';
import type { PerkTraining, Player, Region } from '@/game/types';
import { t, translateError } from '@/i18n';
import { supabase } from '@/lib/supabase';
import { unregisterPush } from '@/lib/push';
import { playSound } from '@/lib/sound';

type GameState = {
  ready: boolean;
  session: Session | null;
  player: Player | null; // null: oturum var ama karakter yok
  perk: PerkTraining | null;
  region: Region | null;
  config: Record<string, number>;
  refresh: () => Promise<void>;
  signOut: () => Promise<void>;
  // Şifre sıfırlama akışında kod doğrulanınca yeni şifre ekranını göstermek için.
  needsPassword: boolean;
  setNeedsPassword: (v: boolean) => void;
  // Hesap askıya alındıysa sunucunun mesajı (oyun yerine gösterilir)
  blocked: string | null;
};

const GameContext = createContext<GameState | null>(null);

// Veritabanı hata mesajlarını oyuncuya gösterilecek metne çevirir.
export function errorText(e: unknown): string {
  const msg = typeof e === 'object' && e && 'message' in e ? String((e as { message: unknown }).message) : String(e);
  // Teknik veritabanı/ağ hataları oyuncuya anlaşılır bir cümleyle gösterilir.
  if (/deadlock|could not serialize|canceling statement|timeout/i.test(msg)) return t('Sunucu şu an yoğun, birkaç saniye sonra tekrar dene.');
  if (/duplicate key|unique constraint/i.test(msg)) return t('Bu işlem az önce yapılmış. Sayfayı yenile.');
  if (/Failed to fetch|Network request failed|NetworkError/i.test(msg)) return t('İnternet bağlantını kontrol et.');
  return translateError(msg || t('Bir hata oluştu, tekrar dene.'));
}

export function GameProvider({ children }: { children: ReactNode }) {
  const [ready, setReady] = useState(false);
  const [session, setSession] = useState<Session | null>(null);
  const [player, setPlayer] = useState<Player | null>(null);
  const lastLevel = useRef(0);
  const [perk, setPerk] = useState<PerkTraining | null>(null);
  const [region, setRegion] = useState<Region | null>(null);
  const [config, setConfig] = useState<Record<string, number>>({});
  const [needsPassword, setNeedsPassword] = useState(false);
  const [blocked, setBlocked] = useState<string | null>(null);

  const refresh = useCallback(async () => {
    const { data: s } = await supabase.auth.getSession();
    if (!s.session) {
      setPlayer(null);
      return;
    }
    const { data, error } = await supabase.rpc('get_me');
    if (error && error.message.startsWith('hesabın askıya alındı')) {
      setBlocked(error.message);
      setPlayer(null);
      return;
    }
    setBlocked(null);
    if (error || !data) {
      // "oyuncu bulunamadı": oturum açık ama karakter henüz oluşturulmamış.
      setPlayer(null);
      setPerk(null);
      return;
    }
    const me = data as Player;
    // Seviye atlayınca fanfar
    if (lastLevel.current && me && me.level > lastLevel.current) {
      playSound('levelup');
      celebrateLevel(me.level);
    }
    lastLevel.current = me?.level ?? 0;
    setPlayer(me);
    const [{ data: t }, { data: r }] = await Promise.all([
      supabase.from('perk_training').select('perk,target_level,paid_with,started_at,ends_at').maybeSingle(),
      supabase.from('regions').select('id,name,is_starter,health_index,education_index').eq('id', me.region_id).single(),
    ]);
    setPerk((t as PerkTraining | null) ?? null);
    setRegion((r as Region | null) ?? null);
  }, []);

  useEffect(() => {
    let alive = true;
    (async () => {
      const { data } = await supabase.auth.getSession();
      if (!alive) return;
      setSession(data.session);
      if (data.session) {
        const { data: cfg } = await supabase.from('game_config').select('key,value');
        setConfig(Object.fromEntries((cfg ?? []).map((c: { key: string; value: number }) => [c.key, Number(c.value)])));
        await refresh();
      }
      setReady(true);
    })();
    const { data: sub } = supabase.auth.onAuthStateChange((_event, s) => {
      setSession(s);
      if (s) {
        supabase
          .from('game_config')
          .select('key,value')
          .then(({ data: cfg }) =>
            setConfig(Object.fromEntries((cfg ?? []).map((c: { key: string; value: number }) => [c.key, Number(c.value)]))),
          );
        refresh();
      } else {
        setPlayer(null);
        setPerk(null);
      }
    });
    return () => {
      alive = false;
      sub.subscription.unsubscribe();
    };
  }, [refresh]);

  const signOut = useCallback(async () => {
    await unregisterPush().catch(() => {});
    await supabase.auth.signOut();
  }, []);

  const value = useMemo(
    () => ({ ready, session, player, perk, region, config, refresh, signOut, needsPassword, setNeedsPassword, blocked }),
    [ready, session, player, perk, region, config, refresh, signOut, needsPassword, blocked],
  );
  return <GameContext.Provider value={value}>{children}</GameContext.Provider>;
}

export function useGame() {
  const ctx = useContext(GameContext);
  if (!ctx) throw new Error('useGame, GameProvider içinde kullanılmalı');
  return ctx;
}

export function isPremium(p: Player | null) {
  return !!p?.premium_until && new Date(p.premium_until).getTime() > Date.now();
}
