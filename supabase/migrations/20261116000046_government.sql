-- Hükümet: bakanlar, valiler, makam maaşları ve devlet bütçesine bağış.
-- Bakanlar: Ekonomi (diktatörlükte "ekonomi yardımcısı") ve Dışişleri (diktatörlükte yok). Lider atar.
--   Ekonomi bakanı vergi, bina, kaynak araştırması ve bütçe aktarımı kanunlarını oylamasız geçirir.
--   Dışişleri bakanı antlaşma önerme, kabul ve fesih kanunlarını oylamasız geçirir.
-- Valiler: her ile lider bir vali atar; vali kendi ilinde bina ve kaynak araştırması kanunlarını oylamasız geçirir.
-- Bir oyuncu aynı anda tek görevde olabilir (iki devlette ya da hem bakan hem vali olamaz) ve o devletin vatandaşı olmalıdır.
-- Lider değişince bakanlar ve valiler görevden düşer; il başka devlete geçince valisi düşer.
-- Maaş: her gece altın, devletin illerinin kalkınma endeksine göre (gerileyen 1-3, gelişen 4-7, gelişmiş 8-11).

create table if not exists public.state_offices (
  state_id bigint not null references public.states (id) on delete cascade,
  office text not null check (office in ('economy', 'foreign')),
  player_id uuid not null unique references public.players (id) on delete cascade,
  appointed_at timestamptz not null default now(),
  primary key (state_id, office)
);
alter table public.state_offices enable row level security;
revoke all on public.state_offices from anon, authenticated;

alter table public.regions add column if not exists governor_id uuid references public.players (id) on delete set null;
create unique index if not exists regions_governor_uidx on public.regions (governor_id) where governor_id is not null;

create table if not exists public.state_donations (
  id bigint generated always as identity primary key,
  state_id bigint not null references public.states (id) on delete cascade,
  player_id uuid references public.players (id) on delete set null,
  item text not null,
  amount numeric(20, 2) not null check (amount > 0),
  created_at timestamptz not null default now()
);
create index if not exists state_donations_state_idx on public.state_donations (state_id, created_at desc);
create index if not exists state_donations_player_idx on public.state_donations (player_id);
alter table public.state_donations enable row level security;
revoke all on public.state_donations from anon, authenticated;

create table if not exists private.office_payouts (
  day date not null,
  player_id uuid not null references public.players (id) on delete cascade,
  role text not null,
  gold numeric not null,
  primary key (day, player_id, role)
);

-- Maaş tablosu (Rival Regions oranları; her il için günlük altın) ve ölçek ayarları
insert into public.game_config (key, value, note) values
  ('salary_scale_leader', 0.02, 'lider maaşı ölçeği (tablo × bu)'),
  ('salary_scale_minister', 0.02, 'bakan maaşı ölçeği'),
  ('salary_scale_governor', 0.25, 'vali maaşı ölçeği'),
  ('state_donation_min', 1, 'en küçük bağış')
on conflict (key) do nothing;

create or replace function private.salary_rate(p_role text, p_form text, p_dev smallint)
returns numeric
language sql
immutable
set search_path = ''
as $$
  select (case when p_dev <= 3 then r[1] when p_dev <= 7 then r[2] else r[3] end)::numeric
  from (select case
    when p_role = 'leader' and p_form = 'dictatorship' then array[6, 8, 10]
    when p_role = 'leader' then array[30, 40, 50]
    when p_role = 'economy' and p_form = 'dictatorship' then array[1, 2, 3]
    when p_role in ('economy', 'foreign') then array[6, 8, 10]
    when p_role = 'governor' and p_form = 'dictatorship' then array[6, 8, 10]
    when p_role = 'governor' then array[24, 32, 40]
    else array[0, 0, 0] end as r) x;
$$;

-- Oyuncunun görevi: ('economy'|'foreign'|'governor', devlet, il)
create or replace function private.player_office(p_player uuid, out office text, out state_id bigint, out region_id bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  select o.office, o.state_id into office, state_id from public.state_offices o where o.player_id = p_player;
  if found then
    return;
  end if;
  select 'governor', g.state_id, g.id into office, state_id, region_id from public.regions g where g.governor_id = p_player;
end;
$$;

-- Görevin oylamasız geçirebildiği kanun türleri
create or replace function private.office_kinds(p_player uuid, p_state bigint)
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select case x.office
      when 'economy' then array['tax', 'build', 'develop', 'transfer']
      when 'foreign' then array['treaty', 'treaty_accept', 'treaty_end']
      when 'governor' then array['build', 'develop']
    end
    from private.player_office(p_player) x
    where x.state_id = p_state and private.citizen_state(p_player) = p_state), '{}'::text[]);
$$;

create or replace function private.office_instant(p_player uuid, p_state bigint, p_kind text, p_params jsonb)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_player is not null and coalesce((
    select p_kind = any (private.office_kinds(p_player, p_state))
       and (x.office <> 'governor' or (p_params ->> 'region_id')::bigint = x.region_id)
    from private.player_office(p_player) x), false);
$$;

-- Görevden düşürme (bildirimle)
create or replace function private.drop_offices(p_state bigint, p_reason text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  r record;
begin
  for r in delete from public.state_offices where state_id = p_state returning player_id, office loop
    perform private.notify(r.player_id, 'office_removed',
      jsonb_build_object('office', r.office, 'state', (select name from public.states where id = p_state), 'reason', p_reason), '/siyaset');
  end loop;
  for r in with o as (select id, governor_id as old from public.regions where state_id = p_state and governor_id is not null)
           update public.regions g set governor_id = null from o
           where g.id = o.id returning o.old as player_id, g.name as region loop
    perform private.notify(r.player_id, 'office_removed',
      jsonb_build_object('office', 'governor', 'region', r.region, 'state', (select name from public.states where id = p_state), 'reason', p_reason), '/siyaset');
  end loop;
end;
$$;

-- Lider değişince hükümet düşer; diktatörlüğe geçince dışişleri bakanlığı kalkar
create or replace function private.trg_state_leader_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.leader_id is distinct from old.leader_id then
    perform private.drop_offices(new.id, 'leader_changed');
  elsif new.gov_form = 'dictatorship' and old.gov_form <> 'dictatorship' then
    delete from public.state_offices where state_id = new.id and office = 'foreign';
  end if;
  return null;
end;
$$;
drop trigger if exists trg_state_leader_change on public.states;
create trigger trg_state_leader_change after update of leader_id, gov_form on public.states
  for each row execute function private.trg_state_leader_change();

-- İl başka devlete geçince valisi düşer
create or replace function private.trg_region_state_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.state_id is distinct from old.state_id and old.governor_id is not null then
    new.governor_id := null;
    perform private.notify(old.governor_id, 'office_removed',
      jsonb_build_object('office', 'governor', 'region', new.name, 'reason', 'region_lost'), '/siyaset');
  end if;
  return new;
end;
$$;
drop trigger if exists trg_region_state_change on public.regions;
create trigger trg_region_state_change before update of state_id on public.regions
  for each row execute function private.trg_region_state_change();

-- Vatandaşlık değişince eski devletteki görev de bırakılır
create or replace function private.clean_citizenship(p_player uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_state bigint := private.citizen_state(p_player);
  v_party bigint;
begin
  delete from public.party_members m using public.parties pa
    where m.player_id = p_player and pa.id = m.party_id and pa.state_id is distinct from v_state
    returning m.party_id into v_party;
  if v_party is not null then
    perform private.party_after_leave(v_party);
  end if;
  delete from public.parliament_seats where player_id = p_player and state_id is distinct from v_state;
  -- İli fethedilen ya da taşınan başkan, artık vatandaşı olmadığı devleti yönetemez
  update public.states set leader_id = null where leader_id = p_player and id is distinct from v_state;
  delete from public.state_offices where player_id = p_player and state_id is distinct from v_state;
  update public.regions set governor_id = null where governor_id = p_player and state_id is distinct from v_state;
end;
$$;

-- ── Atama (yalnız lider)
create or replace function private.leader_state(p_uid uuid)
returns public.states
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.states;
begin
  if p_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into s from public.states where leader_id = p_uid and id = private.citizen_state(p_uid) for update;
  if not found then
    raise exception 'yalnız devlet lideri atama yapar' using errcode = 'P0001';
  end if;
  return s;
end;
$$;

create or replace function private.check_appointee(p_nickname text, p_state bigint, p_leader uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
begin
  select id into v_id from public.players where nickname_lower = lower(trim(p_nickname));
  if v_id is null then
    raise exception 'oyuncu bulunamadı' using errcode = 'P0001';
  end if;
  if v_id = p_leader then
    raise exception 'lider kendini atayamaz' using errcode = 'P0001';
  end if;
  perform private.clean_citizenship(v_id);
  if private.citizen_state(v_id) is distinct from p_state then
    raise exception 'yalnız kendi vatandaşını atayabilirsin' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.state_offices where player_id = v_id)
     or exists (select 1 from public.regions where governor_id = v_id) then
    raise exception 'bu oyuncunun zaten bir görevi var' using errcode = 'P0001';
  end if;
  return v_id;
end;
$$;

create or replace function public.appoint_minister(p_office text, p_nickname text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  s public.states := private.leader_state((select auth.uid()));
  v_old uuid;
  v_new uuid;
begin
  if p_office not in ('economy', 'foreign') then
    raise exception 'bakanlık seç' using errcode = 'P0001';
  end if;
  if p_office = 'foreign' and s.gov_form = 'dictatorship' then
    raise exception 'diktatörlükte dışişleri bakanlığı yok' using errcode = 'P0001';
  end if;
  if nullif(trim(coalesce(p_nickname, '')), '') is not null then
    v_new := private.check_appointee(p_nickname, s.id, v_uid);
  end if;
  delete from public.state_offices where state_id = s.id and office = p_office returning player_id into v_old;
  if v_old is not null then
    perform private.notify(v_old, 'office_removed', jsonb_build_object('office', p_office, 'state', s.name, 'reason', 'dismissed'), '/siyaset');
  end if;
  if v_new is not null then
    insert into public.state_offices (state_id, office, player_id) values (s.id, p_office, v_new);
    perform private.notify(v_new, 'office_appointed', jsonb_build_object('office', p_office, 'state', s.name), '/siyaset');
  end if;
end;
$$;

create or replace function public.appoint_governor(p_region bigint, p_nickname text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  s public.states := private.leader_state((select auth.uid()));
  g public.regions;
  v_new uuid;
begin
  select * into g from public.regions where id = p_region for update;
  if not found or g.state_id is distinct from s.id then
    raise exception 'yalnız kendi illerine vali atanır' using errcode = 'P0001';
  end if;
  if nullif(trim(coalesce(p_nickname, '')), '') is not null then
    v_new := private.check_appointee(p_nickname, s.id, v_uid);
  end if;
  update public.regions set governor_id = v_new where id = g.id;
  if g.governor_id is not null then
    perform private.notify(g.governor_id, 'office_removed', jsonb_build_object('office', 'governor', 'region', g.name, 'state', s.name, 'reason', 'dismissed'), '/siyaset');
  end if;
  if v_new is not null then
    perform private.notify(v_new, 'office_appointed', jsonb_build_object('office', 'governor', 'region', g.name, 'state', s.name), '/siyaset');
  end if;
end;
$$;

create or replace function public.resign_office()
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if not exists (select 1 from public.state_offices where player_id = v_uid)
     and not exists (select 1 from public.regions where governor_id = v_uid) then
    raise exception 'bir görevin yok' using errcode = 'P0001';
  end if;
  delete from public.state_offices where player_id = v_uid;
  update public.regions set governor_id = null where governor_id = v_uid;
end;
$$;

-- ── Devlet bütçesine bağış: para, altın ve kaynaklar (vatandaşı olunan devlete)
create or replace function public.donate_to_state(p_item text, p_amount numeric)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_state bigint;
  v_amount numeric;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  v_state := private.citizen_state(v_uid);
  if v_state is null then
    raise exception 'bir devletin vatandaşı değilsin' using errcode = 'P0001';
  end if;
  if p_item not in ('money', 'gold', 'oil', 'ore', 'uranium', 'diamonds') then
    raise exception 'bağışlanacak şeyi seç' using errcode = 'P0001';
  end if;
  v_amount := round(p_amount, case when p_item = 'money' then 0 else 2 end);
  if v_amount is null or v_amount < private.cfg('state_donation_min') then
    raise exception 'bağış miktarı yaz' using errcode = 'P0001';
  end if;
  perform 1 from public.players where id = v_uid for update;
  if p_item in ('money', 'gold') then
    perform private.change_balance(v_uid, p_item, -v_amount, 'state_donation', jsonb_build_object('state', v_state));
  else
    perform private.change_item(v_uid, p_item, -v_amount, 'state_donation', jsonb_build_object('state', v_state));
  end if;
  perform private.state_add(v_state, p_item, v_amount);
  insert into public.state_donations (state_id, player_id, item, amount) values (v_state, v_uid, p_item, v_amount);
  return v_amount;
end;
$$;

-- ── Günlük maaş (her gece; aynı gün iki kez ödenmez)
create or replace function private.pay_office_salaries()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_day date := (now() at time zone 'Europe/Istanbul')::date;
  s record;
  r record;
  v_gold numeric;
  v_paid integer := 0;
begin
  for s in select st.id, st.name, st.gov_form, st.leader_id from public.states st loop
    -- Lider ve bakanlar: devletin tüm illeri için
    for r in
      select x.player_id, x.role from (
        select s.leader_id as player_id, 'leader' as role where s.leader_id is not null
        union all
        select o.player_id, o.office from public.state_offices o where o.state_id = s.id
      ) x
      where private.citizen_state(x.player_id) = s.id
    loop
      v_gold := round((select coalesce(sum(private.salary_rate(r.role, s.gov_form, g.development_index)), 0)
                       from public.regions g where g.state_id = s.id)
                      * private.cfg(case when r.role = 'leader' then 'salary_scale_leader' else 'salary_scale_minister' end), 2);
      if v_gold > 0 then
        insert into private.office_payouts (day, player_id, role, gold) values (v_day, r.player_id, r.role, v_gold)
          on conflict do nothing;
        if found then
          perform private.change_balance(r.player_id, 'gold', v_gold, 'office_salary', jsonb_build_object('role', r.role, 'state', s.id));
          v_paid := v_paid + 1;
        end if;
      end if;
    end loop;
    -- Valiler: kendi ili için
    for r in select g.governor_id as player_id, g.development_index from public.regions g
             where g.state_id = s.id and g.governor_id is not null and private.citizen_state(g.governor_id) = s.id loop
      v_gold := round(private.salary_rate('governor', s.gov_form, r.development_index) * private.cfg('salary_scale_governor'), 2);
      if v_gold > 0 then
        insert into private.office_payouts (day, player_id, role, gold) values (v_day, r.player_id, 'governor', v_gold)
          on conflict do nothing;
        if found then
          perform private.change_balance(r.player_id, 'gold', v_gold, 'office_salary', jsonb_build_object('role', 'governor', 'state', s.id));
          v_paid := v_paid + 1;
        end if;
      end if;
    end loop;
  end loop;
  delete from private.office_payouts where day < v_day - 30;
  return v_paid;
end;
$$;

-- Bir görevin bugünkü maaşı (ekranda göstermek için)
create or replace function private.office_salary_preview(p_state bigint, p_role text, p_region bigint default null)
returns numeric
language sql
stable
security definer
set search_path = ''
as $$
  select round(case
    when p_role = 'governor' then
      (select private.salary_rate('governor', s.gov_form, g.development_index) from public.regions g where g.id = p_region)
      * private.cfg('salary_scale_governor')
    else
      (select coalesce(sum(private.salary_rate(p_role, s.gov_form, g.development_index)), 0) from public.regions g where g.state_id = p_state)
      * private.cfg(case when p_role = 'leader' then 'salary_scale_leader' else 'salary_scale_minister' end)
  end, 2)
  from public.states s where s.id = p_state;
$$;

-- ── Hükümet ekranı
create or replace function public.government_overview()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  s public.states;
  v_office text;
  v_office_state bigint;
  v_region bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into s from public.states where id = private.citizen_state(v_uid);
  if not found then
    return jsonb_build_object('state', null);
  end if;
  select x.office, x.state_id, x.region_id into v_office, v_office_state, v_region from private.player_office(v_uid) x;
  if v_office_state is distinct from s.id then
    v_office := null;
    v_region := null;
  end if;
  return jsonb_build_object(
    'state', jsonb_build_object('id', s.id, 'name', s.name, 'gov_form', s.gov_form),
    'is_leader', s.leader_id = v_uid,
    'leader', (select jsonb_build_object('nickname', p.nickname, 'salary', private.office_salary_preview(s.id, 'leader'))
               from public.players p where p.id = s.leader_id),
    'offices_all', (select jsonb_agg(jsonb_build_object(
                     'office', o0.office,
                     'nickname', (select p.nickname from public.state_offices x join public.players p on p.id = x.player_id
                                  where x.state_id = s.id and x.office = o0.office),
                     'salary', private.office_salary_preview(s.id, o0.office)) order by o0.office)
                   from (select unnest(case when s.gov_form = 'dictatorship' then array['economy'] else array['economy', 'foreign'] end) as office) o0),
    'regions', (select jsonb_agg(jsonb_build_object(
                  'id', g.id, 'name', g.name, 'development', g.development_index,
                  'governor', (select nickname from public.players where id = g.governor_id),
                  'salary', private.office_salary_preview(s.id, 'governor', g.id)) order by g.name)
                from public.regions g where g.state_id = s.id),
    'my_office', case when v_office is null then null else jsonb_build_object(
                   'office', v_office,
                   'region', (select name from public.regions where id = v_region),
                   'salary', private.office_salary_preview(s.id, v_office, v_region)) end,
    'my_powers', to_jsonb(private.office_kinds(v_uid, s.id)),
    'my_region_id', v_region,
    'budget', (select jsonb_object_agg(b.item, b.amount) from public.state_budget b where b.state_id = s.id),
    'top_donors', (select coalesce(jsonb_agg(x order by x.total desc), '[]'::jsonb) from (
                     select p.nickname, d.item, sum(d.amount) as total
                     from public.state_donations d join public.players p on p.id = d.player_id
                     where d.state_id = s.id and d.created_at > now() - interval '30 days'
                     group by p.nickname, d.item order by sum(d.amount) desc limit 8) x),
    'my_storage', (select coalesce(jsonb_object_agg(pr.resource, pr.amount), '{}'::jsonb)
                   from public.player_resources pr where pr.player_id = v_uid and pr.resource in ('oil', 'ore', 'uranium', 'diamonds'))
  );
end;
$$;

revoke all on function private.salary_rate(text, text, smallint), private.player_office(uuid), private.office_kinds(uuid, bigint),
  private.office_instant(uuid, bigint, text, jsonb), private.drop_offices(bigint, text), private.trg_state_leader_change(),
  private.trg_region_state_change(), private.leader_state(uuid), private.check_appointee(text, bigint, uuid),
  private.pay_office_salaries(), private.office_salary_preview(bigint, text, bigint) from public, anon, authenticated;
revoke all on function public.appoint_minister(text, text), public.appoint_governor(bigint, text), public.resign_office(),
  public.donate_to_state(text, numeric), public.government_overview() from public, anon;
grant execute on function public.appoint_minister(text, text), public.appoint_governor(bigint, text), public.resign_office(),
  public.donate_to_state(text, numeric), public.government_overview() to authenticated;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('office-salaries', '7 21 * * *', 'select private.pay_office_salaries()');
  end if;
end;
$$;

-- Bildirim kategorisi: görev bildirimleri siyaset
create or replace function private.notify_category(p_kind text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when p_kind in ('market_sold', 'market_bought') then 'market'
    when p_kind in ('war_end', 'war_reward', 'war_attacked', 'army_order', 'ally_attacked', 'army_rank') then 'war'
    when p_kind in ('law_vote', 'law_result', 'deputy', 'president', 'treaty_offer', 'treaty_signed', 'treaty_ended',
                    'impeached', 'impeachment_passed', 'gov_form_changed', 'party_payout', 'office_appointed', 'office_removed') then 'politics'
    when p_kind in ('article_new', 'article_comment', 'article_reward', 'article_week') then 'press'
    else 'other'
  end;
$$;

-- ── Kanun önerme ve sonuçlandırma: bakan/vali yetkisi
create or replace function private.settle_law(p_law bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  l public.laws;
  v_voters integer;
  v_form text;
  v_leader uuid;
begin
  select * into l from public.laws where id = p_law for update;
  if not found or l.status <> 'voting' then
    return;
  end if;
  select gov_form, leader_id into v_form, v_leader from public.states where id = l.state_id;
  -- Diktatörlükte liderin kanunu hemen yürürlüğe girer
  if v_form = 'dictatorship' and v_leader is not null and l.proposed_by = v_leader then
    perform private.apply_law(l.id);
    return;
  end if;
  -- Bakan ya da vali kendi yetki alanındaki kanunu oylamasız geçirir
  if private.office_instant(l.proposed_by, l.state_id, l.kind, l.params) then
    perform private.apply_law(l.id);
    return;
  end if;
  v_voters := (select count(*) from public.parliament_seats where state_id = l.state_id)
            + case when v_leader is not null
                        and not exists (select 1 from public.parliament_seats ps where ps.player_id = v_leader)
                   then 1 else 0 end;
  if l.kind in ('impeach', 'gov_form') then
    -- Üçte iki çoğunluk (tüm oy hakkı olanların)
    if l.yes > 0 and l.yes * 3 >= v_voters * 2 then
      perform private.apply_law(l.id);
    elsif l.no * 3 > v_voters or l.ends_at <= now() then
      update public.laws set status = 'rejected', finished_at = now() where id = l.id;
    end if;
    return;
  end if;
  if l.yes * 2 > v_voters or (l.ends_at <= now() and l.yes > l.no) then
    perform private.apply_law(l.id);
  elsif (v_voters > 0 and l.no * 2 >= v_voters) or l.ends_at <= now() then
    update public.laws set status = 'rejected', finished_at = now() where id = l.id;
  end if;
end;
$$;
CREATE OR REPLACE FUNCTION public.propose_law(p_kind text, p_params jsonb)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_state bigint;
  g public.regions;
  v_title text;
  v_params jsonb := coalesce(p_params, '{}'::jsonb);
  v_pct integer;
  v_target uuid;
  v_amount numeric;
  v_id bigint;
  v_full boolean;
  v_kinds text[];
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.clean_citizenship(v_uid);
  v_state := private.citizen_state(v_uid);
  v_full := v_state is not null and private.can_legislate(v_uid, v_state);
  v_kinds := case when v_state is null then '{}'::text[] else private.office_kinds(v_uid, v_state) end;
  if not v_full and cardinality(v_kinds) = 0 then
    raise exception 'kanunu milletvekilleri, başkan ve bakanlar önerir' using errcode = 'P0001';
  end if;
  -- Milletvekili/lider olmayan bakan ve vali yalnız kendi alanındaki kanunları önerebilir
  if not v_full then
    if not (p_kind = any (v_kinds)) then
      raise exception 'bu kanunu önermeye yetkin yok' using errcode = 'P0001';
    end if;
    if not private.office_instant(v_uid, v_state, p_kind, coalesce(p_params, '{}'::jsonb)) then
      raise exception 'vali yalnız kendi ilinde yetkilidir' using errcode = 'P0001';
    end if;
  end if;
  if (select count(*) from public.laws where state_id = v_state and status = 'voting') >= private.cfg('law_max_open') then
    raise exception 'aynı anda en fazla % kanun oylanabilir', private.cfg('law_max_open') using errcode = 'P0001';
  end if;

  if p_kind = 'tax' then
    v_pct := (v_params->>'pct')::integer;
    if v_pct is null or v_pct < 0 or v_pct > 50 then
      raise exception 'vergi 0-50 arası olmalı' using errcode = 'P0001';
    end if;
    v_params := jsonb_build_object('pct', v_pct);
    v_title := 'Çalışma vergisi %' || v_pct;
  elsif p_kind in ('war', 'build', 'develop') then
    select * into g from public.regions where id = (v_params->>'region_id')::bigint;
    if not found then
      raise exception 'il seç' using errcode = 'P0001';
    end if;
    if p_kind = 'war' then
      if g.state_id = v_state then
        raise exception 'bu il zaten bizim' using errcode = 'P0001';
      end if;
      if not exists (select 1 from public.region_neighbors k
                     join public.regions n on n.id = case when k.a = g.id then k.b else k.a end
                     where (k.a = g.id or k.b = g.id) and n.state_id = v_state) then
        raise exception 'yalnız komşu ile savaşılır' using errcode = 'P0001';
      end if;
      if private.has_treaty(v_state, g.state_id) then
        raise exception 'bu devletle antlaşmamız var' using errcode = 'P0001';
      end if;
      v_params := jsonb_build_object('region_id', g.id);
      v_title := g.name || ' iline savaş ilanı';
    else
      if g.state_id is distinct from v_state then
        raise exception 'yalnız kendi illerimize yatırım yapılır' using errcode = 'P0001';
      end if;
      if p_kind = 'build' then
        if v_params->>'index' not in ('health', 'education', 'military', 'development') then
          raise exception 'endeks seç' using errcode = 'P0001';
        end if;
        v_params := jsonb_build_object('region_id', g.id, 'index', v_params->>'index');
        v_title := g.name || ' · ' || case v_params->>'index' when 'health' then 'hastane (sağlık +1)'
          when 'education' then 'okul (eğitim +1)' when 'military' then 'askeri üs (askeri +1)' else 'altyapı (kalkınma +1)' end;
      else
        if not exists (select 1 from public.region_resources where region_id = g.id and resource = v_params->>'resource') then
          raise exception 'kaynak seç' using errcode = 'P0001';
        end if;
        v_params := jsonb_build_object('region_id', g.id, 'resource', v_params->>'resource');
        v_title := g.name || ' · ' || (select name from public.resources where key = v_params->>'resource') || ' araştırması (+1)';
      end if;
    end if;
  elsif p_kind in ('treaty', 'treaty_accept', 'treaty_end') then
    select x.params, x.title into v_params, v_title from private.check_treaty_law(v_state, p_kind, v_params) x;

  elsif p_kind in ('impeach', 'gov_form') then
    select x.params, x.title into v_params, v_title from private.check_gov_law(v_state, p_kind, v_params, v_uid) x;

  elsif p_kind = 'transfer' then
    select id into v_target from public.players where nickname_lower = lower(trim(v_params->>'nickname'));
    v_amount := round((v_params->>'amount')::numeric, case when v_params->>'item' = 'money' then 0 else 2 end);
    if v_target is null then
      raise exception 'oyuncu bulunamadı' using errcode = 'P0001';
    end if;
    if v_amount is null or v_amount <= 0 then
      raise exception 'miktar geçersiz' using errcode = 'P0001';
    end if;
    if not exists (select 1 from public.resources where key = v_params->>'item') and v_params->>'item' is distinct from 'money' then
      raise exception 'aktarılacak şeyi seç' using errcode = 'P0001';
    end if;
    v_params := jsonb_build_object('player_id', v_target, 'item', v_params->>'item', 'amount', v_amount);
    v_title := (select nickname from public.players where id = v_target) || ' oyuncusuna ' || v_amount || ' '
               || coalesce((select name from public.resources where key = v_params->>'item'), 'para') || ' aktarımı';
  else
    raise exception 'kanun türü geçersiz' using errcode = 'P0001';
  end if;

  insert into public.laws (state_id, kind, params, title, proposed_by, ends_at)
    values (v_state, p_kind, v_params, v_title, v_uid, now() + make_interval(secs => private.cfg('law_vote_sec')))
    returning id into v_id;
  -- Öneren evet oyu verir
  insert into public.law_votes (law_id, voter_id, yes) values (v_id, v_uid, true);
  update public.laws set yes = 1 where id = v_id;
  perform private.settle_law(v_id);
  return v_id;
end;
$function$;

-- Dışişleri bakanı Diplomasi sekmesinden antlaşma önerebilir
create or replace function public.diplomacy_overview()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_state bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.expire_treaties();
  v_state := private.citizen_state(v_uid);
  return jsonb_build_object(
    'state_id', v_state,
    'can_legislate', v_state is not null and (private.can_legislate(v_uid, v_state) or 'treaty' = any (private.office_kinds(v_uid, v_state))),
    'peace_days', private.cfg('treaty_peace_days'),
    'alliance_days', private.cfg('treaty_alliance_days'),
    'offer_days', private.cfg('treaty_offer_days'),
    'alliance_bonus', private.cfg('alliance_damage_bonus'),
    'mine', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', t.id, 'kind', t.kind, 'status', t.status,
        'direction', case when t.state_a = v_state then 'out' else 'in' end,
        'other', jsonb_build_object('id', o.id, 'name', o.name, 'color', o.color),
        'proposed_at', t.proposed_at, 'ends_at', t.ends_at,
        'expires_at', t.proposed_at + make_interval(days => private.cfg('treaty_offer_days')::integer),
        'pending_law', exists (select 1 from public.laws l where l.state_id = v_state and l.status = 'voting'
                               and l.kind in ('treaty_accept', 'treaty_end') and (l.params->>'treaty_id')::bigint = t.id))
        order by t.status, t.proposed_at desc)
      from public.treaties t
      join public.states o on o.id = case when t.state_a = v_state then t.state_b else t.state_a end
      where v_state in (t.state_a, t.state_b) and t.status in ('proposed', 'active')), '[]'::jsonb),
    'states', coalesce((
      select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'color', s.color,
        'managed', s.leader_id is not null or exists (select 1 from public.parliament_seats ps where ps.state_id = s.id),
        'neighbor', exists (select 1 from public.region_neighbors k
                            join public.regions ra on ra.id = k.a join public.regions rb on rb.id = k.b
                            where (ra.state_id = s.id and rb.state_id = v_state) or (rb.state_id = s.id and ra.state_id = v_state)))
        order by s.name)
      from public.states s where s.id is distinct from v_state
        and exists (select 1 from public.regions g where g.state_id = s.id)), '[]'::jsonb),
    'world', coalesce((
      select jsonb_agg(jsonb_build_object('kind', t.kind, 'a', sa.name, 'b', sb.name, 'a_color', sa.color, 'b_color', sb.color, 'ends_at', t.ends_at)
        order by t.starts_at desc)
      from (select * from public.treaties where status = 'active' and ends_at > now() order by starts_at desc limit 30) t
      join public.states sa on sa.id = t.state_a join public.states sb on sb.id = t.state_b), '[]'::jsonb));
end;
$$;
