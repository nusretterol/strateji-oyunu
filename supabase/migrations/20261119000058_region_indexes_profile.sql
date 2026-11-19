-- İl endeksleri (sağlık, eğitim, askeri, kalkınma) en fazla 10. Endeksler oyun içinde düşer:
--  * Savaş: saldırı ya da devrim savaşı bittiğinde o ilde sağlık -1 ve askeri -1; il el değiştirirse kalkınma da -1.
--  * Aşınma: 6 ve üstündeki bir endekse 14 gün yatırım (bina) yapılmazsa 1 puan düşer (5 ve altı aşınmaz).
-- Her değişiklik il geçmişine yazılır; il sayfası (region_profile) endeksleri, geçmişi ve aşınma zamanını gösterir.

create table if not exists public.region_index_log (
  id bigint generated always as identity primary key,
  region_id bigint not null references public.regions (id) on delete cascade,
  index_key text not null check (index_key in ('health', 'education', 'military', 'development')),
  delta smallint not null,
  value_after smallint not null,
  reason text not null check (reason in ('build', 'war', 'occupation', 'decay', 'baseline', 'admin')),
  created_at timestamptz not null default now()
);
create index if not exists region_index_log_region_idx on public.region_index_log (region_id, index_key, created_at desc);
alter table public.region_index_log enable row level security;
revoke all on public.region_index_log from anon, authenticated;

insert into public.game_config (key, value, note) values
  ('index_max', 10, 'il endekslerinin üst sınırı'),
  ('index_decay_days', 14, 'yatırım yapılmayan endeks bu kadar günde 1 düşer'),
  ('index_decay_floor', 5, 'bu seviye ve altı aşınmaz')
on conflict (key) do nothing;

-- 10'un üstündekiler 10'a iner, sınırlar 1-10 olur
update public.regions set health_index = least(health_index, 10), education_index = least(education_index, 10),
  military_index = least(military_index, 10), development_index = least(development_index, 10)
  where greatest(health_index, education_index, military_index, development_index) > 10;
alter table public.regions drop constraint if exists regions_health_index_check;
alter table public.regions add constraint regions_health_index_check check (health_index between 1 and 10);
alter table public.regions drop constraint if exists regions_education_index_check;
alter table public.regions add constraint regions_education_index_check check (education_index between 1 and 10);
alter table public.regions drop constraint if exists regions_military_index_check;
alter table public.regions add constraint regions_military_index_check check (military_index between 1 and 10);
alter table public.regions drop constraint if exists regions_development_index_check;
alter table public.regions add constraint regions_development_index_check check (development_index between 1 and 10);

-- Aşınma sayacı bugünden başlar
insert into public.region_index_log (region_id, index_key, delta, value_after, reason)
select g.id, k.key, 0,
       case k.key when 'health' then g.health_index when 'education' then g.education_index
                  when 'military' then g.military_index else g.development_index end, 'baseline'
from public.regions g cross join (values ('health'), ('education'), ('military'), ('development')) k(key)
where not exists (select 1 from public.region_index_log l where l.region_id = g.id and l.index_key = k.key);

-- Endeksi değiştirir (1..10 arasında kalır) ve geçmişe yazar
create or replace function private.region_index_change(p_region bigint, p_key text, p_delta integer, p_reason text)
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old integer;
  v_new integer;
begin
  select case p_key when 'health' then health_index when 'education' then education_index
                    when 'military' then military_index else development_index end
    into v_old from public.regions where id = p_region for update;
  if v_old is null then
    return null;
  end if;
  v_new := greatest(1, least(coalesce(private.cfg('index_max'), 10)::integer, v_old + p_delta));
  if v_new = v_old then
    return v_old;
  end if;
  update public.regions set
    health_index = case when p_key = 'health' then v_new else health_index end,
    education_index = case when p_key = 'education' then v_new else education_index end,
    military_index = case when p_key = 'military' then v_new else military_index end,
    development_index = case when p_key = 'development' then v_new else development_index end
    where id = p_region;
  insert into public.region_index_log (region_id, index_key, delta, value_after, reason)
    values (p_region, p_key, v_new - v_old, v_new, p_reason);
  return v_new;
end;
$$;

-- Savaş bitince: ilde sağlık ve askeri düşer; il el değiştirdiyse kalkınma da
create or replace function private.trg_war_damage_region()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if old.finished_at is null and new.finished_at is not null and new.kind in ('attack', 'revolution') and new.region_id is not null then
    perform private.region_index_change(new.region_id, 'health', -1, 'war');
    perform private.region_index_change(new.region_id, 'military', -1, 'war');
    if new.winner = 'attacker' then
      perform private.region_index_change(new.region_id, 'development', -1, 'occupation');
    end if;
  end if;
  return new;
end;
$$;
drop trigger if exists wars_region_damage on public.wars;
create trigger wars_region_damage after update of finished_at on public.wars
  for each row execute function private.trg_war_damage_region();

-- Günlük aşınma: tabanın üstündeki, son değişikliği/yatırımı süreyi aşan endeks 1 düşer
create or replace function private.run_index_decay()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
  v_n integer := 0;
  v_days integer := coalesce(private.cfg('index_decay_days'), 14)::integer;
  v_floor integer := coalesce(private.cfg('index_decay_floor'), 5)::integer;
begin
  for r in
    select g.id, k.key
    from public.regions g
    cross join (values ('health'), ('education'), ('military'), ('development')) k(key)
    where case k.key when 'health' then g.health_index when 'education' then g.education_index
                     when 'military' then g.military_index else g.development_index end > v_floor
      and coalesce((select max(l.created_at) from public.region_index_log l where l.region_id = g.id and l.index_key = k.key),
                   '-infinity'::timestamptz) < now() - make_interval(days => v_days)
  loop
    perform private.region_index_change(r.id, r.key, -1, 'decay');
    v_n := v_n + 1;
  end loop;
  return v_n;
end;
$$;

revoke all on function private.region_index_change(bigint, text, integer, text), private.trg_war_damage_region(),
  private.run_index_decay() from public, anon, authenticated;

CREATE OR REPLACE FUNCTION private.apply_law(p_law bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  l public.laws;
  g public.regions;
  v_cost_gold numeric;
  v_cost_ore numeric;
  v_level integer;
  v_col text;
  v_res text;
  v_target uuid;
  v_amount numeric;
  v_item text;
begin
  select * into l from public.laws where id = p_law for update;
  -- Aynı kanun iki kez uygulanmasın (eşzamanlı çağrılar)
  if not found or l.status <> 'voting' then
    return;
  end if;
  begin
    if l.kind = 'tax' then
      update public.states set work_tax_pct = (l.params->>'pct')::smallint where id = l.state_id;

    elsif l.kind = 'war' then
      select * into g from public.regions where id = (l.params->>'region_id')::bigint;
      if g.state_id = l.state_id then
        raise exception 'il zaten bizim';
      end if;
      if not exists (select 1 from public.region_neighbors k
                     join public.regions n on n.id = case when k.a = g.id then k.b else k.a end
                     where (k.a = g.id or k.b = g.id) and n.state_id = l.state_id) then
        raise exception 'il artık komşumuz değil';
      end if;
      if exists (select 1 from public.wars where region_id = g.id and finished_at is null) then
        raise exception 'bu ilde zaten savaş var';
      end if;
      if private.has_treaty(l.state_id, g.state_id) then
        raise exception 'bu devletle antlaşmamız var';
      end if;
      update public.state_budget set amount = amount - private.cfg('war_declare_gold')
        where state_id = l.state_id and item = 'gold' and amount >= private.cfg('war_declare_gold');
      if not found then
        raise exception 'bütçede yeterli altın yok';
      end if;
      insert into public.wars (kind, region_id, attacker_state_id, defender_state_id, started_by, ends_at)
        values ('attack', g.id, l.state_id, g.state_id, l.proposed_by, now() + make_interval(secs => private.cfg('war_duration_sec')));

    elsif l.kind = 'build' then
      select * into g from public.regions where id = (l.params->>'region_id')::bigint for update;
      if g.state_id is distinct from l.state_id then
        raise exception 'il artık bizim değil';
      end if;
      v_col := l.params->>'index';
      v_level := case v_col when 'health' then g.health_index when 'education' then g.education_index
                            when 'military' then g.military_index else g.development_index end + 1;
      if v_level > 10 then
        raise exception 'endeks en üstte (10)';
      end if;
      v_cost_gold := private.cfg('build_gold_per_level') * v_level;
      v_cost_ore := private.cfg('build_ore_per_level') * v_level;
      perform private.spend_for_region(l.state_id, g.id, 'gold', v_cost_gold, 'altın');
      perform private.spend_for_region(l.state_id, g.id, 'ore', v_cost_ore, 'cevher');
      -- Hastane ve okul doğalgaz, askeri üs ve altyapı kömür ister
      perform private.spend_for_region(l.state_id, g.id, case when v_col in ('health', 'education') then 'gas' else 'coal' end,
        private.cfg('build_energy_per_level') * v_level, case when v_col in ('health', 'education') then 'doğalgaz' else 'kömür' end);
      update public.regions set
        health_index = case when v_col = 'health' then v_level else health_index end,
        education_index = case when v_col = 'education' then v_level else education_index end,
        military_index = case when v_col = 'military' then v_level else military_index end,
        development_index = case when v_col = 'development' then v_level else development_index end
        where id = g.id;
      insert into public.region_index_log (region_id, index_key, delta, value_after, reason)
        values (g.id, v_col, 1, v_level, 'build');

    elsif l.kind = 'develop' then
      v_res := l.params->>'resource';
      select * into g from public.regions where id = (l.params->>'region_id')::bigint;
      if g.state_id is distinct from l.state_id then
        raise exception 'il artık bizim değil';
      end if;
      select idx + 1 into v_level from public.region_resources where region_id = g.id and resource = v_res for update;
      if v_level is null or v_level > 10 then
        raise exception 'kaynak endeksi en üstte';
      end if;
      v_cost_gold := private.cfg('develop_gold_per_level') * v_level;
      perform private.spend_for_region(l.state_id, g.id, 'gold', v_cost_gold, 'altın');
      update public.region_resources rr set idx = v_level,
        reserve_max = v_level * (select reserve_base from public.resources where key = v_res)
        where rr.region_id = g.id and rr.resource = v_res;
      -- Kaynak yeni bulunduysa devlet fabrikası açılır
      insert into public.factories (owner_id, region_id, resource, name, level, wage_pct)
        select null, g.id, v_res, g.name || ' ' || r.name || ' Tesisi', 1, private.cfg('state_factory_wage_pct')::smallint
        from public.resources r where r.key = v_res
          and not exists (select 1 from public.factories f where f.region_id = g.id and f.resource = v_res and f.owner_id is null);

    elsif l.kind in ('treaty', 'treaty_accept', 'treaty_end') then
      perform private.apply_treaty_law(l);

    elsif l.kind in ('impeach', 'gov_form') then
      perform private.apply_gov_law(l);

    elsif l.kind in ('rename', 'capital', 'early_election', 'parliament_size', 'market_tax', 'borders', 'travel_fee', 'independence', 'autonomy', 'autonomy_add', 'explore') then
      perform private.apply_state_law(l);

    elsif l.kind = 'transfer' then
      v_amount := (l.params->>'amount')::numeric;
      v_item := l.params->>'item';
      if l.params ? 'player_id' then
        raise exception 'oyunculara bütçe aktarımı kaldırıldı';
      end if;
      update public.state_budget set amount = amount - v_amount
        where state_id = l.state_id and item = v_item and amount >= v_amount;
      if not found then raise exception 'bütçede yeterli % yok', v_item; end if;
      if l.params->>'target' = 'region' then
        insert into public.region_budget (region_id, item, amount) values ((l.params->>'region_id')::bigint, v_item, v_amount)
          on conflict (region_id, item) do update set amount = public.region_budget.amount + excluded.amount;
      else
        perform private.state_add((l.params->>'state_id')::bigint, v_item, v_amount);
      end if;
    end if;
    update public.laws set status = 'passed', finished_at = now() where id = l.id;
  exception when others then
    update public.laws set status = 'failed', finished_at = now(), note = sqlerrm where id = l.id;
  end;
end;
$function$;

-- İl sayfası: yönetim, endeksler ve geçmişi, kaynaklar, fabrikalar, savaşlar, komşular
create or replace function public.region_profile(p_region bigint)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  g public.regions;
  v_days integer := coalesce(private.cfg('index_decay_days'), 14)::integer;
  v_floor integer := coalesce(private.cfg('index_decay_floor'), 5)::integer;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into g from public.regions where id = p_region;
  if not found then
    return null;
  end if;
  perform private.refill_reserves(g.id);
  return jsonb_build_object(
    'id', g.id, 'name', g.name, 'country', g.country, 'dev_score', g.dev_score,
    'state', (select jsonb_build_object('id', s.id, 'name', s.name, 'color', s.color) from public.states s where s.id = g.state_id),
    'is_capital', exists (select 1 from public.states s where s.capital_region_id = g.id),
    'is_home', exists (select 1 from public.players where id = v_uid and home_region_id = g.id),
    'is_here', exists (select 1 from public.players where id = v_uid and region_id = g.id),
    'governor', (select nickname from public.players where id = coalesce((select governor_id from public.regions where id = g.autonomy_id), g.governor_id)),
    'autonomy', (select name from public.regions where id = g.autonomy_id),
    'residents', (select count(*) from public.players where home_region_id = g.id),
    'present', (select count(*) from public.players where region_id = g.id),
    'energy_regen', (select per_10min from public.energy_regen where health_index = g.health_index),
    'index_max', coalesce(private.cfg('index_max'), 10),
    'indexes', (select jsonb_object_agg(k.key, jsonb_build_object(
                  'value', case k.key when 'health' then g.health_index when 'education' then g.education_index
                                      when 'military' then g.military_index else g.development_index end,
                  'decays_at', case when (case k.key when 'health' then g.health_index when 'education' then g.education_index
                                                     when 'military' then g.military_index else g.development_index end) > v_floor
                                    then (select max(l.created_at) from public.region_index_log l where l.region_id = g.id and l.index_key = k.key)
                                         + make_interval(days => v_days) end))
                from (values ('health'), ('education'), ('military'), ('development')) k(key)),
    'index_log', coalesce((select jsonb_agg(jsonb_build_object('key', l.index_key, 'delta', l.delta, 'value', l.value_after,
                             'reason', l.reason, 'at', l.created_at) order by l.created_at desc)
                           from (select * from public.region_index_log where region_id = g.id and reason <> 'baseline'
                                 order by created_at desc limit 12) l), '[]'::jsonb),
    'resources', coalesce((select jsonb_agg(jsonb_build_object('key', rr.resource, 'idx', rr.idx, 'reserve', rr.reserve,
                             'reserve_max', rr.reserve_max) order by r.sort)
                           from public.region_resources rr join public.resources r on r.key = rr.resource
                           where rr.region_id = g.id and rr.idx > 0), '[]'::jsonb),
    'factories', coalesce((select jsonb_agg(x order by (x->>'workers')::int desc, (x->>'level')::int desc) from (
                             select jsonb_build_object('id', f.id, 'name', f.name, 'resource', f.resource, 'level', f.level,
                               'wage_pct', f.wage_pct, 'owner', (select nickname from public.players where id = f.owner_id),
                               'workers', (select count(*) from public.players w where w.factory_id = f.id)) as x
                             from public.factories f where f.region_id = g.id) y limit 12), '[]'::jsonb),
    'factory_count', (select count(*) from public.factories where region_id = g.id),
    'budget', coalesce((select jsonb_object_agg(item, amount) from public.region_budget where region_id = g.id and amount > 0), '{}'::jsonb),
    'war', (select jsonb_build_object('id', w.id, 'kind', w.kind, 'ends_at', w.ends_at,
                     'attacker', (select name from public.states where id = w.attacker_state_id),
                     'defender', (select name from public.states where id = w.defender_state_id),
                     'attacker_damage', w.attacker_damage, 'defender_damage', w.defender_damage)
            from public.wars w where w.region_id = g.id and w.finished_at is null and w.kind <> 'training' limit 1),
    'war_history', coalesce((select jsonb_agg(jsonb_build_object('kind', w.kind, 'winner', w.winner, 'at', w.finished_at,
                               'attacker', (select name from public.states where id = w.attacker_state_id),
                               'defender', (select name from public.states where id = w.defender_state_id)) order by w.finished_at desc)
                             from (select * from public.wars where region_id = g.id and finished_at is not null and kind <> 'training'
                                   order by finished_at desc limit 5) w), '[]'::jsonb),
    'neighbors', coalesce((select jsonb_agg(jsonb_build_object('id', n.id, 'name', n.name, 'state', (select name from public.states where id = n.state_id),
                             'dev', n.dev_score) order by n.name)
                           from public.region_neighbors k
                           join public.regions n on n.id = case when k.a = g.id then k.b else k.a end
                           where k.a = g.id or k.b = g.id), '[]'::jsonb)
  );
end;
$$;
revoke all on function public.region_profile(bigint) from public, anon;
grant execute on function public.region_profile(bigint) to authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('index-decay', '27 3 * * *', 'select private.run_index_decay()');
  end if;
end;
$$;
