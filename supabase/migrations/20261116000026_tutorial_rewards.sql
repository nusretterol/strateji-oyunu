-- Rehber ödülleri büyütüldü (toplam 27 → 50 altın); 2. adımın ipucu işe girmeyi de anlatır.
update public.tutorial_steps set gold = case when step >= 7 then 10 else 5 end;
update public.tutorial_steps set hint = 'Ekonomi ekranında bir fabrikada işe gir, sonra Ana üste "Çalış" de. Enerji harcar, maaş kazanırsın.' where step = 2;
