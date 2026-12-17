-- Segunda entrega del servidor de ligas.
-- * Formaciones: las de la constante `formations` de web/index.html (sin sistemas de dos defensas; 6-4-0, 6-3-1, 6-2-2).
-- * Entrenadores: uno por club de la división, resultado automático (3/1/0) con corrección manual.
-- * Copa del Rey Fantasy: sorteo único en servidor, solo el creador, orden aleatorio que no elige el navegador.
-- * Wrap: libro completo de traspasos de la liga con su solicitud y firstRound asignado bajo el bloqueo de la liga.
-- * Cierres: fichas congeladas (cards), entrenadores, `final`, y cierre automático al empezar la jornada oficial.
-- * Totales: once + banquillo + técnico, como `linePts` de la web.
-- Las fotos ya cerradas no se revalidan.

alter table public.teams add column coach_name text, add column coach_at timestamptz;
alter table public.fantasy_members add column coach text;
alter table public.fantasy_leagues add column copa jsonb;
alter table public.fantasy_ledger add column first_round int;
alter table public.fantasy_rounds
 add column cards jsonb not null default '{}',
 add column coaches jsonb not null default '{}',
 add column auto boolean not null default false;

-- Formaciones ----------------------------------------------------------------------------------
create or replace function public.fs_xi_problem(lid uuid, who uuid) returns text language plpgsql stable set search_path='' as $$
declare
 n int; g int; d int; m int; f int; club int; b int;
begin
 select count(*), count(*) filter (where p.pos='POR'), count(*) filter (where p.pos='DEF'),
        count(*) filter (where p.pos='MED'), count(*) filter (where p.pos='DEL')
   into n, g, d, m, f
 from public.fantasy_roster r join public.players p on p.id=r.player
 where r.league=lid and r.actor=who and r.slot='xi';
 if n<>11 then return 'El once debe tener 11 jugadores'; end if;
 if g<>1 then return 'El once necesita exactamente un portero'; end if;
 if (d::text||m::text||f::text) <> all (array['433','442','352','343','451','532','541','523','460','424','361','334','640','631','622'])
  then return 'Formación no permitida'; end if;
 select max(c) into club from (select count(*) c from public.fantasy_roster r join public.players p on p.id=r.player
   where r.league=lid and r.actor=who and r.slot='xi' group by p.team_id) x;
 if club>3 then return 'Máximo 3 titulares por club'; end if;
 select count(*) into b from public.fantasy_roster where league=lid and actor=who and slot='bench';
 if b>4 then return 'Máximo 4 suplentes'; end if;
 return null;
end $$;

-- Utilidades -----------------------------------------------------------------------------------

-- Ficha del entrenador de un club de la división ('c' + id del club).
create function public.fs_coach(div int, cid text) returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('id','c'||t.id,'name',coalesce(nullif(t.coach_name,''),'Cuerpo técnico'),
   'team',t.name,'division',case t.league when 140 then 1 else 2 end)
 from public.teams t where cid ~ '^c[0-9]{1,9}$' and t.id=substr(cid,2)::int and t.league=div
$$;

-- Duración de la temporada de la división: última jornada del calendario o 38/42.
create function public.fs_season_end(div int) returns int language sql stable set search_path='' as $$
 select coalesce(max(public.fs_round_no(round)), case div when 140 then 38 else 42 end)
 from public.fixtures where league=div
$$;

-- Primera jornada oficial que aún no ha empezado (para ligas nuevas y para el cierre automático).
create function public.fs_next_official_round(div int) returns int language sql stable set search_path='' as $$
 select min(n) from (select public.fs_round_no(round) n, min(kickoff) k from public.fixtures
   where league=div and round is not null group by 1) x where n is not null and k>now()
$$;

-- Límite sencillo de frecuencia por persona: 40 operaciones por minuto en todas sus ligas.
create function public.fs_rate(who uuid) returns void language plpgsql set search_path='' as $$
begin
 if (select count(*) from public.fantasy_requests where actor=who and at_time>now()-interval '1 minute')
  + (select count(*) from public.fantasy_ledger where actor=who and at_time>now()-interval '1 minute') >= 40
 then raise exception 'Demasiadas operaciones seguidas. Espera un minuto.'; end if;
end $$;

-- Primera jornada a la que afecta una operación: la jornada en curso de la liga, leída bajo el
-- mismo bloqueo de fila que usan fantasy_action y el cierre.
create function public.fs_ledger_round() returns trigger language plpgsql set search_path='' as $$
begin
 select current_round into new.first_round from public.fantasy_leagues where id=new.league;
 return new;
end $$;
create trigger fantasy_ledger_round before insert on public.fantasy_ledger
 for each row execute function public.fs_ledger_round();

-- Puntos de un mánager en una jornada (misma regla que linePts de la web): once + banquillo + técnico.
-- r es el documento de jornada que devuelve league_snapshot (con apts, benchStats, cards, coachScores).
create function public.fs_round_total(r jsonb, u text) returns int language plpgsql immutable set search_path='' as $$
declare
 xi jsonb := coalesce(r->'lineups'->u,'[]');
 total int := 0; id text; g jsonb; games jsonb; pos text; k int := 0;
 rate jsonb := '{"POR":[10,8,5],"DEF":[8,6,4],"MED":[7,5,2],"DEL":[6,4,1]}';
 pts int; c text;
begin
 if jsonb_array_length(xi)=0 or r->'excluded' ? u then return 0; end if;
 for id in select jsonb_array_elements_text(xi) loop
  total := total + coalesce((r->'pts'->>id)::numeric,(r->'apts'->>id)::numeric,0)::int;
 end loop;
 -- Banquillo: hasta 4 suplentes en su orden, sin repetir titulares.
 for id in select x from (select x, min(o) o from jsonb_array_elements_text(coalesce(r->'benches'->u,'[]')) with ordinality b(x,o)
           where not xi ? x group by x) s order by o limit 4 loop
  pos := coalesce(r->'cards'->id->>'pos','');
  games := r->'benchStats'->id;
  if not (jsonb_typeof(games)='array' and exists(select from jsonb_array_elements(games) e where e->>'role' in ('starter','sub','unused'))) then
   games := r->'benchManual'->id;
  end if;
  if jsonb_typeof(games)<>'array' or not rate ? pos then continue; end if;
  for g in select jsonb_array_elements(games) loop
   if g->>'role'<>'sub' then continue; end if;
   pts := 2;
   if jsonb_typeof(g->'goals')='number' and (g->>'goals')::int>0 then pts := pts + (rate->pos->>0)::int*(g->>'goals')::int; end if;
   if jsonb_typeof(g->'assists')='number' and (g->>'assists')::int>0 then pts := pts + (rate->pos->>1)::int*(g->>'assists')::int; end if;
   if jsonb_typeof(g->'minutes')='number' and (g->>'minutes')::int>20 and (g->'clean')='true'::jsonb then pts := pts + (rate->pos->>2)::int; end if;
   total := total + pts;
  end loop;
 end loop;
 c := r->'coaches'->u->>'id';
 if c is not null then total := total + coalesce((r->'coachScores'->>c)::int,0); end if;
 return total;
end $$;

-- Cierre (interno). Congela once, banquillo, fichas y entrenador de cada mánager.
create function public.fs_close_round(lid uuid, automatic boolean) returns jsonb language plpgsql set search_path='' as $$
declare l public.fantasy_leagues; r record; problem text;
 lineups jsonb := '{}'; benches jsonb := '{}'; excluded jsonb := '{}'; cards jsonb := '{}'; coaches jsonb := '{}';
begin
 select * into strict l from public.fantasy_leagues where id=lid for update;
 for r in select actor, coach from public.fantasy_members where league=lid order by actor for update loop
  problem := public.fs_xi_problem(lid,r.actor);
  if problem is not null then
   excluded := excluded || jsonb_build_object(r.actor::text,problem);
   lineups := lineups || jsonb_build_object(r.actor::text,'[]'::jsonb);
   benches := benches || jsonb_build_object(r.actor::text,'[]'::jsonb);
   continue;
  end if;
  lineups := lineups || jsonb_build_object(r.actor::text,
   (select jsonb_agg('af'||player order by ord,player) from public.fantasy_roster where league=lid and actor=r.actor and slot='xi'));
  benches := benches || jsonb_build_object(r.actor::text,
   coalesce((select jsonb_agg('af'||player order by ord) from public.fantasy_roster where league=lid and actor=r.actor and slot='bench'),'[]'));
  if public.fs_coach(l.division,r.coach) is not null then
   coaches := coaches || jsonb_build_object(r.actor::text,public.fs_coach(l.division,r.coach));
  end if;
 end loop;
 select coalesce(jsonb_object_agg('af'||p.id, jsonb_build_object('name',p.name,'team',t.name,'pos',p.pos,'price',p.price)),'{}') into cards
 from public.fantasy_roster x join public.players p on p.id=x.player left join public.teams t on t.id=p.team_id
 where x.league=lid and x.slot in ('xi','bench')
   and not (excluded ? x.actor::text);
 insert into public.fantasy_rounds(league,n,closed_at,lineups,benches,excluded,cards,coaches,auto)
 values(lid,l.current_round,now(),lineups,benches,excluded,cards,coaches,automatic);
 update public.fantasy_leagues set current_round=current_round+1 where id=lid;
 return jsonb_build_object('closed',l.current_round,'excluded',excluded);
end $$;

create or replace function public.league_close_round(lid uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare m public.fantasy_members := public.fs_member(lid,public.fs_who());
begin
 if m.role<>'owner' then raise exception 'Solo quien creó la liga puede cerrar la jornada' using errcode='42501'; end if;
 return public.fs_close_round(lid,false);
end $$;

-- Cierre automático: cuando empieza el primer partido oficial de la jornada en curso de la liga.
create function public.fantasy_auto_close() returns int language plpgsql set search_path='' as $$
declare l record; closed int := 0;
begin
 for l in
  select x.id from public.fantasy_leagues x
  where exists(select from public.fixtures f where f.league=x.division
                and public.fs_round_no(f.round)=x.current_round and f.kickoff<=now())
  order by x.id
 loop
  perform public.fs_close_round(l.id,true);
  closed := closed+1;
 end loop;
 return closed;
end $$;

-- Copa del Rey Fantasy -------------------------------------------------------------------------
create function public.league_cup_draw(lid uuid, p_start int) returns jsonb language plpgsql security definer set search_path='' as $$
declare who uuid := public.fs_who(); m public.fantasy_members := public.fs_member(lid,who); l public.fantasy_leagues;
 total int; rounds int; ordered jsonb;
begin
 if m.role<>'owner' then raise exception 'Solo quien creó la liga puede sortear la copa' using errcode='42501'; end if;
 select * into strict l from public.fantasy_leagues where id=lid for update;
 if l.copa is not null then raise exception 'La copa de esta temporada ya está sorteada'; end if;
 select count(*) into total from public.fantasy_members where league=lid;
 if total<2 then raise exception 'Se necesitan al menos dos equipos'; end if;
 rounds := 0;
 while 2^rounds < total loop rounds := rounds+1; end loop;
 if p_start is null or p_start<l.current_round or exists(select from public.fantasy_rounds where league=lid and n=p_start)
   or p_start+rounds-1>public.fs_season_end(l.division) then
  raise exception 'Esa jornada de inicio ya no es posible';
 end if;
 select jsonb_agg(actor::text order by extensions.gen_random_bytes(8)) into ordered from public.fantasy_members where league=lid;
 update public.fantasy_leagues set copa=jsonb_build_object('start',p_start,'ordered',ordered,'drawnAt',now()) where id=lid;
 return (select copa from public.fantasy_leagues where id=lid);
end $$;

-- Alta: la liga empieza en la próxima jornada oficial que no haya comenzado.
create or replace function public.league_create(p_name text, p_division int, p_alias text)
returns uuid language plpgsql security definer set search_path='' as $$
declare who uuid := public.fs_who(); lid uuid; nm text := btrim(coalesce(p_name,'')); div int;
begin
 if length(nm) not between 1 and 40 then raise exception 'El nombre de la liga debe tener entre 1 y 40 caracteres'; end if;
 if p_division not in (1,2) then raise exception 'Elige Primera (1) o Segunda (2)'; end if;
 if (select count(*) from public.fantasy_leagues where created_by=who and created_at>now()-interval '1 day')>=5
  then raise exception 'Has creado demasiadas ligas hoy'; end if;
 div := case p_division when 1 then 140 else 141 end;
 insert into public.fantasy_leagues(name,division,season_start,created_by,current_round)
 values(nm, div, date '2026-08-01', who, coalesce(public.fs_next_official_round(div),1)) returning id into lid;
 insert into public.fantasy_members(league,actor,alias,role) values(lid,who,public.fs_alias(p_alias),'owner');
 perform public.fs_refresh_previous_round(lid);
 perform public.fs_deal(lid,who);
 perform public.rotate_market(lid);
 return lid;
end $$;

-- Guardado: también el entrenador, y límite de frecuencia.
create or replace function public.league_save(lid uuid, team jsonb, base_version int, request uuid)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
 who uuid := public.fs_who();
 m public.fantasy_members;
 l public.fantasy_leagues;
 prev jsonb;
 xi int[]; bench int[]; res int[]; wanted int[]; owned int[];
 pid int; problem text; i int; result jsonb; v_coach text;
begin
 select * into strict l from public.fantasy_leagues where id=lid for update;
 m := public.fs_member(lid,who,true);
 select r.result into prev from public.fantasy_requests r where r.league=lid and r.actor=who and r.request=league_save.request;
 if found then return prev; end if;
 perform public.fs_rate(who);
 if base_version is distinct from m.version then
  raise exception 'Tu equipo cambió en otro dispositivo. Actualiza y revisa los cambios.' using errcode='40001';
 end if;
 v_coach := nullif(team->>'coach','');
 if v_coach is not null and public.fs_coach(l.division,v_coach) is null then raise exception 'El entrenador no pertenece a tu competición'; end if;
 select coalesce(array_agg(public.fs_pid(x) order by o),'{}') into xi from jsonb_array_elements_text(coalesce(team->'players','[]')) with ordinality t(x,o);
 select coalesce(array_agg(public.fs_pid(x) order by o),'{}') into bench from jsonb_array_elements_text(coalesce(team->'bench','[]')) with ordinality t(x,o);
 select coalesce(array_agg(public.fs_pid(x) order by o),'{}') into res from jsonb_array_elements_text(coalesce(team->'reserves','[]')) with ordinality t(x,o);
 wanted := xi || bench || res;
 if cardinality(wanted)<>(select count(distinct x) from unnest(wanted) x) then raise exception 'Hay jugadores repetidos'; end if;
 if cardinality(wanted)>25 then raise exception 'Máximo 25 jugadores en la plantilla'; end if;
 if cardinality(bench)>4 then raise exception 'Máximo 4 suplentes'; end if;
 select coalesce(array_agg(player),'{}') into owned from public.fantasy_roster where league=lid and actor=who;
 foreach pid in array (select coalesce(array_agg(x),'{}') from unnest(owned) x where x <> all (wanted)) loop
  update public.fantasy_roster set slot='reserve' where league=lid and player=pid;
  perform public.fantasy_action(lid,who,md5(request::text||':sell:'||pid)::uuid,'sell',pid,
    (select (price*10)::int from public.players where id=pid));
 end loop;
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
  coach = v_coach,
  version = version+1
 where league=lid and actor=who;
 select jsonb_build_object('version',version,'cash10',cash10) into result from public.fantasy_members where league=lid and actor=who;
 insert into public.fantasy_requests(league,actor,request,result) values(lid,who,league_save.request,result);
 return result;
end $$;

create or replace function public.league_play(lid uuid, request uuid, kind text, pid text default null,
 expected10 int default null, seller uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare who uuid := public.fs_who(); cash int; p int;
begin
 perform public.fs_member(lid,who);
 perform public.fs_rate(who);
 if kind not in ('reward','boost','clause') then raise exception 'Operación no válida'; end if;
 p := case when kind='reward' then null else public.fs_pid(pid) end;
 cash := public.fantasy_action(lid,who,request,kind,p,case when kind='reward' then null else expected10 end,
   case when kind='clause' then seller else null end);
 update public.fantasy_members set version=version+1 where league=lid and actor in (who, seller);
 return jsonb_build_object('cash10',cash,'version',(select version from public.fantasy_members where league=lid and actor=who));
exception
 when unique_violation then raise exception 'Esa operación ya se hizo hoy';
end $$;

-- Correcciones: los nulos del formulario de técnicos no pisan el resultado automático.
create or replace function public.league_round_edit(lid uuid, n int, pts jsonb, bench_manual jsonb, coach_scores jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare m public.fantasy_members := public.fs_member(lid,public.fs_who());
begin
 if m.role<>'owner' then raise exception 'Solo quien creó la liga puede corregir puntos' using errcode='42501'; end if;
 if jsonb_typeof(coalesce(pts,'{}'))<>'object' or jsonb_typeof(coalesce(bench_manual,'{}'))<>'object'
   or jsonb_typeof(coalesce(coach_scores,'{}'))<>'object' then raise exception 'Datos no válidos'; end if;
 update public.fantasy_rounds r set pts=jsonb_strip_nulls(coalesce(league_round_edit.pts,'{}')),
  bench_manual=coalesce(league_round_edit.bench_manual,'{}'),
  coach_scores=jsonb_strip_nulls(coalesce(league_round_edit.coach_scores,'{}'))
 where r.league=lid and r.n=league_round_edit.n;
 if not found then raise exception 'Esa jornada no está cerrada'; end if;
end $$;

-- Foto de la liga ------------------------------------------------------------------------------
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
   'team',t.name,'league',t.league,
   'players',(select coalesce(jsonb_agg(jsonb_build_array(pt.id,pt.name,pt.pos,pt.price,pt.points) order by pt.points desc),'[]')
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

-- Permisos ------------------------------------------------------------------------------------
revoke execute on function public.fs_coach(int,text), public.fs_season_end(int), public.fs_next_official_round(int),
 public.fs_rate(uuid), public.fs_ledger_round(), public.fs_round_total(jsonb,text), public.fs_close_round(uuid,boolean),
 public.fantasy_auto_close() from public, anon, authenticated;
grant execute on function public.fantasy_auto_close() to service_role;
revoke execute on function public.league_cup_draw(uuid,int) from public, anon;
grant execute on function public.league_cup_draw(uuid,int) to authenticated;
revoke execute on function public.league_create(text,int,text), public.league_save(uuid,jsonb,int,uuid),
 public.league_play(uuid,uuid,text,text,int,uuid), public.league_round_edit(uuid,int,jsonb,jsonb,jsonb),
 public.league_close_round(uuid), public.league_snapshot(uuid) from public, anon;
grant execute on function public.league_create(text,int,text), public.league_save(uuid,jsonb,int,uuid),
 public.league_play(uuid,uuid,text,text,int,uuid), public.league_round_edit(uuid,int,jsonb,jsonb,jsonb),
 public.league_close_round(uuid), public.league_snapshot(uuid) to authenticated;
