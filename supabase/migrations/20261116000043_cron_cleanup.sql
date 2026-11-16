-- Zamanlanmış görev kayıtları (bildirim göndericisi 15 sn'de bir çalışır) her gece temizlenir; son 2 gün kalır.
do $$
begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('cron-history-cleanup', '13 3 * * *',
      $c$delete from cron.job_run_details where end_time < now() - interval '2 days'$c$);
  end if;
end;
$$;
