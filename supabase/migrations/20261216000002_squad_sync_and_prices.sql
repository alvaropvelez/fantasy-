alter table public.teams add column squad_at timestamptz;

-- Precio = base por posición + 0,6 × media de puntos + 0,03 × puntos totales, entre 3 y 15 M, en pasos de 0,5.
create or replace function public.recompute_prices() returns void
language sql security definer set search_path = public as $$
  update players p set price = sub.price, updated_at = now()
  from (
    select p2.id,
      round(least(15, greatest(3,
        (case p2.pos when 'POR' then 4.5 when 'DEF' then 5 when 'MED' then 5.5 else 6 end)
        + 0.6 * coalesce(avg(s.points) filter (where s.minutes > 0), 0)
        + 0.03 * coalesce(sum(s.points), 0)
      )) * 2) / 2 as price
    from players p2 left join player_stats s on s.player_id = p2.id
    group by p2.id, p2.pos
  ) sub
  where sub.id = p.id and p.price is distinct from sub.price;
$$;
revoke execute on function public.recompute_prices() from public, anon, authenticated;
