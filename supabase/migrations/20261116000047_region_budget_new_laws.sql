-- İl bütçesi ve yeni kanunlar.
-- İl bütçesi: oyuncular bir ile para, altın ve kaynak bağışlar. O ildeki bina ve kaynak araştırması kanunları
--   önce il bütçesinden, yetmeyen kısmı devlet bütçesinden öder (vali yoksa lider ve bakanlar da kullanır).
-- Yeni kanunlar: devlet adı, başkent taşıma (5 günde bir), erken meclis seçimi, meclis büyüklüğü,
--   pazar satış vergisi, sınır aç/kapa, seyahat ücreti, bir ile bağımsızlık.
--   Ekonomi bakanı pazar vergisini, dışişleri bakanı sınır ve seyahat ücretini oylamasız geçirir.

alter table public.states
  add column if not exists parliament_seats smallint check (parliament_seats in (15, 30, 60, 80, 100, 150)),
  add column if not exists market_tax_pct smallint not null default 0 check (market_tax_pct between 0 and 50),
  add column if not exists borders_open boolean not null default true,
  add column if not exists travel_fee bigint not null default 0 check (travel_fee between 0 and 1000000),
  add column if not exists capital_moved_at timestamptz;

create table if not exists public.region_budget (
  region_id bigint not null references public.regions (id) on delete cascade,
  item text not null check (item in ('money', 'gold', 'oil', 'ore', 'uranium', 'diamonds')),
  amount numeric(20, 2) not null default 0 check (amount >= 0),
  primary key (region_id, item)
);
alter table public.region_budget enable row level security;
revoke all on public.region_budget from anon, authenticated;
alter table public.state_donations alter column state_id drop not null;
alter table public.state_donations add column if not exists region_id bigint references public.regions (id) on delete cascade;
create index if not exists state_donations_region_idx on public.state_donations (region_id, created_at desc) where region_id is not null;

alter table public.laws drop constraint if exists laws_kind_check;
alter table public.laws add constraint laws_kind_check check (kind in (
  'war', 'tax', 'build', 'develop', 'transfer', 'treaty', 'treaty_accept', 'treaty_end', 'impeach', 'gov_form',
  'rename', 'capital', 'early_election', 'parliament_size', 'market_tax', 'borders', 'travel_fee', 'independence'));

create or replace function private.state_seats(p_state bigint)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select parliament_seats from public.states where id = p_state), private.cfg('parliament_seats'))::integer;
$$;

-- Bir il için harcama: önce il bütçesi, kalanı devlet bütçesi
create or replace function private.spend_for_region(p_state bigint, p_region bigint, p_item text, p_amount numeric, p_label text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_local numeric;
  v_take numeric;
begin
  select amount into v_local from public.region_budget where region_id = p_region and item = p_item for update;
  v_take := least(coalesce(v_local, 0), p_amount);
  if p_amount - v_take > 0 then
    update public.state_budget set amount = amount - (p_amount - v_take)
      where state_id = p_state and item = p_item and amount >= p_amount - v_take;
    if not found then
      raise exception 'bütçede yeterli % yok (% gerekli)', p_label, p_amount;
    end if;
  end if;
  if v_take > 0 then
    update public.region_budget set amount = amount - v_take where region_id = p_region and item = p_item;
  end if;
end;
$$;

-- Sınır ve seyahat ücreti: vatandaş olmayan oyuncu kapalı sınırdan giremez, açıksa ücret öder
create or replace function private.border_check(p_player uuid, p_region bigint, out blocked boolean, out fee bigint, out state_id bigint)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  s public.states;
begin
  blocked := false;
  fee := 0;
  select st.* into s from public.regions g join public.states st on st.id = g.state_id where g.id = p_region;
  if not found or private.citizen_state(p_player) = s.id then
    return;
  end if;
  state_id := s.id;
  blocked := not s.borders_open;
  fee := s.travel_fee;
end;
$$;

-- Yeni kanunların denetimi (önerirken)
create or replace function private.check_state_law(p_state bigint, p_kind text, p_params jsonb, out params jsonb, out title text)
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.states;
  g public.regions;
  v_name text;
  v_n integer;
begin
  select * into s from public.states where id = p_state;
  if p_kind = 'rename' then
    v_name := regexp_replace(trim(coalesce(p_params ->> 'name', '')), '\s+', ' ', 'g');
    if char_length(v_name) not between 3 and 22 then
      raise exception 'devlet adı 3-22 karakter olmalı' using errcode = 'P0001';
    end if;
    if private.has_banned(v_name) then
      raise exception 'bu ad uygun değil' using errcode = 'P0001';
    end if;
    if exists (select 1 from public.states where lower(name) = lower(v_name) and id <> p_state) then
      raise exception 'bu adda bir devlet var' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('name', v_name);
    title := 'Devletin yeni adı: ' || v_name;
  elsif p_kind in ('capital', 'independence') then
    select * into g from public.regions where id = (p_params ->> 'region_id')::bigint;
    if not found or g.state_id is distinct from p_state then
      raise exception 'yalnız kendi illerimizden seçilir' using errcode = 'P0001';
    end if;
    if g.id = s.capital_region_id then
      if p_kind = 'capital' then
        raise exception 'bu il zaten başkent' using errcode = 'P0001';
      end if;
      raise exception 'başkente bağımsızlık verilemez' using errcode = 'P0001';
    end if;
    if p_kind = 'capital' and s.capital_moved_at > now() - interval '5 days' then
      raise exception 'başkent 5 günde bir taşınabilir' using errcode = 'P0001';
    end if;
    if p_kind = 'independence' and exists (select 1 from public.wars where region_id = g.id and finished_at is null) then
      raise exception 'bu ilde savaş sürüyor' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('region_id', g.id);
    title := case when p_kind = 'capital' then 'Başkent ' || g.name || ' iline taşınsın' else g.name || ' iline bağımsızlık' end;
  elsif p_kind = 'early_election' then
    if s.gov_form = 'dictatorship' then
      raise exception 'diktatörlükte seçim yapılmaz' using errcode = 'P0001';
    end if;
    if exists (select 1 from public.elections where state_id = p_state and kind = 'parliament' and finished_at is null) then
      raise exception 'meclis seçimi zaten sürüyor' using errcode = 'P0001';
    end if;
    params := '{}'::jsonb;
    title := 'Erken meclis seçimi';
  elsif p_kind = 'parliament_size' then
    v_n := (p_params ->> 'seats')::integer;
    if v_n is null or v_n not in (15, 30, 60, 80, 100, 150) then
      raise exception 'sandalye sayısı 15, 30, 60, 80, 100 ya da 150 olmalı' using errcode = 'P0001';
    end if;
    if v_n = private.state_seats(p_state) then
      raise exception 'meclis zaten bu büyüklükte' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('seats', v_n);
    title := 'Meclis büyüklüğü ' || v_n || ' sandalye';
  elsif p_kind = 'market_tax' then
    v_n := (p_params ->> 'pct')::integer;
    if v_n is null or v_n not between 0 and 50 then
      raise exception 'pazar vergisi 0-50 arası olmalı' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('pct', v_n);
    title := 'Pazar satış vergisi %' || v_n;
  elsif p_kind = 'borders' then
    if p_params ->> 'open' not in ('true', 'false') then
      raise exception 'sınırlar açık mı kapalı mı seç' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('open', (p_params ->> 'open')::boolean);
    title := case when (p_params ->> 'open')::boolean then 'Sınırlar açılsın' else 'Sınırlar kapatılsın' end;
  elsif p_kind = 'travel_fee' then
    v_n := (p_params ->> 'fee')::integer;
    if v_n is null or v_n not between 0 and 1000000 then
      raise exception 'seyahat ücreti 0 ile 1.000.000 arası olmalı' using errcode = 'P0001';
    end if;
    params := jsonb_build_object('fee', v_n);
    title := 'Seyahat ücreti ' || v_n || ' para';
  end if;
end;
$$;

-- Yeni kanunların uygulanması (kabul edilince)
create or replace function private.apply_state_law(l public.laws)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  g public.regions;
  v_n integer;
begin
  if l.kind = 'rename' then
    if exists (select 1 from public.states where lower(name) = lower(l.params ->> 'name') and id <> l.state_id) then
      raise exception 'bu adda bir devlet var';
    end if;
    update public.states set name = l.params ->> 'name' where id = l.state_id;
  elsif l.kind = 'capital' then
    select * into g from public.regions where id = (l.params ->> 'region_id')::bigint;
    if g.state_id is distinct from l.state_id then
      raise exception 'il artık bizim değil';
    end if;
    update public.states set capital_region_id = g.id, capital_moved_at = now() where id = l.state_id;
  elsif l.kind = 'early_election' then
    if exists (select 1 from public.elections where state_id = l.state_id and kind = 'parliament' and finished_at is null) then
      raise exception 'meclis seçimi zaten sürüyor';
    end if;
    insert into public.elections (state_id, kind, ends_at)
      values (l.state_id, 'parliament', now() + make_interval(secs => private.cfg('election_vote_sec')));
  elsif l.kind = 'parliament_size' then
    v_n := (l.params ->> 'seats')::integer;
    update public.states set parliament_seats = v_n where id = l.state_id;
  elsif l.kind = 'market_tax' then
    update public.states set market_tax_pct = (l.params ->> 'pct')::smallint where id = l.state_id;
  elsif l.kind = 'borders' then
    update public.states set borders_open = (l.params ->> 'open')::boolean where id = l.state_id;
  elsif l.kind = 'travel_fee' then
    update public.states set travel_fee = (l.params ->> 'fee')::bigint where id = l.state_id;
  elsif l.kind = 'independence' then
    select * into g from public.regions where id = (l.params ->> 'region_id')::bigint for update;
    if g.state_id is distinct from l.state_id then
      raise exception 'il artık bizim değil';
    end if;
    if exists (select 1 from public.states where id = l.state_id and capital_region_id = g.id) then
      raise exception 'başkente bağımsızlık verilemez';
    end if;
    if exists (select 1 from public.wars where region_id = g.id and finished_at is null) then
      raise exception 'bu ilde savaş sürüyor';
    end if;
    update public.regions set state_id = null where id = g.id;
    -- O ilde ikamet edenler artık bu devletin vatandaşı değil: parti, sandalye, görev düşer
    perform private.clean_citizenship(pl.id) from public.players pl where pl.home_region_id = g.id;
  end if;
end;
$$;

-- ── İle bağış (her il için; vatandaşlık gerekmez)
create or replace function public.donate_to_region(p_region bigint, p_item text, p_amount numeric)
returns numeric
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_amount numeric;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if not exists (select 1 from public.regions where id = p_region) then
    raise exception 'bölge bulunamadı';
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
    perform private.change_balance(v_uid, p_item, -v_amount, 'region_donation', jsonb_build_object('region', p_region));
  else
    perform private.change_item(v_uid, p_item, -v_amount, 'region_donation', jsonb_build_object('region', p_region));
  end if;
  insert into public.region_budget (region_id, item, amount) values (p_region, p_item, v_amount)
    on conflict (region_id, item) do update set amount = public.region_budget.amount + excluded.amount;
  insert into public.state_donations (state_id, region_id, player_id, item, amount)
    values ((select state_id from public.regions where id = p_region), p_region, v_uid, p_item, v_amount);
  return v_amount;
end;
$$;

-- ── Pazar satış vergisi: satıcının vatandaşı olduğu devlet, satış tutarının vergisini bütçesine alır
create or replace function private.trg_market_tax()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_state bigint := private.citizen_state(new.seller_id);
  v_pct smallint;
  v_tax bigint;
begin
  if v_state is null then
    return null;
  end if;
  select market_tax_pct into v_pct from public.states where id = v_state;
  v_tax := floor(new.total * coalesce(v_pct, 0) / 100.0);
  if v_tax > 0 then
    perform private.change_item(new.seller_id, 'money', -v_tax, 'market_tax', jsonb_build_object('state', v_state, 'trade', new.id));
    perform private.state_add(v_state, 'money', v_tax);
  end if;
  return null;
end;
$$;
drop trigger if exists trg_market_tax on public.market_trades;
create trigger trg_market_tax after insert on public.market_trades
  for each row execute function private.trg_market_tax();

revoke all on function private.state_seats(bigint), private.spend_for_region(bigint, bigint, text, numeric, text),
  private.border_check(uuid, bigint), private.check_state_law(bigint, text, jsonb), private.apply_state_law(public.laws),
  private.trg_market_tax() from public, anon, authenticated;
revoke all on function public.donate_to_region(bigint, text, numeric) from public, anon;
grant execute on function public.donate_to_region(bigint, text, numeric) to authenticated;

-- ── Güncellenen fonksiyonlar (il bütçesi, yeni kanunlar, devlete özel meclis büyüklüğü, sınır ve seyahat ücreti)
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
      if v_level > 11 then
        raise exception 'endeks en üstte';
      end if;
      v_cost_gold := private.cfg('build_gold_per_level') * v_level;
      v_cost_ore := private.cfg('build_ore_per_level') * v_level;
      perform private.spend_for_region(l.state_id, g.id, 'gold', v_cost_gold, 'altın');
      perform private.spend_for_region(l.state_id, g.id, 'ore', v_cost_ore, 'cevher');
      update public.regions set
        health_index = case when v_col = 'health' then v_level else health_index end,
        education_index = case when v_col = 'education' then v_level else education_index end,
        military_index = case when v_col = 'military' then v_level else military_index end,
        development_index = case when v_col = 'development' then v_level else development_index end
        where id = g.id;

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

    elsif l.kind in ('rename', 'capital', 'early_election', 'parliament_size', 'market_tax', 'borders', 'travel_fee', 'independence') then
      perform private.apply_state_law(l);

    elsif l.kind = 'transfer' then
      v_target := (l.params->>'player_id')::uuid;
      v_amount := (l.params->>'amount')::numeric;
      v_item := l.params->>'item';
      update public.state_budget set amount = amount - v_amount
        where state_id = l.state_id and item = v_item and amount >= v_amount;
      if not found then raise exception 'bütçede yeterli % yok', v_item; end if;
      perform private.change_item(v_target, v_item, v_amount, 'state_transfer', jsonb_build_object('law', l.id));
    end if;
    update public.laws set status = 'passed', finished_at = now() where id = l.id;
  exception when others then
    update public.laws set status = 'failed', finished_at = now(), note = sqlerrm where id = l.id;
  end;
end;
$function$;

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

  elsif p_kind in ('rename', 'capital', 'early_election', 'parliament_size', 'market_tax', 'borders', 'travel_fee', 'independence') then
    select x.params, x.title into v_params, v_title from private.check_state_law(v_state, p_kind, v_params) x;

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

create or replace function private.office_kinds(p_player uuid, p_state bigint)
returns text[]
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((
    select case x.office
      when 'economy' then array['tax', 'build', 'develop', 'transfer', 'market_tax']
      when 'foreign' then array['treaty', 'treaty_accept', 'treaty_end', 'borders', 'travel_fee']
      when 'governor' then array['build', 'develop']
    end
    from private.player_office(p_player) x
    where x.state_id = p_state and private.citizen_state(p_player) = p_state), '{}'::text[]);
$$;

create or replace function private.run_elections(p_state bigint)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  e public.elections;
  v_seats integer := private.state_seats(p_state);
  v_total bigint;
  v_winner uuid;
  v_kind text;
  v_last timestamptz;
  r record;
  v_given integer;
  v_form text;
  v_leader uuid;
begin
  if p_state is null then
    return;
  end if;
  for e in select * from public.elections
           where state_id = p_state and finished_at is null and ends_at <= now()
           for update skip locked
  loop
    if e.kind = 'parliament' then
      select count(*) into v_total from public.election_votes v
        join public.parties pa on pa.id = v.party_id and pa.state_id = p_state
        where v.election_id = e.id;
      if v_total > 0 then
        -- En büyük artık: önce tam kısım, kalan sandalyeler artığı büyük olana
        create temp table if not exists _alloc (party_id bigint, votes bigint, seats integer, rem numeric) on commit drop;
        delete from _alloc where true; -- Supabase koşulsuz silmeyi engeller
        insert into _alloc
          select v.party_id, count(*), floor(count(*) * v_seats::numeric / v_total)::integer,
                 count(*) * v_seats::numeric / v_total - floor(count(*) * v_seats::numeric / v_total)
          from public.election_votes v join public.parties pa on pa.id = v.party_id and pa.state_id = p_state
          where v.election_id = e.id group by v.party_id;
        v_given := (select coalesce(sum(seats), 0) from _alloc);
        update _alloc a set seats = seats + 1
          where a.party_id in (select party_id from _alloc order by rem desc, votes desc, party_id limit greatest(0, v_seats - v_given));
        delete from public.parliament_seats where state_id = p_state;
        for r in select * from _alloc where seats > 0 loop
          insert into public.parliament_seats (state_id, player_id, party_id)
            select p_state, m.player_id, r.party_id
            from public.party_members m
            join public.parties pa on pa.id = m.party_id
            where m.party_id = r.party_id and private.citizen_state(m.player_id) = p_state
              and not exists (select 1 from public.parliament_seats s where s.player_id = m.player_id)
            order by (m.player_id = pa.leader_id) desc, m.joined_at
            limit r.seats;
        end loop;
        update public.elections set finished_at = now(), result = (
          select jsonb_agg(jsonb_build_object('party', pa.name, 'votes', a.votes, 'seats', a.seats) order by a.votes desc)
          from _alloc a join public.parties pa on pa.id = a.party_id) where id = e.id;
        -- Parlamenter sistemde en büyük partinin genel başkanı devletin başına geçer
        perform private.parliament_leader(p_state);
      else
        update public.elections set finished_at = now(), result = '[]'::jsonb where id = e.id;
      end if;
    else
      select c.player_id into v_winner
        from public.election_candidates c
        left join public.election_votes v on v.election_id = c.election_id and v.candidate_id = c.player_id
        where c.election_id = e.id and private.citizen_state(c.player_id) = p_state
        group by c.player_id, c.registered_at
        order by count(v.voter_id) desc, c.registered_at
        limit 1;
      if v_winner is not null then
        update public.states set leader_id = null where leader_id = v_winner and id <> p_state;
        update public.states set leader_id = v_winner where id = p_state;
      end if;
      update public.elections set finished_at = now(), result = (
        select jsonb_agg(jsonb_build_object('candidate', pl.nickname,
                 'votes', (select count(*) from public.election_votes v where v.election_id = e.id and v.candidate_id = c.player_id),
                 'winner', c.player_id = v_winner) order by c.registered_at)
        from public.election_candidates c join public.players pl on pl.id = c.player_id
        where c.election_id = e.id) where id = e.id;
    end if;
  end loop;

  -- Zamanı gelen yeni seçimleri aç (diktatörlükte seçim yok; parlamenter sistemde başkanlık seçimi yok)
  select gov_form, leader_id into v_form, v_leader from public.states where id = p_state;
  if v_form = 'dictatorship' and v_leader is not null then
    return;
  end if;
  foreach v_kind in array case when v_form = 'parliamentary' then array['parliament'] else array['parliament', 'president'] end loop
    if not exists (select 1 from public.elections where state_id = p_state and kind = v_kind and finished_at is null) then
      select max(ends_at) into v_last from public.elections where state_id = p_state and kind = v_kind;
      if v_last is null or v_last + make_interval(secs => private.cfg(v_kind || '_cycle_sec')) <= now() then
        insert into public.elections (state_id, kind, ends_at)
          values (p_state, v_kind, now() + make_interval(secs => private.cfg('election_vote_sec')))
          on conflict do nothing;
      end if;
    end if;
  end loop;
end;
$$;

create or replace function public.politics_overview()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  v_state bigint;
  s public.states;
  v_party bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.resolve_wars();
  perform private.clean_citizenship(v_uid);
  select * into p from public.players where id = v_uid;
  v_state := private.citizen_state(v_uid);
  perform private.run_elections(v_state);
  perform private.run_laws(v_state);
  select * into s from public.states where id = v_state;
  select party_id into v_party from public.party_members where player_id = v_uid;

  return jsonb_build_object(
    'residence', (select jsonb_build_object('id', g.id, 'name', g.name) from public.regions g where g.id = p.home_region_id),
    'location', (select jsonb_build_object('id', g.id, 'name', g.name, 'state', st.name)
                 from public.regions g left join public.states st on st.id = g.state_id where g.id = p.region_id),
    'residence_next', case when p.residence_changed_at is null then null
                           else p.residence_changed_at + make_interval(secs => private.cfg('residence_cooldown_sec')) end,
    'state', case when s.id is null then null else jsonb_build_object(
      'id', s.id, 'name', s.name, 'color', s.color, 'tax_pct', s.work_tax_pct,
      'president', (select nickname from public.players where id = s.leader_id),
      'is_president', s.leader_id = v_uid,
      'capital', (select name from public.regions where id = s.capital_region_id),
      'regions', (select count(*) from public.regions where state_id = s.id),
      'citizens', (select count(*) from public.players pl join public.regions g on g.id = pl.home_region_id where g.state_id = s.id),
      'budget', coalesce((select jsonb_object_agg(item, amount) from public.state_budget where state_id = s.id), '{}'::jsonb),
      'market_tax_pct', s.market_tax_pct, 'borders_open', s.borders_open, 'travel_fee', s.travel_fee,
      'parliament_seats', private.state_seats(s.id), 'capital_id', s.capital_region_id,
      'capital_move_at', case when s.capital_moved_at is null then null else s.capital_moved_at + interval '5 days' end) end,
    'can_legislate', v_state is not null and private.can_legislate(v_uid, v_state),
    'seats_total', private.state_seats(s.id),
    'parliament', coalesce((
      select jsonb_agg(jsonb_build_object('party', coalesce(pa.name, 'Bağımsız'), 'color', coalesce(pa.color, '#ABA6D6'),
                                          'deputies', x.deputies, 'seats', x.seats) order by x.seats desc)
      from (select ps.party_id, count(*) as seats, jsonb_agg(pl.nickname order by pl.nickname) as deputies
            from public.parliament_seats ps join public.players pl on pl.id = ps.player_id
            where ps.state_id = v_state group by ps.party_id) x
      left join public.parties pa on pa.id = x.party_id), '[]'::jsonb),
    'parties', coalesce((
      select jsonb_agg(jsonb_build_object('id', pa.id, 'name', pa.name, 'color', pa.color, 'description', pa.description,
        'leader', (select nickname from public.players where id = pa.leader_id),
        'members', (select count(*) from public.party_members m where m.party_id = pa.id),
        'seats', (select count(*) from public.parliament_seats ps where ps.party_id = pa.id)) order by pa.created_at)
      from public.parties pa where pa.state_id = v_state), '[]'::jsonb),
    'my_party', case when v_party is null then null else (
      select jsonb_build_object('id', pa.id, 'name', pa.name, 'is_leader', pa.leader_id = v_uid,
        'members', coalesce((select jsonb_agg(jsonb_build_object('nickname', pl.nickname, 'level', pl.level,
                                 'leader', pl.id = pa.leader_id,
                                 'deputy', exists (select 1 from public.parliament_seats ps where ps.player_id = pl.id))
                               order by m.joined_at)
                             from public.party_members m join public.players pl on pl.id = m.player_id
                             where m.party_id = pa.id), '[]'::jsonb))
      from public.parties pa where pa.id = v_party) end,
    'party_create_gold', private.cfg('party_create_gold'),
    'elections', coalesce((
      select jsonb_agg(jsonb_build_object('id', e.id, 'kind', e.kind, 'ends_at', e.ends_at,
        'my_vote', (select coalesce(v.party_id::text, v.candidate_id::text) from public.election_votes v
                    where v.election_id = e.id and v.voter_id = v_uid),
        'i_am_candidate', exists (select 1 from public.election_candidates c where c.election_id = e.id and c.player_id = v_uid),
        'turnout', (select count(*) from public.election_votes v where v.election_id = e.id),
        'candidates', coalesce((select jsonb_agg(jsonb_build_object('id', c.player_id, 'nickname', pl.nickname, 'level', pl.level,
                                   'party', (select pa.name from public.party_members m join public.parties pa on pa.id = m.party_id
                                             where m.player_id = c.player_id)) order by c.registered_at)
                                from public.election_candidates c join public.players pl on pl.id = c.player_id
                                where c.election_id = e.id), '[]'::jsonb)) order by e.kind)
      from public.elections e where e.state_id = v_state and e.finished_at is null), '[]'::jsonb),
    'last_results', coalesce((
      select jsonb_agg(jsonb_build_object('kind', e.kind, 'finished_at', e.finished_at, 'result', e.result) order by e.finished_at desc)
      from (select * from public.elections where state_id = v_state and finished_at is not null order by finished_at desc limit 2) e), '[]'::jsonb),
    'laws', coalesce((
      select jsonb_agg(jsonb_build_object('id', l.id, 'kind', l.kind, 'title', l.title, 'status', l.status, 'note', l.note,
        'yes', l.yes, 'no', l.no, 'ends_at', l.ends_at, 'created_at', l.created_at,
        'proposer', (select nickname from public.players where id = l.proposed_by),
        'my_vote', (select yes from public.law_votes lv where lv.law_id = l.id and lv.voter_id = v_uid))
        order by l.status <> 'voting', l.created_at desc)
      from (select * from public.laws where state_id = v_state order by status <> 'voting', created_at desc limit 15) l), '[]'::jsonb),
    'my_regions', coalesce((
      select jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'dev_score', g.dev_score,
        'health', g.health_index, 'education', g.education_index, 'military', g.military_index, 'development', g.development_index,
        'resources', (select jsonb_object_agg(rr.resource, rr.idx) from public.region_resources rr where rr.region_id = g.id))
        order by g.name)
      from public.regions g where g.state_id = v_state), '[]'::jsonb),
    'war_targets', coalesce((
      select jsonb_agg(distinct jsonb_build_object('id', t.id, 'name', t.name, 'state', ts.name))
      from public.region_neighbors k
      join public.regions a on a.id in (k.a, k.b) and a.state_id = v_state
      join public.regions t on t.id = case when k.a = a.id then k.b else k.a end
      left join public.states ts on ts.id = t.state_id
      where t.state_id is distinct from v_state
        and not exists (select 1 from public.wars w where w.region_id = t.id and w.finished_at is null)), '[]'::jsonb),
    'costs', jsonb_build_object('war_gold', private.cfg('war_declare_gold'),
                                'build_gold', private.cfg('build_gold_per_level'), 'build_ore', private.cfg('build_ore_per_level'),
                                'develop_gold', private.cfg('develop_gold_per_level'))
  );
end;
$$;

CREATE OR REPLACE FUNCTION public.region_info(p_region bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  g public.regions;
  q record;
  v_my_state bigint;
  v_war bigint;
  b record;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  select * into p from public.players where id = v_uid;
  select * into g from public.regions where id = p_region;
  if not found then
    raise exception 'bölge bulunamadı';
  end if;
  perform private.refill_reserves(g.id);
  select * into q from private.travel_quote(p.region_id, g.id);
  select * into b from private.border_check(v_uid, g.id);
  perform private.resolve_wars();
  select id into v_my_state from public.states where leader_id = v_uid;
  select id into v_war from public.wars where region_id = g.id and finished_at is null limit 1;
  return jsonb_build_object(
    'state_id', g.state_id,
    'dev_score', g.dev_score,
    'war_id', v_war,
    -- Saldırı: yönettiğin devletin komşusu olan, başka devletin ili
    'can_attack', v_my_state is not null and v_war is null and g.state_id is distinct from v_my_state
                  and exists (select 1 from public.region_neighbors k
                              join public.regions n on n.id = case when k.a = g.id then k.b else k.a end
                              where (k.a = g.id or k.b = g.id) and n.state_id = v_my_state),
    -- Devrim: bulunduğun il, birden çok ili olan bir devlete bağlı
    'can_revolt', v_war is null and p.region_id = g.id and p.home_region_id = g.id and g.state_id is not null and v_my_state is null
                  and (select count(*) from public.regions where state_id = g.state_id) > 1,
    'id', g.id, 'name', g.name,
    'state', (select s.name from public.states s where s.id = g.state_id),
    'is_capital', exists (select 1 from public.states s where s.capital_region_id = g.id),
    'indexes', jsonb_build_object('health', g.health_index, 'education', g.education_index,
                                  'military', g.military_index, 'development', g.development_index),
    'resources', coalesce((
      select jsonb_agg(jsonb_build_object('key', rr.resource, 'idx', rr.idx) order by r.sort)
      from public.region_resources rr join public.resources r on r.key = rr.resource
      where rr.region_id = g.id), '[]'::jsonb),
    'factories', (select count(*) from public.factories where region_id = g.id),
    'present', (select count(*) from public.players where region_id = g.id),
    'residents', (select count(*) from public.players where home_region_id = g.id),
    'neighbors', coalesce((
      select jsonb_agg(n.name order by n.name)
      from public.region_neighbors k
      join public.regions n on n.id = case when k.a = g.id then k.b else k.a end
      where k.a = g.id or k.b = g.id), '[]'::jsonb),
    'travel', jsonb_build_object('km', q.km, 'seconds', q.seconds, 'money', q.money + b.fee, 'fee', b.fee, 'blocked', b.blocked),
    'governor', (select nickname from public.players where id = g.governor_id),
    'budget', coalesce((select jsonb_object_agg(item, amount) from public.region_budget where region_id = g.id and amount > 0), '{}'::jsonb)
  );
end;
$function$;

create or replace function public.travel(p_region bigint)
returns public.players
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  q record;
  b record;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.assert_not_traveling(v_uid);
  select * into p from public.players where id = v_uid for update;
  if p.region_id = p_region then
    raise exception 'zaten buradasın' using errcode = 'P0001';
  end if;
  if not exists (select 1 from public.regions where id = p_region) then
    raise exception 'bölge bulunamadı';
  end if;
  select * into q from private.travel_quote(p.region_id, p_region);
  select * into b from private.border_check(v_uid, p_region);
  if b.blocked then
    raise exception 'bu devletin sınırları kapalı; yalnız vatandaşları girebilir' using errcode = 'P0001';
  end if;
  if b.fee > 0 then
    perform private.change_balance(v_uid, 'money', -b.fee, 'travel_fee', jsonb_build_object('to', p_region, 'state', b.state_id));
    perform private.state_add(b.state_id, 'money', b.fee);
  end if;
  perform private.change_balance(v_uid, 'money', -q.money, 'travel',
    jsonb_build_object('from', p.region_id, 'to', p_region, 'km', q.km));
  update public.players
    set travel_to = p_region, travel_started_at = now(), travel_arrives_at = now() + make_interval(secs => q.seconds)
    where id = v_uid
    returning * into p;
  return p;
end;
$$;
