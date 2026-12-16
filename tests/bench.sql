-- Ejecutar sobre una base de pruebas con las migraciones ya aplicadas.
begin;
insert into public.fixtures(id,league,home_id,away_id) values (-501,140,10,20),(-502,140,20,10),(-503,141,10,30);
insert into public.player_stats
 (fixture_id,player_id,team_id,kickoff,pos,minutes,goals,assists,appearance,bench_clean,points)
values
 (-501, -7, 10, '2026-10-10 15:00Z', 'DEF', 25, 1, 0, 'sub', true, 7),
 (-502, -7, 10, '2026-10-12 15:00Z', 'DEF', 80, 2, 1, 'starter', null, 17),
 (-503, -7, 10, '2026-10-14 15:00Z', 'DEF', 0, 0, 0, 'unused', null, 0);

do $$
declare
  doc jsonb := public.jornada_export('2026-10-10 15:00Z','2026-10-14 15:00Z');
  games jsonb := doc->'benchStats'->'af-7';
begin
  if (doc->'apts'->>'af-7')::int is distinct from 24
    or jsonb_array_length(games) is distinct from 2
    or games->0 is distinct from '{"fixture":-501,"role":"sub","minutes":25,"goals":1,"assists":0,"clean":true}'::jsonb
    or games->1->>'role' is distinct from 'starter'
    or public.jornada_export('2026-10-14 15:00Z',null)->'benchStats'->'af-7'->0->>'role' is distinct from 'unused'
    or public.jornada_export('2099-01-01',null) is distinct from '{"apts":{},"benchStats":{}}'::jsonb then
    raise exception 'Error al agrupar partidos. Resultado %',doc;
  end if;
  if has_function_privilege('anon','public.jornada_export(timestamptz,timestamptz)','execute')
    or has_function_privilege('authenticated','public.jornada_export(timestamptz,timestamptz)','execute')
    or not has_function_privilege('service_role','public.jornada_export(timestamptz,timestamptz)','execute') then
    raise exception 'Permisos incorrectos de jornada_export';
  end if;
end $$;
rollback;
