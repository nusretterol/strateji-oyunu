import type { Wallet } from '@/components/TopBar';

// Faz 1'de bu kanca Supabase'deki players tablosundan canlı okuyacak (Realtime abonesi).
// Şimdilik ekranların çizilebilmesi için örnek değer döndürüyor.
export function useWallet(): Wallet {
  return { energy: 182, energyMax: 300, money: 12_400_000, gold: 1250 };
}
