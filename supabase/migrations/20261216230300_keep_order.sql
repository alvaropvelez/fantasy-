-- La web compara el equipo guardado con su borrador: el servidor conserva el orden de once y reservas.
create or replace function public.league_save(lid uuid, team jsonb, base_version int, request uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 who uuid := public.fs_who();
 m public.fantasy_members;
 prev jsonb;
 xi int[]; bench int[]; res int[]; wanted int[]; owned int[];
 pid int; problem text; i int; result jsonb;
begin
 perform 1 from public.fantasy_leagues where id=lid for update;
 m := public.fs_member(lid,who,true);
 select r.result into prev from public.fantasy_requests r where r.league=lid and r.actor=who and r.request=league_save.request;
 if found then return prev; end if;
 if base_version is distinct from m.version then
  raise exception 'Tu equipo cambió en otro dispositivo. Actualiza y revisa los cambios.' using errcode='40001';
 end if;
 select coalesce(array_agg(public.fs_pid(x) order by o),'{}') into xi from jsonb_array_elements_text(coalesce(team->'players','[]')) with ordinality t(x,o);
 select coalesce(array_agg(public.fs_pid(x) order by o),'{}') into bench from jsonb_array_elements_text(coalesce(team->'bench','[]')) with ordinality t(x,o);
 select coalesce(array_agg(public.fs_pid(x) order by o),'{}') into res from jsonb_array_elements_text(coalesce(team->'reserves','[]')) with ordinality t(x,o);
 wanted := xi || bench || res;
 if cardinality(wanted)<>(select count(distinct x) from unnest(wanted) x) then raise exception 'Hay jugadores repetidos'; end if;
 if cardinality(wanted)>25 then raise exception 'Máximo 25 jugadores en la plantilla'; end if;
 if cardinality(bench)>4 then raise exception 'Máximo 4 suplentes'; end if;
 select coalesce(array_agg(player),'{}') into owned from public.fantasy_roster where league=lid and actor=who;
 -- Ventas primero: pasan a reservas y se liquidan a su valor actual.
 foreach pid in array (select coalesce(array_agg(x),'{}') from unnest(owned) x where x <> all (wanted)) loop
  update public.fantasy_roster set slot='reserve' where league=lid and player=pid;
  perform public.fantasy_action(lid,who,md5(request::text||':sell:'||pid)::uuid,'sell',pid,
    (select (price*10)::int from public.players where id=pid));
 end loop;
 -- Compras: solo ofertas de hoy y libres en la liga.
 foreach pid in array (select coalesce(array_agg(x),'{}') from unnest(wanted) x where x <> all (owned)) loop
  perform public.fantasy_action(lid,who,md5(request::text||':buy:'||pid)::uuid,'buy',pid,
    (select (price*10)::int from public.players where id=pid));
 end loop;
 update public.fantasy_roster set slot='reserve', ord=0 where league=lid and actor=who;
 for i in 1..coalesce(cardinality(xi),0) loop
  update public.fantasy_roster set slot='xi', ord=i where league=lid and actor=who and player=xi[i];
 end loop;
 for i in 1..coalesce(cardinality(res),0) loop
  update public.fantasy_roster set ord=i where league=lid and actor=who and player=res[i];
 end loop;
 for i in 1..coalesce(cardinality(bench),0) loop
  update public.fantasy_roster set slot='bench', ord=i where league=lid and actor=who and player=bench[i];
 end loop;
 problem := public.fs_xi_problem(lid,who);
 if problem is not null then raise exception '%', problem; end if;
 update public.fantasy_members set
  team_name = coalesce(nullif(left(btrim(coalesce(team->>'name','')),40),''),'Mi equipo'),
  form = coalesce(nullif(team->>'form',''),form),
  version = version+1
 where league=lid and actor=who;
 select jsonb_build_object('version',version,'cash10',cash10) into result from public.fantasy_members where league=lid and actor=who;
 insert into public.fantasy_requests(league,actor,request,result) values(lid,who,league_save.request,result);
 return result;
end $$;

create or replace function public.league_snapshot(lid uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare
 who uuid := public.fs_who();
 me public.fantasy_members := public.fs_member(lid,who);
 l public.fantasy_leagues;
 today date := (now() at time zone 'Europe/Madrid')::date;
 market jsonb; teams jsonb; rounds jsonb; config jsonb; profiles jsonb;
begin
 perform public.fs_refresh_previous_round(lid);
 perform public.rotate_market(lid);
 select * into strict l from public.fantasy_leagues where id=lid;

 select coalesce(jsonb_object_agg('t'||t.id, jsonb_build_object(
   'team',t.name,'league',t.league,
   'players',(select coalesce(jsonb_agg(jsonb_build_array(pt.id,pt.name,pt.pos,pt.price,pt.points) order by pt.points desc),'[]')
              from public.player_totals pt where pt.team=t.name and pt.league=t.league and (pt.active or exists(
                select from public.fantasy_roster r where r.league=lid and r.player=pt.id))),
   'history',(select coalesce(jsonb_object_agg(x.player,x.h),'{}') from (
       select f.player, jsonb_object_agg(f.day::text, f.price10/10.0) h from public.fantasy_prices f
       join public.players p on p.id=f.player where p.team_id=t.id and f.day>today-14 group by f.player) x),
   'demand',(select coalesce(jsonb_object_agg(x.player,x.h),'{}') from (
       select f.player, jsonb_object_agg(f.day::text, f.demand) h from public.fantasy_prices f
       join public.players p on p.id=f.player where p.team_id=t.id and f.day>today-14 group by f.player) x)
  )),'{}') into market
 from public.teams t where t.league=l.division;

 select coalesce(jsonb_object_agg(m.actor::text, jsonb_build_object(
   'name',m.team_name,'form',m.form,'cash10',m.cash10,'coach','',
   'players',coalesce((select jsonb_agg('af'||player order by ord,player) from public.fantasy_roster where league=lid and actor=m.actor and slot='xi'),'[]'),
   'bench',coalesce((select jsonb_agg('af'||player order by ord) from public.fantasy_roster where league=lid and actor=m.actor and slot='bench'),'[]'),
   'reserves',coalesce((select jsonb_agg('af'||player order by ord,player) from public.fantasy_roster where league=lid and actor=m.actor and slot='reserve'),'[]'),
   'protection',coalesce((select jsonb_object_agg('af'||player,extra10) from public.fantasy_roster where league=lid and actor=m.actor and extra10>0),'{}'),
   'reward',case when exists(select from public.fantasy_ledger g where g.league=lid and g.actor=m.actor and g.kind='reward' and g.day=today) then today::text else '' end
  )),'{}'),
  coalesce(jsonb_object_agg(m.actor::text, jsonb_build_object('name',m.alias)),'{}')
 into teams, profiles
 from public.fantasy_members m where m.league=lid;

 select coalesce(jsonb_object_agg('j'||r.n, jsonb_build_object(
   'n',r.n,'closedAt',r.closed_at,'lineups',r.lineups,'benches',r.benches,'excluded',r.excluded,
   'pts',r.pts,'benchManual',r.bench_manual,'coachScores',r.coach_scores,
   'apts',e->'apts','benchStats',e->'benchStats')),'{}') into rounds
 from (select r.*, public.jornada_export(r.closed_at,
         (select min(r2.closed_at) from public.fantasy_rounds r2 where r2.league=lid and r2.n>r.n)) e
       from public.fantasy_rounds r where r.league=lid) r;

 -- Total de cada mánager a partir de las alineaciones congeladas (once; el banquillo lo calcula la web).
 update public.fantasy_members m set total_points=t.total from (
  select a.key::uuid as actor, sum(coalesce((r.value->'pts'->>pl.id)::int,(r.value->'apts'->>pl.id)::int,0))::int as total
  from jsonb_each(rounds) r, jsonb_each(r.value->'lineups') a, jsonb_array_elements_text(a.value) as pl(id)
  group by a.key) t
 where m.league=lid and m.actor=t.actor and m.total_points<>t.total;

 config := jsonb_build_object(
  'name',l.name,'division',case l.division when 140 then 1 else 2 end,'seasonStart',l.season_start,
  'budget',150,'jornada',l.current_round,'coaches','[]'::jsonb,'offersDay',today::text,
  'offers',coalesce((select jsonb_agg('af'||player order by player) from public.fantasy_market where league=lid and day=today),'[]'),
  'transfers',coalesce((select jsonb_agg(jsonb_build_object(
      'day',g.day,'at',(extract(epoch from g.at_time)*1000)::bigint,'id','af'||g.player,
      'player',coalesce(p.name,''),'type',g.kind,'cost',g.amount10,
      'from',case g.kind when 'buy' then '' when 'sell' then g.actor::text else g.counterparty::text end,
      'to',case g.kind when 'sell' then '' else g.actor::text end) order by g.at_time)
    from (select * from public.fantasy_ledger where league=lid and kind in ('buy','sell','clause') order by at_time desc limit 200) g
    left join public.players p on p.id=g.player),'[]'),
  'fixtures',coalesce((select jsonb_agg(jsonb_build_object('n',public.fs_round_no(f.round),'division',case f.league when 140 then 1 else 2 end,
      'kickoff',f.kickoff,'home',h.name,'away',a.name,'status',f.status) order by f.kickoff)
    from public.fixtures f left join public.teams h on h.id=f.home_id left join public.teams a on a.id=f.away_id
    where f.league=l.division and f.kickoff>now()-interval '14 days' and f.kickoff<now()+interval '21 days'),'[]'),
  'world',coalesce((select jsonb_agg(jsonb_build_object('alias',w.alias,'points',w.total_points,'place',w.place) order by w.place)
    from (select * from public.fantasy_world where season_start=l.season_start order by place limit 50) w),'[]')
 );

 return jsonb_build_object('me',who,'role',me.role,'version',me.version,
  'players','{}'::jsonb,'market',market,'teams',teams,'points',rounds,'config',jsonb_build_object('main',config),
  'profiles',profiles);
end $$;
revoke execute on function public.league_save(uuid,jsonb,int,uuid), public.league_snapshot(uuid) from public, anon;
grant execute on function public.league_save(uuid,jsonb,int,uuid), public.league_snapshot(uuid) to authenticated;
