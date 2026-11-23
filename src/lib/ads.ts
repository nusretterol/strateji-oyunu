import { TurboModuleRegistry } from "react-native";

// Ödüllü reklam (AdMob). Reklam modülü yalnız yeni APK'da var; eski APK'da ve web'de reklam düğmeleri gizlenir.
// Ödülü sunucu verir: reklam bitince claim_ad_reward çağrılır (beta), canlıda AdMob sunucu doğrulaması (admob-ssv).

const REWARDED_UNIT = "ca-app-pub-4498493197086143/6282150859";

type AdsLib = typeof import("react-native-google-mobile-ads");
let lib: AdsLib | null | undefined;
let ready: Promise<boolean> | null = null;

function getLib(): AdsLib | null {
  if (lib !== undefined) return lib;
  try {
    lib = TurboModuleRegistry.get("RNGoogleMobileAdsModule")
      ? (require("react-native-google-mobile-ads") as AdsLib)
      : null;
  } catch {
    lib = null;
  }
  return lib;
}

export function adsAvailable() {
  return getLib() !== null;
}

// AB kullanıcılarına Google'ın onay penceresi, sonra SDK başlatma (bir kez)
function init(): Promise<boolean> {
  const l = getLib();
  if (!l) return Promise.resolve(false);
  ready ??= (async () => {
    try {
      await l.AdsConsent.gatherConsent();
    } catch {
      // Onay penceresi açılamazsa reklam yine kişiselleştirilmemiş gösterilebilir
    }
    try {
      await l.default().initialize();
      return true;
    } catch {
      ready = null;
      return false;
    }
  })();
  return ready;
}

export function newNonce() {
  return `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 10)}`;
}

export type AdResult = "earned" | "closed" | "unavailable";

// Ödüllü reklamı yükleyip gösterir. Gerçek reklam gelmezse (uygulama mağazada değilken sık olur) test reklamı dener.
export async function showRewarded(opts: {
  userId: string;
  customData: string;
}): Promise<AdResult> {
  const l = getLib();
  if (!l || !(await init())) return "unavailable";
  const tryUnit = (unit: string) =>
    new Promise<AdResult | "failed">((resolve) => {
      const ad = l.RewardedAd.createForAdRequest(unit, {
        serverSideVerificationOptions: {
          userId: opts.userId,
          customData: opts.customData,
        },
      });
      let earned = false;
      const subs = [
        ad.addAdEventListener(l.RewardedAdEventType.LOADED, () => {
          ad.show().catch(() => done("failed"));
        }),
        ad.addAdEventListener(l.RewardedAdEventType.EARNED_REWARD, () => {
          earned = true;
        }),
        ad.addAdEventListener(l.AdEventType.CLOSED, () =>
          done(earned ? "earned" : "closed"),
        ),
        ad.addAdEventListener(l.AdEventType.ERROR, () => done("failed")),
      ];
      const timer = setTimeout(() => done("failed"), 20000);
      function done(r: AdResult | "failed") {
        clearTimeout(timer);
        subs.forEach((u) => u());
        resolve(r);
      }
      ad.load();
    });
  const real = await tryUnit(__DEV__ ? l.TestIds.REWARDED : REWARDED_UNIT);
  if (real !== "failed") return real;
  const test = await tryUnit(l.TestIds.REWARDED);
  return test === "failed" ? "unavailable" : test;
}
