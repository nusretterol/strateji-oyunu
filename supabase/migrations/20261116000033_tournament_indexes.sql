-- 33: Güvenlik/performans taramasında çıkan eksik yabancı anahtar indeksleri
create index if not exists weekly_stats_player_idx on public.weekly_stats (player_id);
create index if not exists weekly_payouts_player_idx on public.weekly_payouts (player_id);
