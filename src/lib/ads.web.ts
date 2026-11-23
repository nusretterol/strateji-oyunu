// Web'de AdMob yok: reklam düğmeleri gizlenir.
export function adsAvailable() {
  return false;
}
export function newNonce() {
  return `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`;
}
export type AdResult = 'earned' | 'closed' | 'unavailable';
export async function showRewarded(_opts: { userId: string; customData: string }): Promise<AdResult> {
  return 'unavailable';
}
