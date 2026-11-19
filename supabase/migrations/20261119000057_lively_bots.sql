-- Botlar daha canlı: savaşlarda enerjilerinin çoğunu cepheye verir, savaş yokken eğitim savaşında idman yapar,
-- 5 dakikada bir hareket eder. Sohbete her dakika kısa, doğal mesajlar yazar; oyuncuların mesajlarına ve
-- özel mesajlarına kısa cevap verir (yeni gelene hoş geldin der). bot_chat_enabled = 0 ile sohbet kapanır.

create or replace function private.bot_economy(p_bot uuid, p_persona text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  p public.players;
  v_f bigint;
  v_res text;
  v_e integer;
  v_war_e integer;
  v_war bigint;
  v_side text;
  v_state bigint;
begin
  p := private.refresh_energy(p_bot);
  if p.travel_to is not null then
    return;
  end if;
  -- Stat eğitimi
  if not exists (select 1 from public.perk_training where player_id = p_bot) and random()::numeric < 0.7 then
    begin
      perform public.start_perk(case when p_persona = 'soldier' then (array['strength', 'strength', 'endurance'])[1 + floor(random()::numeric * 3)::integer]
                                     else (array['strength', 'education', 'endurance'])[1 + floor(random()::numeric * 3)::integer] end, 'money');
    exception when others then null;
    end;
  end if;
  -- İş: fabrikası yoksa, başka ildeyse ya da ara sıra daha iyisine geçer
  if p.factory_id is null or random()::numeric < 0.05
     or (select region_id from public.factories where id = p.factory_id) is distinct from p.region_id then
    select f.id into v_f from public.factories f
      join public.region_resources rr on rr.region_id = f.region_id and rr.resource = f.resource
      where f.region_id = p.region_id and rr.reserve > 0 and (f.owner_id is null or f.owner_id <> p_bot)
      order by f.wage_pct * rr.idx * (0.8 + random()::numeric * 0.4) desc limit 1;
    if v_f is not null then
      begin
        perform public.join_factory(v_f);
      exception when others then null;
      end;
    end if;
  end if;
  -- Zenginler: fabrika kurar, ara sıra yükseltir
  if p_persona = 'tycoon' and random()::numeric < 0.3 then
    if (select count(*) from public.factories where owner_id = p_bot) < 2 and p.money > 800000 and p.gold >= 15 then
      select rr.resource into v_res from public.region_resources rr
        where rr.region_id = p.region_id and rr.idx > 0 order by rr.idx * (0.5 + random()::numeric) desc limit 1;
      if v_res is not null then
        begin
          perform public.build_factory(v_res, left(p.nickname || ' ' || (select name from public.resources where key = v_res), 30),
                                       40 + floor(random()::numeric * 16)::integer);
        exception when others then null;
        end;
      end if;
    elsif random()::numeric < 0.3 then
      select id into v_f from public.factories where owner_id = p_bot and upgrade_until is null order by level, id limit 1;
      if v_f is not null then
        begin
          perform public.upgrade_factory(v_f);
        exception when others then null;
        end;
      end if;
    end if;
  end if;
  -- Enerji: devletinin savaşı varsa bir kısmı cepheye, kalanı çalışmaya
  v_e := (p.energy / 10) * 10;
  if v_e < 10 then
    return;
  end if;
  v_state := private.citizen_state(p_bot);
  -- Savaş: devletinin savaşı varsa askerlerin hepsi, diğerlerinin çoğu enerjisinin büyük kısmını cepheye verir
  if v_state is not null then
    select x.id, case when x.attacker_state_id = v_state then 'attacker' else 'defender' end into v_war, v_side
      from public.wars x
      where x.finished_at is null and (x.ends_at is null or x.ends_at > now()) and x.kind <> 'training'
        and v_state in (x.attacker_state_id, x.defender_state_id)
      order by random()::numeric limit 1;
  end if;
  if v_war is not null and (p_persona = 'soldier' or random()::numeric < 0.7) then
    v_war_e := case when p_persona = 'soldier' then v_e else greatest(10, ((v_e * (5 + floor(random()::numeric * 4))::integer / 10) / 10) * 10) end;
    begin
      perform public.hit_war(v_war, v_side, v_war_e, null);
      v_e := v_e - v_war_e;
    exception when others then null;
    end;
  elsif v_war is null and random()::numeric < (case when p_persona = 'soldier' then 0.35 else 0.12 end) then
    -- Savaş yoksa ara sıra eğitim savaşında idman yapar
    select id into v_war from public.wars where kind = 'training' and finished_at is null order by id limit 1;
    if v_war is not null then
      v_war_e := least(v_e, 10 * (1 + floor(random()::numeric * 3))::integer);
      begin
        perform public.hit_war(v_war, 'attacker', v_war_e, null);
        v_e := v_e - v_war_e;
      exception when others then null;
      end;
    end if;
  end if;
  if v_e >= 10 then
    begin
      perform public.work(v_e);
    exception when others then null;
    end;
  end if;
end;
$$;

-- Rastgele bir öğe
create or replace function private.pick(p text[])
returns text
language sql
volatile
set search_path = ''
as $$
  select p[1 + floor(random() * cardinality(p))::integer];
$$;

-- Bot sohbet satırı (tür + bağlam). Yabancı botlar dünya kanalında çoğunlukla İngilizce kısa yazar.
create or replace function private.bot_line(p_kind text, p_foreign boolean, p_ctx jsonb default '{}'::jsonb)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v text;
  h integer := extract(hour from now() at time zone 'Europe/Istanbul')::integer;
begin
  if p_foreign and random() < 0.75 and p_kind in ('greet', 'generic', 'market', 'react', 'answer', 'welcome') then
    v := case p_kind
      when 'greet' then private.pick(array['hi all', 'hello', 'hey guys', 'hi', 'evening all', 'morning'])
      when 'market' then private.pick(array['anyone selling {res}?', '{res} prices are crazy today', 'buying {res}, cheap pls', 'selling some {res}'])
      when 'welcome' then private.pick(array['welcome {n}', 'hi {n}, welcome', 'welcome :)'])
      when 'answer' then private.pick(array['not sure', 'check the market tab', 'idk', 'yes', 'no idea tbh', 'i think so'])
      when 'react' then private.pick(array['lol', 'gg', 'nice', 'true', 'haha', 'ok'])
      else private.pick(array['gg', 'nice game', 'my factory finally upgraded', 'need more energy lol', 'anyone online?', 'lvl up finally'])
    end;
  else
    v := case p_kind
      when 'greet' then case
        when h between 5 and 10 then private.pick(array['günaydın', 'günaydın millet', 'gnydn', 'günaydın herkese', 'sabah sabah fabrikadayız'])
        when h between 18 and 23 then private.pick(array['iyi akşamlar', 'akşamlar hayırlı olsun', 'iyi akşamlar millet', 'selamlar'])
        when h between 0 and 4 then private.pick(array['kimse uyumuyor mu', 'gece mesaisi', 'uykum yok yine', 'selam gece kuşları'])
        else private.pick(array['selam millet', 'slm', 'selamlar', 'naber herkese', 'selam', 'herkese selam']) end
      when 'war' then private.pick(array['{r} cephesine gelin', '{r} için vuruyoruz, enerjisi olan gelsin', 'saldırı sürüyor herkes cepheye',
                                         '{r} düşmesin arkadaşlar', 'tank olan varsa {r} cephesine', 'bugün {r} bizim olur', 'cepheye geldim, devam',
                                         'enerjimi {r} için harcadım', 'hasar sıralamasında üstteyiz', 'az kaldı vurun'])
      when 'election' then private.pick(array['seçimde oyunuzu kullanın', 'oylar {p} diyor', 'meclis seçimi bitiyor oy vermeyen kalmasın',
                                              'kim aday olacak', 'oyumu kullandım', '{p} meclise girer bence'])
      when 'market' then private.pick(array['{res} fiyatları düştü', '{res} satan var mı uygun', 'pazarda {res} bol şu an', 'altın alacak var mı',
                                            '{res} aldım biraz', 'depo doldu yine', 'kömür fiyatı ne olur sizce', '{res} satıyorum ucuz'])
      when 'party' then private.pick(array['{p} olarak meclise gireceğiz', 'herkes oy versin', 'partiye yeni üye lazım', 'iyi gidiyoruz',
                                           'seçime az kaldı', 'arkadaşları da çağırın partiye', 'toplanalım bi ara'])
      when 'welcome' then private.pick(array['hoş geldin {n}', '{n} hoş geldin', 'hoşgeldin {n}, bi sorun olursa sor', 'hoş geldin', 'hg {n}'])
      when 'answer' then private.pick(array['valla bilmiyorum', 'pazar sekmesine bak', 'bence de', 'evet', 'yok sanmıyorum', 'olabilir',
                                            'ekonomi sekmesinde yazıyor', 'ben de merak ediyorum', 'galiba evet'])
      when 'react' then private.pick(array['haha', 'aynen', 'katılıyorum', 'doğru', 'eyvallah', '+1', 'aynen öyle', 'hahah', 'he valla'])
      else private.pick(array['enerji bitti yine', 'fabrikayı yükselttim sonunda', 'seviye atladım', 'oyun güzelleşiyor', 'maaşlar iyi bu aralar',
                              'hangi fabrika daha çok kazandırıyor', 'kimse yok mu', 'çalışmaya devam', 'güç statı mı eğitim mi',
                              'bugün baya kazandım', 'premium alan var mı değiyor mu', 'yeni fabrika kurdum', 'kömür işi iyi'])
    end;
  end if;
  v := replace(v, '{r}', coalesce(p_ctx ->> 'r', 'cephe'));
  v := replace(v, '{p}', coalesce(p_ctx ->> 'p', 'bizim parti'));
  v := replace(v, '{n}', coalesce(p_ctx ->> 'n', ''));
  v := replace(v, '{res}', coalesce(p_ctx ->> 'res',
         private.pick(case when p_foreign then array['oil', 'ore', 'coal', 'gas', 'gold'] else array['petrol', 'cevher', 'kömür', 'doğalgaz', 'uranyum', 'elmas'] end)));
  return btrim(v);
end;
$$;

-- Bir kanalda yazabilecek, son birkaç dakikadır yazmamış rastgele bot
create or replace function private.bot_for_channel(p_channel text)
returns uuid
language sql
volatile
security definer
set search_path = ''
as $$
  select b.player_id from private.bots b join public.players p on p.id = b.player_id
  where (p.muted_until is null or p.muted_until < now()) and (p.banned_until is null or p.banned_until < now())
    and case
      when p_channel = 'world' then true
      when p_channel like 'state:%' then private.citizen_state(p.id) = split_part(p_channel, ':', 2)::bigint
      when p_channel like 'party:%' then exists (select 1 from public.party_members m where m.player_id = p.id and m.party_id = split_part(p_channel, ':', 2)::bigint)
      else false end
    and not exists (select 1 from public.chat_messages c where c.player_id = p.id and c.created_at > now() - interval '15 minutes')
  order by b.activity * random() desc
  limit 1;
$$;

create or replace function private.bot_say(p_bot uuid, p_channel text, p_body text)
returns boolean
language plpgsql
security definer
set search_path = ''
as $$
begin
  if p_bot is null or p_body is null or p_body = '' then
    return false;
  end if;
  perform set_config('request.jwt.claim.sub', p_bot::text, true);
  perform public.send_message(p_channel, p_body);
  return true;
exception when others then
  return false;
end;
$$;

-- Her dakika: botlar sohbete yazar, oyuncuların mesajlarına ve özel mesajlarına kısa cevap verir
create or replace function private.run_bot_chat()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  d record;
  c record;
  s record;
  v_bot uuid;
  v_foreign boolean;
  v_body text;
  v_kind text;
  v_ctx jsonb;
  v_n integer := 0;
begin
  if coalesce(private.cfg('bots_enabled'), 0) = 0 or coalesce(private.cfg('bot_chat_enabled'), 1) = 0 then
    return 0;
  end if;

  -- 1) Özel mesajlara cevap (birkaç dakika gecikmeyle; çok yazışınca meşgul görünür)
  for d in
    select distinct on (m.receiver_id, m.sender_id) m.receiver_id as bot, m.sender_id as human, m.body, h.nickname as human_nick
    from public.dm_messages m
    join private.bots b on b.player_id = m.receiver_id
    join public.players h on h.id = m.sender_id and not h.is_bot
    where m.created_at > now() - interval '3 hours' and m.created_at < now() - interval '1 minute'
      and not exists (select 1 from public.dm_messages r where r.sender_id = m.receiver_id and r.receiver_id = m.sender_id and r.created_at > m.created_at)
    order by m.receiver_id, m.sender_id, m.id desc
  loop
    continue when random() < 0.45;
    continue when (select count(*) from public.dm_messages where sender_id = d.bot and receiver_id = d.human and created_at > now() - interval '3 hours') >= 4;
    v_body := case
      when d.body ~* '(^|\s)(selam|merhaba|slm|sa|selamün|hey|hi|hello)' then private.pick(array['selam', 'as', 'selam naber', 'merhaba', 'selam, buyur'])
      when d.body ~* 'parti' then private.pick(array['partiye gelirsen seviniriz', 'bizim partide yer var', 'düşünürüm', 'şu an başka partideyim ama bakarız'])
      when d.body ~* '(oy|seçim)' then private.pick(array['tamam oy veririm', 'bakarım', 'kime vereceğimi bilmiyorum daha', 'olur'])
      when d.body ~* '(savaş|cephe|vur|hasar)' then private.pick(array['cepheye geliyorum', 'enerjim bitti, dolunca vururum', 'tamam vururum', 'nerede savaş var'])
      when d.body ~* '(para|altın|ödünç|borç|yardım)' then private.pick(array['valla bende de pek yok', 'şu an veremem kusura bakma', 'pazardan bakabilirsin'])
      when d.body like '%?%' then private.pick(array['valla bilmiyorum', 'evet', 'yok', 'olabilir', 'bakarım bi', 'sonra konuşalım, fabrikadayım şu an'])
      else private.pick(array['eyvallah', 'tamamdır', 'olur', 'anladım', 'haha tamam', 'okey', 'tamam'])
    end;
    begin
      perform set_config('request.jwt.claim.sub', d.bot::text, true);
      perform public.send_dm(d.human_nick, v_body);
      update public.dm_messages set read_at = now() where receiver_id = d.bot and sender_id = d.human and read_at is null;
      v_n := v_n + 1;
    exception when others then null;
    end;
  end loop;

  -- 2) Oyuncunun kanaldaki son mesajına cevap (yeni gelene hoş geldin, soruya kısa cevap, tepki)
  for c in
    select m.id, m.channel, m.body, m.nickname, p.created_at as joined,
           not exists (select 1 from public.chat_messages o where o.player_id = m.player_id and o.id < m.id) as first_msg
    from public.chat_messages m join public.players p on p.id = m.player_id and not p.is_bot
    where m.created_at > now() - interval '4 minutes' and m.created_at < now() - interval '15 seconds'
      and not exists (select 1 from public.chat_messages r join public.players rp on rp.id = r.player_id and rp.is_bot
                      where r.channel = m.channel and r.id > m.id)
    order by m.id desc limit 3
  loop
    continue when random() < 0.4;
    v_bot := private.bot_for_channel(c.channel);
    continue when v_bot is null;
    v_foreign := (select g.country <> 'Türkiye' from public.players p join public.regions g on g.id = p.home_region_id where p.id = v_bot);
    v_kind := case when c.first_msg and c.joined > now() - interval '2 days' then 'welcome'
                   when c.body ~* '(^|\s)(selam|merhaba|slm|sa|günaydın|iyi akşamlar|hey|hi|hello)' then 'greet'
                   when c.body like '%?%' then 'answer'
                   else 'react' end;
    v_body := private.bot_line(v_kind, v_foreign and c.channel = 'world', jsonb_build_object('n', c.nickname));
    if v_kind = 'greet' and random() < 0.5 then
      v_body := v_body || ' ' || c.nickname;
    end if;
    if private.bot_say(v_bot, c.channel, v_body) then
      v_n := v_n + 1;
    end if;
  end loop;

  -- 3) Kendiliğinden konuşma: dünya kanalı, devlet ve parti kanalları
  if random() < 0.3 then
    v_bot := private.bot_for_channel('world');
    if v_bot is not null then
      v_foreign := (select g.country <> 'Türkiye' from public.players p join public.regions g on g.id = p.home_region_id where p.id = v_bot);
      v_kind := private.pick(array['greet', 'generic', 'generic', 'market', 'market', 'react']);
      if private.bot_say(v_bot, 'world', private.bot_line(v_kind, v_foreign)) then
        v_n := v_n + 1;
      end if;
    end if;
  end if;
  for s in select st.id,
                  (select g.name from public.wars w join public.regions g on g.id = w.region_id
                   where w.finished_at is null and w.kind <> 'training' and st.id in (w.attacker_state_id, w.defender_state_id)
                   order by random() limit 1) as war_region,
                  (select pa.name from public.elections e join public.parties pa on pa.state_id = e.state_id
                   where e.state_id = st.id and e.finished_at is null and e.kind = 'parliament' order by random() limit 1) as party
           from public.states st loop
    continue when random() > case when s.war_region is not null then 0.25 when s.party is not null then 0.12 else 0.05 end;
    v_bot := private.bot_for_channel('state:' || s.id);
    continue when v_bot is null;
    v_kind := case when s.war_region is not null and random() < 0.7 then 'war'
                   when s.party is not null and random() < 0.6 then 'election'
                   else private.pick(array['greet', 'generic', 'market']) end;
    if private.bot_say(v_bot, 'state:' || s.id, private.bot_line(v_kind, false, jsonb_build_object('r', s.war_region, 'p', s.party))) then
      v_n := v_n + 1;
    end if;
  end loop;
  for s in select pa.id, pa.name from public.parties pa
           where exists (select 1 from public.party_members m join private.bots b on b.player_id = m.player_id where m.party_id = pa.id) loop
    continue when random() > 0.03;
    v_bot := private.bot_for_channel('party:' || s.id);
    continue when v_bot is null;
    if private.bot_say(v_bot, 'party:' || s.id, private.bot_line('party', false, jsonb_build_object('p', s.name))) then
      v_n := v_n + 1;
    end if;
  end loop;
  perform set_config('request.jwt.claim.sub', '', true);
  return v_n;
end;
$$;

revoke all on function private.pick(text[]), private.bot_line(text, boolean, jsonb), private.bot_for_channel(text),
  private.bot_say(uuid, text, text), private.run_bot_chat() from public, anon, authenticated;

insert into public.game_config (key, value, note) values ('bot_chat_enabled', 1, 'botlar sohbete yazsın mı (1/0)')
on conflict (key) do nothing;

do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('bots', '*/5 * * * *', 'select private.run_bots()');
    perform cron.schedule('bot-chat', '* * * * *', 'select private.run_bot_chat()');
  end if;
end;
$$;
