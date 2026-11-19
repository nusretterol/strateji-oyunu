-- Yeni oyuncu önce ülkesini (milliyet), sonra o ülkeden şehrini seçer. Her ülkede başkent ve en gelişmiş
-- iki il "önerilen" başlangıç ilidir; oyuncu ülkenin herhangi bir ilinde de başlayabilir.

update public.regions r set is_starter = true
where not r.is_starter
  and (r.id in (select capital_region_id from public.states where capital_region_id is not null)
       or r.id in (select id from (
             select id, row_number() over (partition by country order by dev_score desc nulls last, id) as rn
             from public.regions) x where rn <= 2))
  and r.country <> 'Türkiye';

create or replace function public.create_player(p_nickname text, p_home_region bigint)
returns public.players
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if not exists (select 1 from public.regions where id = p_home_region) then
    raise exception 'bu bölgede başlanamaz';
  end if;
  insert into public.players (id, nickname, home_region_id, region_id, energy, money, factory_id)
    values (v_uid, trim(p_nickname), p_home_region, p_home_region,
            private.cfg('energy_max')::integer, private.cfg('start_money')::bigint,
            (select id from public.factories
              where region_id = p_home_region and owner_id is null and resource = 'gold'
              order by id limit 1))
    returning * into p;
  insert into public.daily_rewards (player_id) values (v_uid);
  return p;
end;
$$;
