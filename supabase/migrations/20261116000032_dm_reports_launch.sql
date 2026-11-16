-- 32: Özel mesaj şikayeti ve açılış süreleri.
--   * Yalnızca mesajı ALAN oyuncu şikayet edebilir. Moderatör, şikayet edilen mesajı ve
--     aynı kişinin şikayetçiye attığı önceki 3 mesajı görür; başka özel yazışma görmez.
--   * Test için kısaltılan süreler gerçek değerlerine döner (yönetim panelinden değiştirilebilir).

create table if not exists public.dm_reports (
  id bigint generated always as identity primary key,
  dm_id bigint not null references public.dm_messages (id) on delete cascade,
  reporter_id uuid not null references public.players (id) on delete cascade,
  reason text check (char_length(reason) <= 140),
  created_at timestamptz not null default now(),
  resolved_at timestamptz,
  resolved_by uuid references public.players (id) on delete set null,
  unique (dm_id, reporter_id)
);
create index if not exists dm_reports_open_idx on public.dm_reports (created_at) where resolved_at is null;
create index if not exists dm_reports_reporter_idx on public.dm_reports (reporter_id);
create index if not exists dm_reports_resolver_idx on public.dm_reports (resolved_by);
alter table public.dm_reports enable row level security;
revoke all on public.dm_reports from anon, authenticated;

create or replace function public.report_dm(p_message bigint, p_reason text default null)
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
  if not exists (select 1 from public.dm_messages where id = p_message and receiver_id = v_uid) then
    raise exception 'mesaj bulunamadı' using errcode = 'P0001';
  end if;
  if (select count(*) from public.dm_reports where reporter_id = v_uid and created_at > now() - interval '1 day') >= 30 then
    raise exception 'bugün çok fazla şikayet gönderdin' using errcode = 'P0001';
  end if;
  insert into public.dm_reports (dm_id, reporter_id, reason) values (p_message, v_uid, left(nullif(btrim(p_reason), ''), 140))
    on conflict (dm_id, reporter_id) do nothing;
end;
$$;

create or replace function public.mod_dm_reports()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(1);
begin
  return coalesce((
    select jsonb_agg(jsonb_build_object(
        'report_id', r.id,
        'message_id', m.id,
        'author', a.nickname,
        'reporter', b.nickname,
        'body', m.body,
        'at', m.created_at,
        'reason', r.reason,
        'context', coalesce((
          select jsonb_agg(jsonb_build_object('body', c.body, 'at', c.created_at) order by c.id)
          from (select * from public.dm_messages c
                where c.sender_id = m.sender_id and c.receiver_id = m.receiver_id and c.id < m.id
                order by c.id desc limit 3) c), '[]'::jsonb)
      ) order by r.created_at)
    from (select * from public.dm_reports where resolved_at is null order by created_at limit 50) r
    join public.dm_messages m on m.id = r.dm_id
    join public.players a on a.id = m.sender_id
    join public.players b on b.id = r.reporter_id), '[]'::jsonb);
end;
$$;

-- p_delete: mesajı da sil (yalnızca şikayet edilen mesaj)
create or replace function public.mod_resolve_dm_report(p_report bigint, p_delete boolean default false)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_staff(1);
  m public.dm_messages;
begin
  select d.* into m from public.dm_reports r join public.dm_messages d on d.id = r.dm_id where r.id = p_report;
  if not found then
    raise exception 'şikayet bulunamadı' using errcode = 'P0001';
  end if;
  if p_delete then
    perform private.admin_log(v_uid, 'delete_dm', m.sender_id, jsonb_build_object('body', m.body));
    delete from public.dm_messages where id = m.id;
  else
    update public.dm_reports set resolved_at = now(), resolved_by = v_uid where dm_id = m.id and resolved_at is null;
    perform private.admin_log(v_uid, 'dismiss_dm_report', m.sender_id, jsonb_build_object('report', p_report));
  end if;
end;
$$;

revoke all on function public.report_dm(bigint, text), public.mod_dm_reports(), public.mod_resolve_dm_report(bigint, boolean) from public, anon;
grant execute on function public.report_dm(bigint, text), public.mod_dm_reports(), public.mod_resolve_dm_report(bigint, boolean) to authenticated;

-- ── Açılış süreleri
update public.game_config set value = 21600,   note = 'saldırı ve devrim süresi (6 saat)' where key = 'war_duration_sec';
update public.game_config set value = 86400,   note = 'seçimde oy verme süresi (1 gün)' where key = 'election_vote_sec';
update public.game_config set value = 604800,  note = 'meclis seçimleri arası (7 gün)' where key = 'parliament_cycle_sec';
update public.game_config set value = 1209600, note = 'başkanlık seçimleri arası (14 gün)' where key = 'president_cycle_sec';
