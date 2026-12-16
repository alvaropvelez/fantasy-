-- NULL significa que falta confirmar el rol. Los partidos históricos no se
-- clasifican por los minutos jugados y conservan sus puntos de titular.
alter table public.player_stats
  add column appearance text check (appearance in ('starter', 'sub', 'unused')),
  add column bench_clean boolean;

-- Contrato de importación del artifact. Mantener jornada_points para clientes
-- anteriores. Cada partido conserva su rol, incluso si hay dos en una jornada.
create or replace function public.jornada_export(from_ts timestamptz, to_ts timestamptz)
returns jsonb
language sql stable security invoker set search_path = '' as $$
  with games as (
    select s.player_id,
           jsonb_agg(jsonb_build_object(
             'fixture', s.fixture_id,
             'role', s.appearance,
             'minutes', s.minutes,
             'goals', s.goals,
             'assists', s.assists,
             'clean', s.bench_clean
           ) order by s.kickoff, s.fixture_id) as entries
    from public.player_stats s
    where s.kickoff >= from_ts and (to_ts is null or s.kickoff < to_ts)
    group by s.player_id
  )
  select jsonb_build_object(
    'apts', public.jornada_points(from_ts, to_ts),
    'benchStats', coalesce(jsonb_object_agg('af' || player_id, entries), '{}'::jsonb)
  ) from games;
$$;
revoke execute on function public.jornada_export(timestamptz, timestamptz) from public, anon, authenticated;
grant execute on function public.jornada_export(timestamptz, timestamptz) to service_role;
grant execute on function public.jornada_points(timestamptz, timestamptz) to service_role;
