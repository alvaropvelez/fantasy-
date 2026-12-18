-- La función sync usa API_FOOTBALL_KEY de Edge si existe; si no, la lee de Vault (api_football_key).
-- Así se puede configurar sin entrar en el panel. El valor nunca va en Git:
--   select vault.create_secret('<clave>','api_football_key');
create or replace function public.sync_api_key() returns text
language sql stable security definer set search_path='' as $$
 select decrypted_secret from vault.decrypted_secrets where name='api_football_key' order by created_at desc limit 1
$$;
revoke execute on function public.sync_api_key() from public, anon, authenticated;
grant execute on function public.sync_api_key() to service_role;
