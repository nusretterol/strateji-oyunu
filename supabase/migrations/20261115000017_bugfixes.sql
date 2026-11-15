-- Hata taraması düzeltmeleri: kanun çift uygulanması, pazar yuvarlaması ve kilit sırası, silah miktarı, savaş bitişi, devrim adı.

CREATE OR REPLACE FUNCTION private.settle_law(p_law bigint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  l public.laws;
  v_voters integer;
begin
  select * into l from public.laws where id = p_law for update;
  if not found or l.status <> 'voting' then
    return;
  end if;
  v_voters := (select count(*) from public.parliament_seats where state_id = l.state_id)
            + case when exists (select 1 from public.states s where s.id = l.state_id and s.leader_id is not null
                                and not exists (select 1 from public.parliament_seats ps where ps.player_id = s.leader_id))
                   then 1 else 0 end;
  if l.yes * 2 > v_voters or (l.ends_at <= now() and l.yes > l.no) then
    perform private.apply_law(l.id);
  elsif (v_voters > 0 and l.no * 2 >= v_voters) or l.ends_at <= now() then
    update public.laws set status = 'rejected', finished_at = now() where id = l.id;
  end if;
end;
$function$;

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
      update public.state_budget set amount = amount - v_cost_gold
        where state_id = l.state_id and item = 'gold' and amount >= v_cost_gold;
      if not found then raise exception 'bütçede yeterli altın yok (% gerekli)', v_cost_gold; end if;
      update public.state_budget set amount = amount - v_cost_ore
        where state_id = l.state_id and item = 'ore' and amount >= v_cost_ore;
      if not found then raise exception 'bütçede yeterli cevher yok (% gerekli)', v_cost_ore; end if;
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
      update public.state_budget set amount = amount - v_cost_gold
        where state_id = l.state_id and item = 'gold' and amount >= v_cost_gold;
      if not found then raise exception 'bütçede yeterli altın yok (% gerekli)', v_cost_gold; end if;
      update public.region_resources rr set idx = v_level,
        reserve_max = v_level * (select reserve_base from public.resources where key = v_res)
        where rr.region_id = g.id and rr.resource = v_res;
      -- Kaynak yeni bulunduysa devlet fabrikası açılır
      insert into public.factories (owner_id, region_id, resource, name, level, wage_pct)
        select null, g.id, v_res, g.name || ' ' || r.name || ' Tesisi', 1, private.cfg('state_factory_wage_pct')::smallint
        from public.resources r where r.key = v_res
          and not exists (select 1 from public.factories f where f.region_id = g.id and f.resource = v_res and f.owner_id is null);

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

CREATE OR REPLACE FUNCTION public.take_offer(p_offer bigint, p_amount numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  o public.market_offers;
  v_amount numeric := round(p_amount, 2);
  v_total bigint;
  v_ref jsonb;
  v_owner uuid;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  -- İki oyuncunun satırı her zaman aynı sırayla kilitlenir (karşılıklı alımda kilitlenme olmasın)
  select player_id into v_owner from public.market_offers where id = p_offer;
  if v_owner is null then
    raise exception 'teklif artık yok' using errcode = 'P0001';
  end if;
  perform 1 from public.players where id in (v_uid, v_owner) order by id for update;
  select * into o from public.market_offers where id = p_offer for update;
  if not found then
    raise exception 'teklif artık yok' using errcode = 'P0001';
  end if;
  if o.player_id = v_uid then
    raise exception 'kendi teklifini kabul edemezsin' using errcode = 'P0001';
  end if;
  if v_amount is null or v_amount < 0.01 then
    raise exception 'miktar geçersiz' using errcode = 'P0001';
  end if;
  v_amount := least(v_amount, o.amount);
  if exists (select 1 from public.weapons where key = o.item) and v_amount <> floor(v_amount) then
    raise exception 'silahlar tam adet satılır' using errcode = 'P0001';
  end if;
  v_ref := jsonb_build_object('offer', o.id, 'item', o.item, 'amount', v_amount, 'price', o.price);

  if o.side = 'sell' then
    -- Alıcı: ben. Parayı öderim, malı alırım. Satıcı parayı alır (mal zaten emanette).
    v_total := ceil(v_amount * o.price);
    perform private.change_item(v_uid, 'money', -v_total, 'market_buy', v_ref);
    perform private.change_item(v_uid, o.item, v_amount, 'market_buy', v_ref);
    perform private.change_item(o.player_id, 'money', v_total, 'market_sell', v_ref);
    insert into public.market_trades (item, amount, price, total, seller_id, buyer_id)
      values (o.item, v_amount, o.price, v_total, o.player_id, v_uid);
  else
    -- Satıcı: ben. Malı veririm, emanetteki parayı alırım. Alıcı malı alır.
    -- Parça satışta aşağı yuvarlanır (emanet her zaman yeter), son parçada emanetin tamamı ödenir.
    if v_amount = o.amount then
      v_total := o.escrow_money;
    else
      v_total := least(o.escrow_money, floor(v_amount * o.price));
      if v_total < 1 then
        raise exception 'miktar çok küçük' using errcode = 'P0001';
      end if;
    end if;
    perform private.change_item(v_uid, o.item, -v_amount, 'market_sell', v_ref);
    perform private.change_item(v_uid, 'money', v_total, 'market_sell', v_ref);
    perform private.change_item(o.player_id, o.item, v_amount, 'market_buy', v_ref);
    update public.market_offers set escrow_money = escrow_money - v_total where id = o.id;
    insert into public.market_trades (item, amount, price, total, seller_id, buyer_id)
      values (o.item, v_amount, o.price, v_total, v_uid, o.player_id);
  end if;

  if v_amount = o.amount then
    delete from public.market_offers where id = o.id;
  else
    update public.market_offers set amount = amount - v_amount where id = o.id;
  end if;

  return jsonb_build_object('side', o.side, 'item', o.item, 'amount', v_amount, 'total', v_total);
end;
$function$;

CREATE OR REPLACE FUNCTION public.place_offer(p_side text, p_item text, p_amount numeric, p_price numeric)
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  v_amount numeric := round(p_amount, 2);
  v_price numeric := round(p_price, 2);
  v_escrow bigint := 0;
  v_id bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform 1 from public.players where id = v_uid for update;
  if not found then
    raise exception 'oyuncu bulunamadı';
  end if;
  if p_side not in ('sell', 'buy') or not exists (select 1 from public.resources where key = p_item) then
    raise exception 'geçersiz teklif' using errcode = 'P0001';
  end if;
  if v_amount is null or v_amount < 0.01 or v_amount > 1e12 then
    raise exception 'miktar geçersiz' using errcode = 'P0001';
  end if;
  if exists (select 1 from public.weapons where key = p_item) and v_amount <> floor(v_amount) then
    raise exception 'silahlar tam adet satılır' using errcode = 'P0001';
  end if;
  if v_price is null or v_price < 0.01 or v_price > private.cfg('market_max_price') then
    raise exception 'fiyat geçersiz' using errcode = 'P0001';
  end if;
  if (select count(*) from public.market_offers where player_id = v_uid) >= private.cfg('market_max_offers') then
    raise exception 'açık teklif sınırına ulaştın' using errcode = 'P0001';
  end if;

  if p_side = 'sell' then
    perform private.change_item(v_uid, p_item, -v_amount, 'market_escrow', jsonb_build_object('side', 'sell', 'price', v_price));
  else
    v_escrow := ceil(v_amount * v_price);
    perform private.change_item(v_uid, 'money', -v_escrow, 'market_escrow', jsonb_build_object('side', 'buy', 'item', p_item, 'price', v_price));
  end if;

  insert into public.market_offers (player_id, side, item, amount, price, escrow_money)
    values (v_uid, p_side, p_item, v_amount, v_price, v_escrow)
    returning id into v_id;
  return v_id;
end;
$function$;

CREATE OR REPLACE FUNCTION private.resolve_wars()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  w public.wars;
  v_count integer := 0;
  v_state bigint;
  v_name text;
  v_n integer;
  v_base text;
begin
  for w in
    select * from public.wars
    where finished_at is null and ends_at is not null and ends_at <= now()
    order by id
    for update skip locked
  loop
    v_count := v_count + 1;
    if w.attacker_damage > w.defender_damage then
      update public.wars set winner = 'attacker', finished_at = now() where id = w.id;
      if w.kind = 'attack' then
        update public.regions set state_id = w.attacker_state_id where id = w.region_id;
      elsif w.kind = 'revolution' then
        -- Yeni devlet: ilin adıyla; başlatan oyuncu yönetici (başka devleti yönetmiyorsa)
        select name || ' Cumhuriyeti' into v_base from public.regions where id = w.region_id;
        v_name := v_base;
        v_n := 1;
        while exists (select 1 from public.states where name = v_name) loop
          v_n := v_n + 1;
          v_name := v_base || ' ' || v_n;
        end loop;
        insert into public.states (name, gov_form, capital_region_id, leader_id, color)
          values (v_name, 'presidential', w.region_id,
                  case when exists (select 1 from public.states where leader_id = w.started_by) then null else w.started_by end,
                  (array['#FF8FD0', '#A98BFF', '#FFC83D', '#2EE6A6', '#FF5A6E', '#E0915A', '#7C8BA8'])[1 + w.id % 7])
          returning id into v_state;
        update public.regions set state_id = v_state where id = w.region_id;
      end if;
      -- Başkent el değiştirdiyse eski devlet kalan bir ilini başkent yapar
      update public.states s
        set capital_region_id = (select r.id from public.regions r where r.state_id = s.id order by r.dev_score desc, r.id limit 1)
        where s.id = w.defender_state_id and s.capital_region_id = w.region_id;
    else
      update public.wars set winner = 'defender', finished_at = now() where id = w.id;
    end if;
  end loop;
  return v_count;
end;
$function$;

CREATE OR REPLACE FUNCTION public.hit_war(p_war bigint, p_side text, p_energy integer, p_weapon text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid uuid := (select auth.uid());
  p public.players;
  w public.wars;
  v_step integer := private.cfg('work_energy')::integer;
  v_hits integer;
  v_damage bigint;
  v_xp integer;
  v_gold numeric := 0;
  v_side text := p_side;
  v_army bigint;
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  if p_energy is null or p_energy < v_step or p_energy % v_step <> 0 then
    raise exception 'enerji % katı olmalı', v_step using errcode = 'P0001';
  end if;
  perform private.resolve_wars();
  perform private.assert_not_traveling(v_uid);
  p := private.refresh_energy(v_uid);
  if p.energy < p_energy then
    raise exception 'yetersiz enerji' using errcode = 'P0001';
  end if;
  select * into w from public.wars where id = p_war for update;
  if not found or w.finished_at is not null or (w.ends_at is not null and w.ends_at <= now()) then
    raise exception 'savaş bitti' using errcode = 'P0001';
  end if;
  if w.kind = 'training' then
    v_side := 'attacker';
  elsif v_side not in ('attacker', 'defender') then
    raise exception 'taraf seç' using errcode = 'P0001';
  end if;

  v_hits := p_energy / v_step;
  if p_weapon is not null then
    if not exists (select 1 from public.weapons where key = p_weapon) then
      raise exception 'geçersiz silah' using errcode = 'P0001';
    end if;
    perform private.change_item(v_uid, p_weapon, -v_hits, 'war_use', jsonb_build_object('war', w.id));
  end if;
  v_damage := round(private.damage_per_10(p, p_weapon) * v_hits);
  -- Ordu emrine uyan askere hasar bonusu
  select a.id into v_army
    from public.army_members m join public.armies a on a.id = m.army_id
    where m.player_id = v_uid;
  if v_army is not null and exists (select 1 from public.armies a
                                    where a.id = v_army and a.target_war_id = w.id and a.target_side = v_side) then
    v_damage := round(v_damage * (1 + private.cfg('army_order_bonus')));
  end if;
  v_xp := (private.cfg('war_xp_per_10') * v_hits)::integer;

  update public.players set energy = energy - p_energy where id = v_uid;
  perform private.add_xp(v_uid, v_xp);
  if w.kind = 'training' then
    v_gold := round(private.cfg('training_gold_per_10') * v_hits, 2);
    if v_gold > 0 then
      perform private.change_balance(v_uid, 'gold', v_gold, 'training_war', jsonb_build_object('war', w.id));
    end if;
  end if;

  if v_side = 'attacker' then
    update public.wars set attacker_damage = attacker_damage + v_damage where id = w.id;
  else
    update public.wars set defender_damage = defender_damage + v_damage where id = w.id;
  end if;
  insert into public.war_damage (war_id, player_id, side, damage)
    values (w.id, v_uid, v_side, v_damage)
    on conflict (war_id, player_id, side) do update set damage = public.war_damage.damage + excluded.damage;

  if v_army is not null then
    update public.armies set total_damage = total_damage + v_damage where id = v_army;
    update public.army_members set damage = damage + v_damage where player_id = v_uid;
  end if;

  return jsonb_build_object('damage', v_damage, 'xp', v_xp, 'gold', v_gold, 'side', v_side);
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
begin
  if v_uid is null then
    raise exception 'giriş gerekli';
  end if;
  perform private.clean_citizenship(v_uid);
  v_state := private.citizen_state(v_uid);
  if v_state is null or not private.can_legislate(v_uid, v_state) then
    raise exception 'kanunu milletvekilleri ve başkan önerir' using errcode = 'P0001';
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
