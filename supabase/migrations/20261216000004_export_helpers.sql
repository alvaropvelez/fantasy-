-- Un documento por equipo para el mercado de la web: [id, nombre, posición, precio, puntos].
create or replace function public.market_export() returns table(doc_id text, doc jsonb)
language sql stable set search_path = public as $$
  select 't' || t.id,
         jsonb_build_object('team', t.name, 'league', t.league,
           'players', coalesce(jsonb_agg(jsonb_build_array(pt.id, pt.name, pt.pos, pt.price, pt.points) order by pt.points desc) filter (where pt.id is not null), '[]'::jsonb))
  from teams t left join player_totals pt on pt.team = t.name and pt.league = t.league and pt.active
  group by t.id, t.name, t.league;
$$;

-- Puntos por jugador de los partidos jugados entre dos cierres de jornada.
create or replace function public.jornada_points(from_ts timestamptz, to_ts timestamptz) returns jsonb
language sql stable set search_path = public as $$
  select coalesce(jsonb_object_agg('af' || player_id, pts), '{}'::jsonb)
  from (select player_id, sum(points)::int pts from player_stats
        where kickoff >= from_ts and (to_ts is null or kickoff < to_ts) group by player_id) x;
$$;
revoke execute on function public.market_export() from public, anon, authenticated;
revoke execute on function public.jornada_points(timestamptz, timestamptz) from public, anon, authenticated;
