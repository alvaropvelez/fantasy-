-- Prueba de la capa de servidor (20261216230100_league_server.sql) en una base desechable.
-- Necesita los roles anon, authenticated y service_role y una función auth.uid() que lea
-- request.jwt.claim.sub, como en Supabase. Todo se revierte al final.
\set ON_ERROR_STOP 1
begin;
-- Catálogo de prueba: 20 clubes de Primera con 25 jugadores cada uno.
insert into public.teams(id,name,api_name,league) select -t,'Club '||t,'Club '||t,140 from generate_series(1,20) t;
insert into public.players(id,name,team_id,pos,price)
 select 900000+t*100+k,'J'||t||'-'||k,-t,case when k<=3 then 'POR' when k<=11 then 'DEF' when k<=19 then 'MED' else 'DEL' end,5
 from generate_series(1,20) t, generate_series(1,25) k;

-- Precio de un jugador según la foto que recibe la web.
create function pg_temp.price10(s jsonb, id text) returns int language sql as $f$
 select ((x->>3)::numeric*10)::int from jsonb_each(s->'market') t, jsonb_array_elements(t.value->'players') x where 'af'||(x->>0)=id
$f$;
grant execute on function pg_temp.price10(jsonb,text) to authenticated;
select set_config('t.a','00000000-0000-0000-0000-00000000000a',true),
       set_config('t.b','00000000-0000-0000-0000-00000000000b',true),
       set_config('t.c','00000000-0000-0000-0000-00000000000c',true);

-- Sin sesión no se puede hacer nada.
set local role anon;
do $$ begin perform public.league_list(); raise exception 'anon pudo llamar'; exception when insufficient_privilege then null; end $$;
set local role authenticated;
select set_config('request.jwt.claim.sub','',true);
do $$ begin perform public.league_list(); raise exception 'sin sesión'; exception when invalid_authorization_specification then null; end $$;
-- Las tablas y las funciones internas están cerradas.
do $$ begin perform 1 from public.fantasy_members; raise exception 'tabla abierta'; exception when insufficient_privilege then null; end $$;
do $$ begin perform public.fs_deal(gen_random_uuid(),gen_random_uuid()); raise exception 'interna abierta'; exception when insufficient_privilege then null; end $$;
do $$ begin perform public.fantasy_action(gen_random_uuid(),gen_random_uuid(),gen_random_uuid(),'reward'); raise exception 'acción abierta'; exception when insufficient_privilege then null; end $$;

-- A crea una liga de Primera e invita.
select set_config('request.jwt.claim.sub',current_setting('t.a'),true);
select set_config('t.lid',public.league_create('Amigos',1,'Ana')::text,true);
select set_config('t.code',public.league_invite(current_setting('t.lid')::uuid),true);
do $$
declare s jsonb := public.league_snapshot(current_setting('t.lid')::uuid); me jsonb;
begin
 me := s->'teams'->current_setting('t.a');
 if jsonb_array_length(me->'players')<>11 or jsonb_array_length(me->'reserves')<>7 then raise exception 'reparto: %', me; end if;
 if (me->>'cash10')::int<>1500 then raise exception 'saldo inicial'; end if;
 if jsonb_array_length(s->'config'->'main'->'offers')<>15 then raise exception 'ofertas'; end if;
 if s->'config'->'main'->>'division'<>'1' or s->'profiles'->current_setting('t.a')->>'name'<>'Ana' then raise exception 'config'; end if;
end $$;

-- B entra con el código y recibe 18 jugadores distintos.
select set_config('request.jwt.claim.sub',current_setting('t.b'),true);
do $$ begin
 if public.league_join(lower(current_setting('t.code')),'Bea')::text<>current_setting('t.lid') then raise exception 'unirse'; end if;
 perform public.league_join(current_setting('t.code'),'Bea'); -- repetir no duplica
 if (select count(*) from jsonb_object_keys(public.league_snapshot(current_setting('t.lid')::uuid)->'teams'))<>2 then raise exception 'miembros'; end if;
end $$;

-- C no pertenece a la liga.
select set_config('request.jwt.claim.sub',current_setting('t.c'),true);
do $$ begin perform public.league_snapshot(current_setting('t.lid')::uuid); raise exception 'C leyó la liga'; exception when insufficient_privilege then null; end $$;
do $$ begin perform public.league_join('NOEXISTE','C'); raise exception 'código falso'; exception when raise_exception then null; end $$;

-- A vende una reserva y ficha una oferta en un solo guardado.
select set_config('request.jwt.claim.sub',current_setting('t.a'),true);
do $$
declare lid uuid := current_setting('t.lid')::uuid; s jsonb := public.league_snapshot(lid); me jsonb; offer text; sold text;
 req uuid := gen_random_uuid(); r1 jsonb; r2 jsonb; price int; before int;
begin
 me := s->'teams'->current_setting('t.a');
 before := (me->>'cash10')::int;
 sold := me->'reserves'->>0;
 select x into offer from jsonb_array_elements_text(s->'config'->'main'->'offers') x limit 1;
 price := pg_temp.price10(s,offer);
 me := jsonb_set(me,'{reserves}',(me->'reserves')-sold || to_jsonb(offer));
 me := jsonb_set(me,'{cash10}','999999'); -- el saldo enviado se ignora
 r1 := public.league_save(lid, me, (s->>'version')::int, req);
 r2 := public.league_save(lid, me, (s->>'version')::int, req); -- reintento idempotente
 if r1<>r2 then raise exception 'idempotencia'; end if;
 if (r1->>'cash10')::int<>before - price + pg_temp.price10(s,sold) then raise exception 'saldo tras guardar: %', r1; end if;
 begin
  perform public.league_save(lid, me, (s->>'version')::int, gen_random_uuid());
  raise exception 'versión antigua aceptada';
 exception when serialization_failure then null; end;
 -- Un once inválido no se guarda y no cobra nada.
 s := public.league_snapshot(lid); me := s->'teams'->current_setting('t.a');
 begin
  perform public.league_save(lid, jsonb_set(me,'{players}',(me->'players')-0), (s->>'version')::int, gen_random_uuid());
  raise exception 'once de 10 aceptado';
 exception when raise_exception then if sqlerrm not like 'El once%' then raise; end if; end;
 if (public.league_snapshot(lid)->'teams'->current_setting('t.a')->>'cash10')::int<>(r1->>'cash10')::int then raise exception 'cobro con error'; end if;
 -- Premio diario una sola vez.
 perform public.league_play(lid, gen_random_uuid(), 'reward');
 begin
  perform public.league_play(lid, gen_random_uuid(), 'reward');
  raise exception 'premio doble';
 exception when raise_exception then if sqlerrm<>'Esa operación ya se hizo hoy' then raise; end if; end;
end $$;

-- B paga la cláusula de un titular de A.
select set_config('request.jwt.claim.sub',current_setting('t.b'),true);
do $$
declare lid uuid := current_setting('t.lid')::uuid; s jsonb := public.league_snapshot(lid); target text; cost int; a0 int; r jsonb;
begin
 target := s->'teams'->current_setting('t.a')->'players'->>0;
 cost := pg_temp.price10(s,target);
 a0 := (s->'teams'->current_setting('t.a')->>'cash10')::int;
 r := public.league_play(lid, gen_random_uuid(), 'clause', target, cost, current_setting('t.a')::uuid);
 s := public.league_snapshot(lid);
 if not (s->'teams'->current_setting('t.b')->'reserves') ? target then raise exception 'cláusula: jugador'; end if;
 if (s->'teams'->current_setting('t.a')->>'cash10')::int<>a0+cost then raise exception 'cláusula: vendedor'; end if;
 -- B no puede cerrar la jornada.
 begin perform public.league_close_round(lid); raise exception 'B cerró'; exception when insufficient_privilege then null; end;
end $$;

-- A cierra: su once quedó con 10 jugadores tras el clausulazo, así que queda excluido; B puntúa.
select set_config('request.jwt.claim.sub',current_setting('t.a'),true);
do $$
declare lid uuid := current_setting('t.lid')::uuid; r jsonb; s jsonb;
begin
 r := public.league_close_round(lid);
 if not (r->'excluded') ? current_setting('t.a') then raise exception 'A debía quedar excluido: %', r; end if;
 s := public.league_snapshot(lid);
 if s->'config'->'main'->>'jornada'<>'2' or jsonb_array_length(s->'points'->'j1'->'lineups'->current_setting('t.b'))<>11 then raise exception 'cierre'; end if;
end $$;
rollback;
\echo league_server.sql OK
