-- Oyuncusu olmayan (başkansız ve vatandaşsız) devletlerin illeri savunmasız kalmasın:
-- savaş açıldığında savunma tarafı ilin askeri endeksiyle orantılı hazır bir hasarla başlar.
insert into public.game_config (key, value, note) values
  ('npc_defense_per_military', 30000, 'Oyuncusuz devletin ilinde savaş başlarken askeri endeks başına savunma hasarı')
on conflict (key) do nothing;

create or replace function private.trg_npc_defense()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.kind = 'attack' and new.defender_state_id is not null
     and not exists (select 1 from public.states s where s.id = new.defender_state_id and s.leader_id is not null)
     and not exists (select 1 from public.players p join public.regions g on g.id = p.home_region_id
                     where g.state_id = new.defender_state_id) then
    new.defender_damage := new.defender_damage
      + (select g.military_index from public.regions g where g.id = new.region_id) * coalesce(private.cfg('npc_defense_per_military'), 30000);
  end if;
  return new;
end;
$$;

drop trigger if exists wars_npc_defense on public.wars;
create trigger wars_npc_defense before insert on public.wars
  for each row execute function private.trg_npc_defense();
