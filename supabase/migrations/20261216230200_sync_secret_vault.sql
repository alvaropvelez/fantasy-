-- Secreto del cron de sincronización generado dentro de la base: no pasa por el chat ni por Git.
-- La función sync lo comprueba con sync_secret_ok() cuando no hay SYNC_SECRET en Edge.
do $$
begin
 if not exists(select from vault.secrets where name='fantasy_sync_secret') then
  perform vault.create_secret(encode(extensions.gen_random_bytes(32),'hex'),'fantasy_sync_secret');
 end if;
end $$;
create or replace function public.sync_secret_ok(presented text) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select from vault.decrypted_secrets
   where name='fantasy_sync_secret' and length(decrypted_secret)>=32 and decrypted_secret=presented)
$$;
revoke execute on function public.sync_secret_ok(text) from public, anon, authenticated;
grant execute on function public.sync_secret_ok(text) to service_role;
