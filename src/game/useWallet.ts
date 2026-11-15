import type { Wallet } from '@/components/TopBar';
import { isPremium, useGame } from '@/game/GameProvider';

// Üst çubuktaki enerji / para / altın. Veriler get_me() sonucundan gelir.
export function useWallet(): Wallet {
  const { player, config } = useGame();
  const energyMax = isPremium(player) ? config.energy_max_premium ?? 300 : config.energy_max ?? 200;
  return {
    energy: player?.energy ?? 0,
    energyMax,
    money: Number(player?.money ?? 0),
    gold: Number(player?.gold ?? 0),
  };
}
