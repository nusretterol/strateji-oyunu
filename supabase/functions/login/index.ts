// Kullanıcı adı (veya e-posta) + şifre ile giriş.
// E-posta adresi istemciye hiç dönmez; kullanıcı adından e-postaya çeviri sunucuda yapılır.
// Kullanıcı adı başına 15 dakikada 5 hatalı denemeden sonra giriş geçici olarak kilitlenir.
import { createClient } from 'npm:@supabase/supabase-js@2';

const cors = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

const MAX_FAILS = 5;
const WINDOW_MS = 15 * 60 * 1000;

function reply(status: number, body: Record<string, unknown>) {
  return new Response(JSON.stringify(body), { status, headers: { ...cors, 'Content-Type': 'application/json' } });
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: cors });
  if (req.method !== 'POST') return reply(405, { error: 'Yalnızca POST' });

  let login = '';
  let password = '';
  try {
    const body = await req.json();
    login = String(body.login ?? '').trim().toLowerCase();
    password = String(body.password ?? '');
  } catch {
    return reply(400, { error: 'Geçersiz istek' });
  }
  if (login.length < 3 || login.length > 254 || password.length < 8 || password.length > 72) {
    return reply(401, { error: 'Kullanıcı adı veya şifre hatalı.' });
  }

  const url = Deno.env.get('SUPABASE_URL')!;
  const admin = createClient(url, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!, { auth: { persistSession: false } });
  const anon = createClient(url, Deno.env.get('SUPABASE_ANON_KEY')!, { auth: { persistSession: false } });

  const since = new Date(Date.now() - WINDOW_MS).toISOString();
  const { count } = await admin
    .from('login_attempts')
    .select('id', { count: 'exact', head: true })
    .eq('login_key', login)
    .eq('success', false)
    .gte('attempted_at', since);
  if ((count ?? 0) >= MAX_FAILS) {
    return reply(429, { error: 'Çok fazla hatalı deneme. 15 dakika sonra tekrar dene ya da şifreni sıfırla.' });
  }

  let email: string | null = null;
  if (login.includes('@')) {
    email = login;
  } else {
    const { data: p } = await admin.from('players').select('id').eq('nickname_lower', login).maybeSingle();
    if (p?.id) {
      const { data: u } = await admin.auth.admin.getUserById(p.id);
      email = u?.user?.email ?? null;
    }
  }

  let session: { access_token: string; refresh_token: string } | null = null;
  if (email) {
    const { data, error } = await anon.auth.signInWithPassword({ email, password });
    if (!error && data.session) {
      session = { access_token: data.session.access_token, refresh_token: data.session.refresh_token };
    }
  }

  await admin.from('login_attempts').insert({ login_key: login, success: !!session });
  if (!session) return reply(401, { error: 'Kullanıcı adı veya şifre hatalı.' });
  return reply(200, session);
});
