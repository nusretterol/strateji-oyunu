-- Enerjiyi altınla doldurma. Bedel eksik enerjiye göre:
-- başlayan her 10 enerji için energy_refill_gold_per_10 altın.
create or replace function public.refill_energy()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  v_max integer;
  v_missing integer;
  v_cost numeric;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  p := private.refresh_energy(v_uid); -- satırı kilitler
  v_max := case when private.is_premium(p) then private.cfg('energy_max_premium') else private.cfg('energy_max') end;
  v_missing := v_max - p.energy;
  if v_missing <= 0 then
    raise exception 'enerji zaten dolu' using errcode = 'P0001';
  end if;
  v_cost := ceil(v_missing / 10.0) * private.cfg('energy_refill_gold_per_10');
  perform private.change_balance(v_uid, 'gold', -v_cost, 'energy_refill', jsonb_build_object('energy', v_missing));
  update public.players set energy = v_max, energy_updated_at = now() where id = v_uid;
  return jsonb_build_object('energy', v_missing, 'gold', v_cost);
end;
$$;

revoke all on function public.refill_energy() from public, anon;
grant execute on function public.refill_energy() to authenticated;

insert into public.game_config (key, value, note) values
  ('energy_refill_gold_per_10', 1, 'enerjiyi altınla doldurma: başlayan her 10 eksik enerji için')
on conflict (key) do update set value = excluded.value, note = excluded.note;
