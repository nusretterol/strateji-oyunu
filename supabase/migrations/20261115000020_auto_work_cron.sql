-- Otomatik çalışma zamanlayıcısı (her 30 dakikada). pg_cron yoksa (yerel test) atlanır.
do $$
begin
  if exists (select 1 from pg_available_extensions where name = 'pg_cron') then
    create extension if not exists pg_cron;
    perform cron.schedule('auto-work', '*/30 * * * *', 'select private.run_auto_work()');
  end if;
end $$;
