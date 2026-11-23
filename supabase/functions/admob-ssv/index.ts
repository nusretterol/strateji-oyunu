// AdMob ödüllü reklam sunucu doğrulaması (SSV).
// Google reklam bitince bu adrese imzalı bir GET isteği gönderir. İmza Google'ın açık anahtarıyla doğrulanır;
// geçerliyse ödül veritabanında verilir (aynı işlem iki kez sayılmaz). JWT doğrulaması kapalıdır (verify_jwt = false).
import { createClient } from 'npm:@supabase/supabase-js@2';

const KEYS_URL = 'https://www.gstatic.com/admob/reward/verifier-keys.json';
let keyCache: { at: number; keys: Map<string, CryptoKey> } | null = null;

function b64ToBytes(s: string) {
  const b64 = s.replace(/-/g, '+').replace(/_/g, '/') + '==='.slice((s.length + 3) % 4);
  return Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
}

async function keys() {
  if (keyCache && Date.now() - keyCache.at < 6 * 3600 * 1000) return keyCache.keys;
  const res = await fetch(KEYS_URL);
  const json = (await res.json()) as { keys: { keyId: number; base64: string }[] };
  const map = new Map<string, CryptoKey>();
  for (const k of json.keys) {
    map.set(
      String(k.keyId),
      await crypto.subtle.importKey('spki', b64ToBytes(k.base64), { name: 'ECDSA', namedCurve: 'P-256' }, false, ['verify']),
    );
  }
  keyCache = { at: Date.now(), keys: map };
  return map;
}

// Google imzası DER biçiminde; WebCrypto r||s (64 bayt) bekler
function derToRaw(der: Uint8Array) {
  let i = 2;
  if (der[1] & 0x80) i += der[1] & 0x7f;
  const read = () => {
    if (der[i] !== 0x02) throw new Error('bad der');
    const len = der[i + 1];
    let v = der.slice(i + 2, i + 2 + len);
    i += 2 + len;
    while (v.length > 32 && v[0] === 0) v = v.slice(1);
    const out = new Uint8Array(32);
    out.set(v, 32 - v.length);
    return out;
  };
  const r = read();
  const s = read();
  const raw = new Uint8Array(64);
  raw.set(r, 0);
  raw.set(s, 32);
  return raw;
}

Deno.serve(async (req) => {
  const url = new URL(req.url);
  const query = url.search.slice(1);
  const sigAt = query.indexOf('&signature=');
  // AdMob panelindeki "URL'yi doğrula" isteği imzasız gelir: 200 dön
  if (sigAt < 0) return new Response('ok');
  const message = new TextEncoder().encode(query.slice(0, sigAt));
  const params = url.searchParams;
  const signature = params.get('signature') ?? '';
  const keyId = params.get('key_id') ?? '';
  try {
    const key = (await keys()).get(keyId);
    if (!key) return new Response('unknown key', { status: 400 });
    const ok = await crypto.subtle.verify({ name: 'ECDSA', hash: 'SHA-256' }, key, derToRaw(b64ToBytes(signature)), message);
    if (!ok) return new Response('bad signature', { status: 400 });
  } catch (_e) {
    return new Response('bad signature', { status: 400 });
  }
  const user = params.get('user_id');
  const custom = params.get('custom_data');
  const tx = params.get('transaction_id');
  if (!user || !custom || !tx) return new Response('ok');
  const db = createClient(Deno.env.get('SUPABASE_URL')!, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, {
    auth: { persistSession: false },
  });
  const { data, error } = await db.rpc('ssv_grant_ad_reward', { p_user: user, p_custom: custom, p_tx: tx });
  if (error) return new Response('db error', { status: 500 });
  return new Response(JSON.stringify(data), { headers: { 'Content-Type': 'application/json' } });
});
