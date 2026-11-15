-- Güvenlik denetimi düzeltmesi: SECURITY DEFINER görünüm (player_profiles) kaldırıldı.
-- Yerine sütun bazlı izin: oturum açmış herkes diğer oyuncuların yalnızca herkese açık
-- sütunlarını (takma ad, seviye, bölge) okuyabilir. Bakiye, enerji, xp gibi sütunlar
-- doğrudan okunamaz; oyuncu kendi tam durumunu public.get_me() ile alır.

drop view if exists public.player_profiles;

drop policy if exists players_read_own on public.players;
create policy players_read_public on public.players for select to authenticated using (true);

revoke select on public.players from anon, authenticated;
grant select (id, nickname, level, home_region_id, region_id, created_at) on public.players to authenticated;
