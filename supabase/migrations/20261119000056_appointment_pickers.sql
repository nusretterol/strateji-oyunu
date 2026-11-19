-- Atamalar seçimle: lider bakanı milletvekilleri arasından, valiyi o ilde ikamet edenler arasından seçer.
-- appointment_candidates listeyi verir; atama fonksiyonları kuralları sunucuda da uygular.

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
    if not exists (select 1 from public.parliament_seats where state_id = s.id and player_id = v_new) then
      raise exception 'bakanlar milletvekilleri arasından seçilir' using errcode = 'P0001';
    end if;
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
  if g.autonomy_id is not null and g.autonomy_id <> g.id then
    raise exception 'bu il bir özerkliğin parçası; vali özerkliğin merkezine atanır' using errcode = 'P0001';
  end if;
  if nullif(trim(coalesce(p_nickname, '')), '') is not null then
    v_new := private.check_appointee(p_nickname, s.id, v_uid);
    -- Vali o ilde (özerklikse özerkliğin bir ilinde) ikamet etmeli
    if not exists (select 1 from public.players pl join public.regions h on h.id = pl.home_region_id
                   where pl.id = v_new and (h.id = g.id or (g.autonomy_id = g.id and h.autonomy_id = g.id))) then
      raise exception 'vali o ilde ikamet eden biri olmalı' using errcode = 'P0001';
    end if;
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

create or replace function public.appointment_candidates(p_kind text, p_region bigint default null)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  s public.states := private.leader_state((select auth.uid()));
  g public.regions;
begin
  if p_kind = 'minister' then
    return coalesce((
      select jsonb_agg(jsonb_build_object('nickname', pl.nickname, 'level', pl.level,
               'party', (select name from public.parties where id = ps.party_id),
               'office', coalesce((select office from public.state_offices where player_id = pl.id),
                                  case when exists (select 1 from public.regions where governor_id = pl.id) then 'governor' end))
             order by pl.level desc, pl.nickname)
      from public.parliament_seats ps join public.players pl on pl.id = ps.player_id
      where ps.state_id = s.id and pl.id <> s.leader_id), '[]'::jsonb);
  elsif p_kind = 'governor' then
    select * into g from public.regions where id = p_region;
    if not found or g.state_id is distinct from s.id then
      raise exception 'yalnız kendi illerine vali atanır' using errcode = 'P0001';
    end if;
    return coalesce((
      select jsonb_agg(jsonb_build_object('nickname', pl.nickname, 'level', pl.level, 'region', h.name,
               'party', (select pa.name from public.party_members m join public.parties pa on pa.id = m.party_id where m.player_id = pl.id),
               'office', coalesce((select office from public.state_offices where player_id = pl.id),
                                  case when exists (select 1 from public.regions where governor_id = pl.id) then 'governor' end))
             order by pl.level desc, pl.nickname)
      from public.players pl join public.regions h on h.id = pl.home_region_id
      where pl.id <> s.leader_id and (h.id = g.id or (g.autonomy_id = g.id and h.autonomy_id = g.id))), '[]'::jsonb);
  end if;
  raise exception 'geçersiz seçim' using errcode = 'P0001';
end;
$$;
revoke all on function public.appointment_candidates(text, bigint) from public, anon;
grant execute on function public.appointment_candidates(text, bigint) to authenticated;
