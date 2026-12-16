-- Definir en Vault fantasy_sync_secret y en Edge SYNC_SECRET con el mismo valor
-- aleatorio (al menos 32 bytes). No guardar el secreto en cron.job ni en el cliente.
select cron.schedule('fantasy-sync-diario','17 4 * * *', $job$
 select net.http_post(
   url := (select decrypted_secret from vault.decrypted_secrets where name='project_url') || '/functions/v1/sync',
   headers := jsonb_build_object(
     'Content-Type','application/json',
     'Authorization','Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name='anon_key'),
     'X-Sync-Secret',s.decrypted_secret),
   body := '{}'::jsonb,timeout_milliseconds := 140000)
 from vault.decrypted_secrets s where s.name='fantasy_sync_secret' and length(s.decrypted_secret)>=32
$job$);

-- Independiente de la cuota deportiva. También se puede llamar rotate_market al abrir una liga nueva.
-- Los dos horarios UTC cubren CET y CEST. Las funciones son idempotentes.
select cron.schedule('fantasy-market-madrid','0 22,23 * * *',$job$
 do $$
 declare l uuid;
 begin
  if extract(hour from now() at time zone 'Europe/Madrid')=0 then
   perform public.recompute_prices();
   for l in select id from public.fantasy_leagues order by id loop
    perform public.rotate_market(l);
   end loop;
  end if;
 end $$;
$job$);
