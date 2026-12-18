-- Escudos y fotos que entrega API-Football (solo enlaces a media.api-sports.io; no se copian imágenes).
-- La función sync los guarda; league_snapshot los envía a la web: 'logo' por club y la foto como
-- sexto elemento de cada jugador [id, nombre, posición, precio, puntos, foto].
alter table public.teams add column if not exists logo text;
alter table public.players add column if not exists photo text;

create or replace function public.league_snapshot(lid uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare
 who uuid := public.fs_who();
 me public.fantasy_members := public.fs_member(lid,who);
 l public.fantasy_leagues;
 today date := (now() at time zone 'Europe/Madrid')::date;
 market jsonb; teams jsonb; rounds jsonb := '{}'; config jsonb; profiles jsonb;
 r record; e jsonb; nxt timestamptz; doc jsonb; auto_coach jsonb; fin boolean;
begin
 perform public.fs_refresh_previous_round(lid);
 perform public.rotate_market(lid);
 select * into strict l from public.fantasy_leagues where id=lid;

 select coalesce(jsonb_object_agg('t'||t.id, jsonb_build_object(
   'team',t.name,'league',t.league,'logo',t.logo,
   'players',(select coalesce(jsonb_agg(jsonb_build_array(pt.id,pt.name,pt.pos,pt.price,pt.points,(select p.photo from public.players p where p.id=pt.id)) order by pt.points desc),'[]')
              from public.player_totals pt where pt.team=t.name and pt.league=t.league and (pt.active or exists(
                select from public.fantasy_roster x where x.league=lid and x.player=pt.id))),
   'history',(select coalesce(jsonb_object_agg(x.player,x.h),'{}') from (
       select f.player, jsonb_object_agg(f.day::text, f.price10/10.0) h from public.fantasy_prices f
       join public.players p on p.id=f.player where p.team_id=t.id and f.day>today-14 group by f.player) x),
   'demand',(select coalesce(jsonb_object_agg(x.player,x.h),'{}') from (
       select f.player, jsonb_object_agg(f.day::text, f.demand) h from public.fantasy_prices f
       join public.players p on p.id=f.player where p.team_id=t.id and f.day>today-14 group by f.player) x)
  )),'{}') into market
 from public.teams t where t.league=l.division;

 select coalesce(jsonb_object_agg(m.actor::text, jsonb_build_object(
   'name',m.team_name,'form',m.form,'cash10',m.cash10,'coach',coalesce(m.coach,''),
   'players',coalesce((select jsonb_agg('af'||player order by ord,player) from public.fantasy_roster where league=lid and actor=m.actor and slot='xi'),'[]'),
   'bench',coalesce((select jsonb_agg('af'||player order by ord) from public.fantasy_roster where league=lid and actor=m.actor and slot='bench'),'[]'),
   'reserves',coalesce((select jsonb_agg('af'||player order by ord,player) from public.fantasy_roster where league=lid and actor=m.actor and slot='reserve'),'[]'),
   'protection',coalesce((select jsonb_object_agg('af'||player,extra10) from public.fantasy_roster where league=lid and actor=m.actor and extra10>0),'{}'),
   'reward',case when exists(select from public.fantasy_ledger g where g.league=lid and g.actor=m.actor and g.kind='reward' and g.day=today) then today::text else '' end
  )),'{}'),
  coalesce(jsonb_object_agg(m.actor::text, jsonb_build_object('name',m.alias)),'{}')
 into teams, profiles
 from public.fantasy_members m where m.league=lid;

 for r in select * from public.fantasy_rounds where league=lid order by n loop
  select min(x.closed_at) into nxt from public.fantasy_rounds x where x.league=lid and x.n>r.n;
  e := public.jornada_export(r.closed_at,nxt);
  -- Resultado del técnico: victoria 3, empate 1, derrota 0 en los partidos ya procesados de la ventana.
  -- Sin partido del club en una ventana ya cerrada: 0. En la última jornada, pendiente hasta que juegue.
  select coalesce(jsonb_object_agg(c.id, c.score) filter (where c.score is not null),'{}') into auto_coach from (
   select distinct v->>'id' as id, coalesce(
    (select sum(case when (f.home_id=t.id and f.home_goals>f.away_goals) or (f.away_id=t.id and f.away_goals>f.home_goals) then 3
                     when f.home_goals=f.away_goals then 1 else 0 end)::int
       from public.fixtures f join public.teams t on t.id=substr(v->>'id',2)::int
      where (f.home_id=t.id or f.away_id=t.id) and f.processed and f.kickoff>=r.closed_at and (nxt is null or f.kickoff<nxt)),
    case when nxt is not null then 0 end) as score
   from jsonb_each(r.coaches) cc(k,v)) c;
  fin := not exists(select from public.fixtures f where f.league=l.division and f.kickoff>=r.closed_at
             and (nxt is null or f.kickoff<nxt) and f.kickoff<=now() and not f.processed and coalesce(f.status,'') not in ('PST','CANC','ABD','AWD','WO'))
         and (nxt is not null or not exists(select from public.fixtures f where f.league=l.division
             and public.fs_round_no(f.round)=r.n and not f.processed and coalesce(f.status,'') not in ('PST','CANC','ABD','AWD','WO')));
  doc := jsonb_build_object(
   'n',r.n,'closedAt',r.closed_at,'auto',r.auto,'lineups',r.lineups,'benches',r.benches,'excluded',r.excluded,
   'cards',r.cards,'coaches',r.coaches,'pts',r.pts,'benchManual',r.bench_manual,
   'coachScores',auto_coach || r.coach_scores,'final',fin,
   'apts',coalesce(e->'apts','{}'),'benchStats',coalesce(e->'benchStats','{}'));
  rounds := rounds || jsonb_build_object('j'||r.n, doc);
 end loop;

 -- Total de la temporada de cada mánager con la misma regla que la web (once + banquillo + técnico).
 update public.fantasy_members m set total_points=t.total from (
  select a.key::uuid as actor, sum(public.fs_round_total(rr.value,a.key))::int as total
  from jsonb_each(rounds) rr, jsonb_each(rr.value->'lineups') a group by a.key) t
 where m.league=lid and m.actor=t.actor and m.total_points<>t.total;

 config := jsonb_build_object(
  'name',l.name,'division',case l.division when 140 then 1 else 2 end,'seasonStart',l.season_start,
  'budget',150,'jornada',l.current_round,'roundCount',public.fs_season_end(l.division),'offersDay',today::text,
  'coaches',coalesce((select jsonb_agg(public.fs_coach(l.division,'c'||t.id) order by t.name) from public.teams t where t.league=l.division),'[]'),
  'offers',coalesce((select jsonb_agg('af'||player order by player) from public.fantasy_market where league=lid and day=today),'[]'),
  'transfers',coalesce((select jsonb_agg(jsonb_build_object(
      'day',g.day,'at',(extract(epoch from g.at_time)*1000)::bigint,'id','af'||g.player,'request',g.request_id,
      'firstRound',g.first_round,'player',coalesce(p.name,''),'type',g.kind,'cost',g.amount10,
      'from',case g.kind when 'buy' then '' when 'sell' then g.actor::text else g.counterparty::text end,
      'to',case g.kind when 'sell' then '' else g.actor::text end) order by g.at_time, g.request_id)
    from public.fantasy_ledger g left join public.players p on p.id=g.player
    where g.league=lid and g.kind in ('buy','sell','clause')),'[]'),
  'fixtures',coalesce((select jsonb_agg(jsonb_build_object('n',public.fs_round_no(f.round),'division',case f.league when 140 then 1 else 2 end,
      'kickoff',f.kickoff,'home',h.name,'away',a.name,'status',f.status) order by f.kickoff)
    from public.fixtures f left join public.teams h on h.id=f.home_id left join public.teams a on a.id=f.away_id
    where f.league=l.division and f.kickoff>now()-interval '14 days' and f.kickoff<now()+interval '21 days'),'[]'),
  'world',coalesce((select jsonb_agg(jsonb_build_object('alias',w.alias,'points',w.total_points,'place',w.place) order by w.place)
    from (select * from public.fantasy_world where season_start=l.season_start order by place limit 50) w),'[]')
 );
 if l.copa is not null then config := config || jsonb_build_object('copa',l.copa - 'drawnAt'); end if;

 return jsonb_build_object('me',who,'role',me.role,'version',me.version,
  'players','{}'::jsonb,'market',market,'teams',teams,'points',rounds,'config',jsonb_build_object('main',config),
  'profiles',profiles);
end $$;

revoke execute on function public.league_snapshot(uuid) from public, anon;
grant execute on function public.league_snapshot(uuid) to authenticated;
