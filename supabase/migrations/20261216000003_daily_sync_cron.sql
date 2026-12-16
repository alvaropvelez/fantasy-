-- Ejecuta la función "sync" cada día a las 04:17 UTC.
-- Antes de aplicar esto en un proyecto nuevo, cambia los dos valores de abajo
-- por la URL de tu proyecto y su clave anon (Project Settings > API).
create extension if not exists pg_cron;
create extension if not exists pg_net;
select vault.create_secret('https://TU-PROYECTO.supabase.co', 'project_url');
select vault.create_secret('TU_CLAVE_ANON', 'anon_key');
select cron.schedule('fantasy-sync-diario', '17 4 * * *', $$
  select net.http_post(
    url := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url') || '/functions/v1/sync',
    headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer ' || (select decrypted_secret from vault.decrypted_secrets where name = 'anon_key')),
    body := '{}'::jsonb,
    timeout_milliseconds := 140000
  );
$$);
