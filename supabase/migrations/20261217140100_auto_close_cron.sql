-- Cierra cada liga al empezar el primer partido oficial de su jornada en curso. Sin coste de API.
select cron.schedule('fantasy-auto-close','*/10 * * * *',$job$ select public.fantasy_auto_close() $job$);
