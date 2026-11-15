-- Kullanıcı adı + şifre ile giriş.
-- Takma ad (nickname) aynı zamanda kullanıcı adıdır; büyük/küçük harf farkı gözetmeden benzersizdir.

alter table public.players
  add column nickname_lower text generated always as (lower(nickname)) stored;

alter table public.players
  add constraint players_nickname_lower_key unique (nickname_lower);

alter table public.players
  add constraint players_nickname_format check (nickname ~ '^[A-Za-z0-9_çğıöşüÇĞİÖŞÜ]{3,20}$');

-- Giriş denemeleri: kaba kuvvet denemelerine karşı kullanıcı adı başına kilit.
-- Yalnızca sunucudaki giriş fonksiyonu (service_role) okur ve yazar.
create table public.login_attempts (
  id bigint generated always as identity primary key,
  login_key text not null,
  success boolean not null,
  attempted_at timestamptz not null default now()
);
create index login_attempts_key_time_idx on public.login_attempts (login_key, attempted_at desc);
alter table public.login_attempts enable row level security;
revoke all on public.login_attempts from anon, authenticated;

-- Kayıt sırasında kullanıcı adının uygun olup olmadığını kontrol eder.
create or replace function public.username_available(p_username text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_username ~ '^[A-Za-z0-9_çğıöşüÇĞİÖŞÜ]{3,20}$'
     and not exists (select 1 from public.players where nickname_lower = lower(p_username));
$$;
revoke all on function public.username_available(text) from public, anon;
grant execute on function public.username_available(text) to authenticated;
