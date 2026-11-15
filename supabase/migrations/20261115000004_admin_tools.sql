-- Yönetici araçları (test ve destek için).
-- Yalnızca Supabase SQL Editor'den (postgres rolü) çağrılabilir; API'ye açık değildir.
-- Her bakiye değişikliği deftere 'admin:<sebep>' olarak yazılır.

create or replace function private.admin_grant(
  p_nickname text,
  p_money bigint default 0,
  p_gold numeric default 0,
  p_reason text default 'test'
)
returns table (nickname text, money bigint, gold numeric)
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  select id into v_id from public.players where nickname_lower = lower(p_nickname);
  if v_id is null then
    raise exception 'oyuncu bulunamadı: %', p_nickname;
  end if;
  if p_money <> 0 then
    perform private.change_balance(v_id, 'money', p_money, 'admin:' || p_reason, null);
  end if;
  if p_gold <> 0 then
    perform private.change_balance(v_id, 'gold', p_gold, 'admin:' || p_reason, null);
  end if;
  return query select p.nickname, p.money, p.gold from public.players p where p.id = v_id;
end;
$$;

create or replace function private.admin_refill_energy(p_nickname text)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_energy integer;
begin
  update public.players p
    set energy = case when p.premium_until > now() then private.cfg('energy_max_premium') else private.cfg('energy_max') end,
        energy_updated_at = now()
    where p.nickname_lower = lower(p_nickname)
    returning p.energy into v_energy;
  if v_energy is null then
    raise exception 'oyuncu bulunamadı: %', p_nickname;
  end if;
  return v_energy;
end;
$$;

revoke all on function private.admin_grant(text, bigint, numeric, text) from public, anon, authenticated;
revoke all on function private.admin_refill_energy(text) from public, anon, authenticated;
