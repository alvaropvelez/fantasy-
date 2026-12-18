-- Prueba de 20261217140000_server_round2.sql en una base desechable (ver tests/league_server.sql).
-- Formaciones, entrenador, cierre automático, puntos de banquillo y técnico, copa, firstRound, escudos y fotos.
\set ON_ERROR_STOP 1
begin;
insert into public.teams(id,name,api_name,league) select -t,'Club '||t,'Club '||t,140 from generate_series(1,20) t;
insert into public.players(id,name,team_id,pos,price)
 select 900000+t*100+k,'J'||t||'-'||k,-t,case when k<=3 then 'POR' when k<=11 then 'DEF' when k<=19 then 'MED' else 'DEL' end,5
 from generate_series(1,20) t, generate_series(1,25) k;
-- Escudo y foto de API-Football (20261218190000_media.sql).
update public.teams set logo='https://media.api-sports.io/football/teams/1.png' where id=-1;
update public.players set photo='https://media.api-sports.io/football/players/900101.png' where id=900101;
-- Jornada 4 ya jugada y jornada 5 por empezar: una liga nueva empieza en la 5.
insert into public.fixtures(id,league,round,kickoff,status,home_id,away_id,home_goals,away_goals,processed) values
 (-4,140,'Regular Season - 4',now()-interval '7 days','FT',-1,-2,1,1,true),
 (-5,140,'Regular Season - 5',now()+interval '2 days','NS',-1,-2,null,null,false),
 (-6,140,'Regular Season - 6',now()+interval '9 days','NS',-1,-2,null,null,false);

-- Formaciones: 6-3-1 vale; los sistemas de dos defensas, no.
do $$
declare lid uuid := gen_random_uuid(); x uuid := gen_random_uuid();
begin
 insert into public.fantasy_leagues(id,name,division,season_start) values(lid,'F',140,'2026-08-01');
 insert into public.fantasy_members(league,actor,alias) values(lid,x,'X');
 insert into public.fantasy_roster(league,actor,player,slot) values
  (lid,x,900101,'xi'),(lid,x,900104,'xi'),(lid,x,900204,'xi'),(lid,x,900304,'xi'),(lid,x,900404,'xi'),(lid,x,900504,'xi'),
  (lid,x,900604,'xi'),(lid,x,900712,'xi'),(lid,x,900812,'xi'),(lid,x,900912,'xi'),(lid,x,901020,'xi');
 if public.fs_xi_problem(lid,x) is not null then raise exception '6-3-1: %', public.fs_xi_problem(lid,x); end if;
 -- 2-5-3
 update public.fantasy_roster set slot='reserve' where league=lid and player in (900304,900404,900504,900604);
 insert into public.fantasy_roster(league,actor,player,slot) values(lid,x,901112,'xi'),(lid,x,901212,'xi'),(lid,x,901320,'xi'),(lid,x,901420,'xi');
 update public.fantasy_roster set slot='reserve' where league=lid and player=901420;
 insert into public.fantasy_roster(league,actor,player,slot) values(lid,x,901312,'xi');
 if public.fs_xi_problem(lid,x) is distinct from 'Formación no permitida' then raise exception '2-5-3 aceptado: %', public.fs_xi_problem(lid,x); end if;
end $$;

select set_config('t.a','00000000-0000-0000-0000-00000000000a',true),
       set_config('t.b','00000000-0000-0000-0000-00000000000b',true);
set local role authenticated;
select set_config('request.jwt.claim.sub',current_setting('t.a'),true);
select set_config('t.lid',public.league_create('Amigos',1,'Ana')::text,true);
select set_config('t.code',public.league_invite(current_setting('t.lid')::uuid),true);
do $$
declare s jsonb := public.league_snapshot(current_setting('t.lid')::uuid); me jsonb; v int; c jsonb;
begin
 if s->'config'->'main'->>'jornada'<>'5' then raise exception 'jornada inicial: %', s->'config'->'main'->>'jornada'; end if;
 if s->'config'->'main'->>'roundCount'<>'6' then raise exception 'roundCount'; end if;
 if s->'market'->'t-1'->>'logo' is distinct from 'https://media.api-sports.io/football/teams/1.png' then raise exception 'escudo'; end if;
 if s->'market'->'t-2'->'logo' <> 'null'::jsonb then raise exception 'escudo vacío'; end if;
 if (select count(*) from jsonb_array_elements(s->'market'->'t-1'->'players') p
     where p->>0='900101' and p->>5='https://media.api-sports.io/football/players/900101.png')<>1 then raise exception 'foto'; end if;
 if (select count(*) from jsonb_array_elements(s->'market'->'t-1'->'players') p where p->>5 is not null)<>1 then raise exception 'fotos de más'; end if;
 -- Entrenador ajeno a la división: rechazado.
 me := s->'teams'->current_setting('t.a'); v := (s->>'version')::int;
 begin
  perform public.league_save(current_setting('t.lid')::uuid, jsonb_set(me,'{coach}','"c999"'), v, gen_random_uuid());
  raise exception 'entrenador ajeno aceptado';
 exception when raise_exception then if sqlerrm not like 'El entrenador%' then raise; end if; end;
end $$;
select set_config('request.jwt.claim.sub',current_setting('t.b'),true);
select public.league_join(current_setting('t.code'),'Bea');

-- A: un suplente, un técnico real y una venta (firstRound = 5).
reset role;
-- Club positivo para el técnico de prueba (los ids reales de API-Football son positivos).
insert into public.teams(id,name,api_name,league) values(77,'Club técnico','Club técnico',140);
insert into public.fixtures(id,league,round,kickoff,status,home_id,away_id,home_goals,away_goals,processed)
 values(-7,140,'Regular Season - 5',now()+interval '2 days','NS',77,-3,null,null,false);
set local role authenticated;
select set_config('request.jwt.claim.sub',current_setting('t.a'),true);
do $$
declare lid uuid := current_setting('t.lid')::uuid; s jsonb := public.league_snapshot(lid); me jsonb; sub text; sold text;
begin
 me := s->'teams'->current_setting('t.a');
 sub := me->'reserves'->>0; sold := me->'reserves'->>1;
 me := jsonb_set(me,'{bench}',jsonb_build_array(sub));
 me := jsonb_set(me,'{reserves}',(me->'reserves')-sub-sold);
 me := jsonb_set(me,'{coach}','"c77"');
 perform public.league_save(lid, me, (s->>'version')::int, gen_random_uuid());
 perform set_config('t.sub',sub,true);
 perform set_config('t.xi0',me->'players'->>0,true);
 s := public.league_snapshot(lid);
 if s->'teams'->current_setting('t.a')->>'coach'<>'c77' then raise exception 'técnico no guardado'; end if;
 if not exists(select from jsonb_array_elements(s->'config'->'main'->'coaches') c where c->>'id'='c77' and c->>'team'='Club técnico' and c->>'division'='1')
  then raise exception 'lista de entrenadores'; end if;
 if (select (x->>'firstRound')::int from jsonb_array_elements(s->'config'->'main'->'transfers') x where x->>'id'=sold)<>5
  then raise exception 'firstRound: %', s->'config'->'main'->'transfers'; end if;
 if (select count(*) from jsonb_array_elements(s->'config'->'main'->'transfers') x where x->>'request' is null)>0 then raise exception 'request'; end if;
 -- B no puede sortear la copa; A sí, una sola vez.
end $$;
select set_config('request.jwt.claim.sub',current_setting('t.b'),true);
do $$ begin perform public.league_cup_draw(current_setting('t.lid')::uuid,5); raise exception 'B sorteó'; exception when insufficient_privilege then null; end $$;
select set_config('request.jwt.claim.sub',current_setting('t.a'),true);
do $$
declare lid uuid := current_setting('t.lid')::uuid; c jsonb;
begin
 begin perform public.league_cup_draw(lid,7); raise exception 'copa fuera de temporada aceptada';
 exception when raise_exception then if sqlerrm not like 'Esa jornada%' then raise; end if; end;
 c := public.league_cup_draw(lid,5);
 if jsonb_array_length(c->'ordered')<>2 or (c->>'start')::int<>5 then raise exception 'copa: %', c; end if;
 begin perform public.league_cup_draw(lid,5); raise exception 'segundo sorteo';
 exception when raise_exception then if sqlerrm not like 'La copa%' then raise; end if; end;
 if public.league_snapshot(lid)->'config'->'main'->'copa'->>'start'<>'5' then raise exception 'copa en la foto'; end if;
end $$;

-- Empieza la jornada 5: el cron la cierra solo. Luego se juegan los partidos.
reset role;
update public.fixtures set kickoff=now() where id in (-5,-7);
do $$ begin if public.fantasy_auto_close()<>1 then raise exception 'cierre automático'; end if;
 if public.fantasy_auto_close()<>0 then raise exception 'cierre doble'; end if; end $$;
update public.fixtures set status='FT',home_goals=2,away_goals=0,processed=true where id in (-5,-7);
insert into public.player_stats(fixture_id,player_id,kickoff,pos,minutes,goals,points,appearance,bench_clean)
 values(-5,substr(current_setting('t.xi0'),3)::int,now(),'POR',90,0,7,'starter',null),
       (-5,substr(current_setting('t.sub'),3)::int,now(),(select pos from public.players where id=substr(current_setting('t.sub'),3)::int),30,1,9,'sub',true);
set local role authenticated;
select set_config('request.jwt.claim.sub',current_setting('t.a'),true);
do $$
declare lid uuid := current_setting('t.lid')::uuid; s jsonb := public.league_snapshot(lid); j jsonb; pos text; expected int;
begin
 j := s->'points'->'j5';
 if j is null or (j->>'auto')::boolean is not true then raise exception 'j5 automática: %', j; end if;
 if j->'cards'->current_setting('t.sub')->>'name' is null then raise exception 'fichas congeladas'; end if;
 if j->'coaches'->current_setting('t.a')->>'id'<>'c77' then raise exception 'técnico congelado'; end if;
 if (j->'coachScores'->>'c77')::int<>3 then raise exception 'resultado del técnico: %', j->'coachScores'; end if;
 if (j->>'final')::boolean is not true then raise exception 'final'; end if;
 if s->'config'->'main'->>'jornada'<>'6' then raise exception 'jornada tras el cierre'; end if;
 pos := j->'cards'->current_setting('t.sub')->>'pos';
 -- once 7 + banquillo (2 de entrada + gol + portería a cero con más de 20 min) + técnico 3
 expected := 7 + 2 + (case pos when 'POR' then 10+5 when 'DEF' then 8+4 when 'MED' then 7+2 else 6+1 end) + 3;
 perform set_config('t.j5',j::text,true), set_config('t.expected',expected::text,true);
end $$;
reset role;
do $$ declare j jsonb := current_setting('t.j5')::jsonb; e int := current_setting('t.expected')::int; begin
 if public.fs_round_total(j,current_setting('t.a'))<>e then
  raise exception 'total con banquillo y técnico: % <> %', public.fs_round_total(j,current_setting('t.a')), e; end if;
 if (select total_points from public.fantasy_members where actor=current_setting('t.a')::uuid and league=current_setting('t.lid')::uuid)<>e
 then raise exception 'total_points'; end if;
end $$;
rollback;
\echo league_round2.sql OK
