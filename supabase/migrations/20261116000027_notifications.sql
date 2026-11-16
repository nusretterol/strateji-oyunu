-- Oyun içi bildirim kutusu: oyuncuyu ilgilendiren olaylar tek yerde toplanır.
-- Bildirimler tetikleyicilerle yazılır; oyuncu yalnız kendi bildirimlerini RPC ile okur.

create table public.notifications (
  id bigint generated always as identity primary key,
  player_id uuid not null references public.players (id) on delete cascade,
  kind text not null,
  params jsonb not null default '{}'::jsonb,
  route text,
  created_at timestamptz not null default now(),
  read_at timestamptz
);
create index notifications_player_idx on public.notifications (player_id, id desc);
create index notifications_unread_idx on public.notifications (player_id) where read_at is null;
alter table public.notifications enable row level security;

create or replace function private.notify(p_player uuid, p_kind text, p_params jsonb, p_route text default null)
returns void
language sql
security definer
set search_path = ''
as $$
  insert into public.notifications (player_id, kind, params, route)
  select p_player, p_kind, coalesce(p_params, '{}'::jsonb), p_route
  where p_player is not null;
$$;

-- Pazar: teklifi alınan (o an orada olmayan) taraf bildirim alır
create or replace function private.trg_notify_trade()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_actor uuid := (select auth.uid());
  v_owner uuid;
begin
  v_owner := case when new.seller_id is distinct from v_actor then new.seller_id else new.buyer_id end;
  if v_owner is not null and v_owner is distinct from v_actor then
    perform private.notify(v_owner,
      case when v_owner = new.seller_id then 'market_sold' else 'market_bought' end,
      jsonb_build_object('item', new.item, 'amount', new.amount, 'total', new.total), '/pazar');
  end if;
  return new;
end;
$$;
create trigger market_trades_notify after insert on public.market_trades
  for each row execute function private.trg_notify_trade();

-- Savaş bitti: savaşa katılan herkes sonucu öğrenir
create or replace function private.trg_notify_war_end()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_region text;
begin
  if old.finished_at is null and new.finished_at is not null and new.kind <> 'training' then
    select name into v_region from public.regions where id = new.region_id;
    insert into public.notifications (player_id, kind, params, route)
    select d.player_id, 'war_end',
           jsonb_build_object('war', new.id, 'kind', new.kind, 'region', v_region, 'won', d.side = new.winner,
                              'damage', sum(d.damage)),
           '/savas'
    from public.war_damage d where d.war_id = new.id
    group by d.player_id, d.side;
  end if;
  return new;
end;
$$;
create trigger wars_notify_end after update of finished_at on public.wars
  for each row execute function private.trg_notify_war_end();

-- Yeni savaş: saldırılan devletin vatandaşları haber alır (en fazla 500 kişi)
create or replace function private.trg_notify_war_start()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_region text;
begin
  if new.kind <> 'training' and new.defender_state_id is not null then
    select name into v_region from public.regions where id = new.region_id;
    insert into public.notifications (player_id, kind, params, route)
    select p.id, 'war_attacked', jsonb_build_object('war', new.id, 'kind', new.kind, 'region', v_region), '/savas'
    from public.players p join public.regions g on g.id = p.home_region_id
    where g.state_id = new.defender_state_id
    order by p.seen_at desc
    limit 500;
  end if;
  return new;
end;
$$;
create trigger wars_notify_start after insert on public.wars
  for each row execute function private.trg_notify_war_start();

-- Kanun: önerildiğinde oy hakkı olanlara, sonuçlanınca önerene
create or replace function private.trg_notify_law()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if tg_op = 'INSERT' then
    insert into public.notifications (player_id, kind, params, route)
    select x.pid, 'law_vote', jsonb_build_object('law', new.id, 'title', new.title), '/siyaset'
    from (
      select ps.player_id as pid from public.parliament_seats ps where ps.state_id = new.state_id
      union
      select s.leader_id from public.states s where s.id = new.state_id and s.leader_id is not null
    ) x
    where x.pid is distinct from new.proposed_by;
  elsif old.status = 'voting' and new.status <> 'voting' then
    perform private.notify(new.proposed_by, 'law_result',
      jsonb_build_object('law', new.id, 'title', new.title, 'status', new.status), '/siyaset');
  end if;
  return new;
end;
$$;
create trigger laws_notify after insert or update of status on public.laws
  for each row execute function private.trg_notify_law();

-- Meclise girdin / başkan seçildin
create or replace function private.trg_notify_seat()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  perform private.notify(new.player_id, 'deputy', jsonb_build_object('state', (select name from public.states where id = new.state_id)), '/siyaset');
  return new;
end;
$$;
create trigger parliament_seats_notify after insert on public.parliament_seats
  for each row execute function private.trg_notify_seat();

create or replace function private.trg_notify_president()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.leader_id is not null and new.leader_id is distinct from old.leader_id then
    perform private.notify(new.leader_id, 'president', jsonb_build_object('state', new.name), '/siyaset');
  end if;
  return new;
end;
$$;
create trigger states_notify_president after update of leader_id on public.states
  for each row execute function private.trg_notify_president();

-- Komutan yeni hedef gösterdi: ordudaki herkes (komutan hariç)
create or replace function private.trg_notify_army_order()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_region text;
begin
  if new.target_war_id is not null and (new.target_war_id is distinct from old.target_war_id or new.target_side is distinct from old.target_side) then
    select g.name into v_region from public.wars w left join public.regions g on g.id = w.region_id where w.id = new.target_war_id;
    insert into public.notifications (player_id, kind, params, route)
    select m.player_id, 'army_order', jsonb_build_object('army', new.name, 'region', v_region, 'side', new.target_side), '/savas'
    from public.army_members m where m.army_id = new.id and m.player_id is distinct from new.commander_id;
  end if;
  return new;
end;
$$;
create trigger armies_notify_order after update of target_war_id, target_side on public.armies
  for each row execute function private.trg_notify_army_order();

-- Stat eğitimi bitti
create or replace function private.trg_notify_event()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.kind = 'stat_done' then
    perform private.notify(new.player_id, 'stat_done', new.params, '/statlar');
  end if;
  return new;
end;
$$;
create trigger player_events_notify after insert on public.player_events
  for each row execute function private.trg_notify_event();

-- Okuma
create or replace function public.my_notifications(p_limit integer default 40)
returns jsonb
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
  perform private.resolve_wars();
  return jsonb_build_object(
    'unread', (select count(*) from public.notifications where player_id = v_uid and read_at is null),
    'items', coalesce((
      select jsonb_agg(jsonb_build_object('id', n.id, 'kind', n.kind, 'params', n.params, 'route', n.route,
                                          'at', n.created_at, 'read', n.read_at is not null) order by n.id desc)
      from (select * from public.notifications where player_id = v_uid order by id desc limit least(greatest(coalesce(p_limit, 40), 1), 100)) n
    ), '[]'::jsonb));
end;
$$;

create or replace function public.unread_notifications()
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select count(*)::integer from public.notifications where player_id = (select auth.uid()) and read_at is null;
$$;

-- Okundu işaretler; 30 günden eski okunmuşları da temizler
create or replace function public.mark_notifications_read()
returns void
language sql
security definer
set search_path = ''
as $$
  update public.notifications set read_at = now() where player_id = (select auth.uid()) and read_at is null;
  delete from public.notifications where player_id = (select auth.uid()) and read_at is not null and created_at < now() - interval '30 days';
$$;

revoke all on function private.notify(uuid, text, jsonb, text) from public, anon, authenticated;
revoke all on function public.my_notifications(integer), public.unread_notifications(), public.mark_notifications_read() from public, anon;
grant execute on function public.my_notifications(integer), public.unread_notifications(), public.mark_notifications_read() to authenticated;
