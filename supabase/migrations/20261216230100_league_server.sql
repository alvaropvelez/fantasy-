-- Capa de servidor de las ligas (CLAUDE_NEXT.md, parte 1).
-- La web llama a estas funciones con la sesión de Supabase Auth. La identidad sale siempre de
-- auth.uid(); el navegador nunca envía su UID, rol, saldo, puntos ni cláusulas.
-- Las tablas siguen cerradas a anon y authenticated: solo se accede a través de estas funciones.

alter table public.fantasy_leagues
 add column created_by uuid,
 add column created_at timestamptz not null default now(),
 add column current_round int not null default 1;
alter table public.fantasy_members
 add column role text not null default 'player' check (role in ('owner','player')),
 add column team_name text not null default 'Mi equipo' check (length(team_name) between 1 and 40),
 add column form text not null default '433',
 add column version int not null default 0,
 add column joined_at timestamptz not null default now();
alter table public.fantasy_roster add column ord int not null default 0;

create table public.fantasy_invites (
 code text primary key,
 league uuid not null references public.fantasy_leagues on delete cascade,
 created_by uuid not null,
 expires_at timestamptz not null,
 uses int not null default 0,
 max_uses int not null default 30
);
create table public.fantasy_rounds (
 league uuid not null references public.fantasy_leagues on delete cascade,
 n int not null,
 closed_at timestamptz not null,
 lineups jsonb not null default '{}',
 benches jsonb not null default '{}',
 excluded jsonb not null default '{}',
 pts jsonb not null default '{}',
 bench_manual jsonb not null default '{}',
 coach_scores jsonb not null default '{}',
 primary key (league, n)
);
create table public.fantasy_requests (
 league uuid not null references public.fantasy_leagues on delete cascade,
 actor uuid not null,
 request uuid not null,
 result jsonb not null,
 at_time timestamptz not null default now(),
 primary key (league, actor, request)
);
alter table public.fantasy_invites enable row level security;
alter table public.fantasy_rounds enable row level security;
alter table public.fantasy_requests enable row level security;
revoke all on public.fantasy_invites, public.fantasy_rounds, public.fantasy_requests from public, anon, authenticated;
grant select, insert, update, delete on public.fantasy_invites, public.fantasy_rounds, public.fantasy_requests to service_role;

-- Utilidades internas ------------------------------------------------------------------------

create function public.fs_who() returns uuid language plpgsql stable set search_path='' as $$
declare u uuid := auth.uid();
begin
 if u is null then raise exception 'Inicia sesión para continuar' using errcode='28000'; end if;
 return u;
end $$;

create function public.fs_pid(id text) returns int language plpgsql immutable set search_path='' as $$
begin
 if id is null or id !~ '^af[0-9]{1,9}$' then raise exception 'Jugador no válido: %', coalesce(id,'(vacío)'); end if;
 return substr(id,3)::int;
end $$;

create function public.fs_member(lid uuid, who uuid, lock boolean default false)
returns public.fantasy_members language plpgsql set search_path='' as $$
declare m public.fantasy_members;
begin
 if lock then select * into m from public.fantasy_members where league=lid and actor=who for update;
 else select * into m from public.fantasy_members where league=lid and actor=who; end if;
 if not found then raise exception 'No perteneces a esta liga' using errcode='42501'; end if;
 return m;
end $$;

create function public.fs_round_no(r text) returns int language sql immutable set search_path='' as $$
 select nullif(substring(r from '([0-9]+)\s*$'),'')::int
$$;

-- Última jornada oficial terminada de la división, según fixtures.round.
create function public.fs_refresh_previous_round(lid uuid) returns void language sql set search_path='' as $$
 update public.fantasy_leagues l set previous_round = x.round
 from (select f.round from public.fixtures f join public.fantasy_leagues l2 on l2.id=lid
       where f.league=l2.division and f.processed and f.round is not null
       order by f.kickoff desc limit 1) x
 where l.id=lid and l.previous_round is distinct from x.round
$$;

-- Problema del once guardado de un mánager, o null si es válido.
create function public.fs_xi_problem(lid uuid, who uuid) returns text language plpgsql stable set search_path='' as $$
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
 if (d::text||m::text||f::text) <> all (array['541','532','523','460','451','442','433','424','361','352','343','334','253','262','244'])
  then return 'Formación no permitida'; end if;
 select max(c) into club from (select count(*) c from public.fantasy_roster r join public.players p on p.id=r.player
   where r.league=lid and r.actor=who and r.slot='xi' group by p.team_id) x;
 if club>3 then return 'Máximo 3 titulares por club'; end if;
 select count(*) into b from public.fantasy_roster where league=lid and actor=who and slot='bench';
 if b>4 then return 'Máximo 4 suplentes'; end if;
 return null;
end $$;

-- Reparto inicial: 18 futbolistas libres de la división (2 POR, 6 DEF, 6 MED, 4 DEL) con un once
-- 4-4-2 válido. Gratis. Si el catálogo no da para ello, la transacción entera se revierte.
create function public.fs_deal(lid uuid, who uuid) returns void language plpgsql set search_path='' as $$
declare
 div int;
 r record;
 quota jsonb := '{"POR":2,"DEF":6,"MED":6,"DEL":4}';
 need jsonb := '{"POR":1,"DEF":4,"MED":4,"DEL":2}';
 taken jsonb := '{"POR":0,"DEF":0,"MED":0,"DEL":0}';
 xi jsonb := '{"POR":0,"DEF":0,"MED":0,"DEL":0}';
 clubs jsonb := '{}';
 total int := 0; xin int := 0; slot text;
begin
 select division into strict div from public.fantasy_leagues where id=lid;
 if exists(select from public.fantasy_roster where league=lid and actor=who) then return; end if;
 for r in
  select p.id, p.pos, p.team_id from public.players p join public.teams t on t.id=p.team_id
  where p.active and t.league=div
    and not exists(select from public.fantasy_roster x where x.league=lid and x.player=p.id)
  order by md5(lid::text||who::text||p.id::text)
 loop
  exit when total=18;
  continue when (taken->>r.pos)::int >= (quota->>r.pos)::int;
  slot := 'reserve';
  if (xi->>r.pos)::int < (need->>r.pos)::int and coalesce((clubs->>r.team_id::text)::int,0) < 3 then
   slot := 'xi';
   xi := jsonb_set(xi, array[r.pos], to_jsonb((xi->>r.pos)::int+1));
   clubs := jsonb_set(clubs, array[r.team_id::text], to_jsonb(coalesce((clubs->>r.team_id::text)::int,0)+1));
   xin := xin+1;
  end if;
  insert into public.fantasy_roster(league,actor,player,slot) values(lid,who,r.id,slot);
  taken := jsonb_set(taken, array[r.pos], to_jsonb((taken->>r.pos)::int+1));
  total := total+1;
 end loop;
 if total<18 or xin<11 then
  raise exception 'Todavía no hay jugadores suficientes en esta división. Espera a que se carguen las plantillas.';
 end if;
 update public.fantasy_members set form='442' where league=lid and actor=who;
end $$;

create function public.fs_alias(a text) returns text language plpgsql immutable set search_path='' as $$
declare s text := btrim(regexp_replace(coalesce(a,''), '\s+', ' ', 'g'));
begin
 if length(s) not between 1 and 24 then raise exception 'El alias debe tener entre 1 y 24 caracteres'; end if;
 return s;
end $$;

-- API pública (authenticated) -----------------------------------------------------------------

create function public.league_list() returns jsonb language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',l.id,'name',l.name,'division',case l.division when 140 then 1 else 2 end,
   'alias',m.alias,'role',m.role,'members',(select count(*) from public.fantasy_members x where x.league=l.id))
   order by m.joined_at), '[]')
 from public.fantasy_members m join public.fantasy_leagues l on l.id=m.league
 where m.actor=public.fs_who()
$$;

create function public.league_create(p_name text, p_division int, p_alias text)
returns uuid language plpgsql security definer set search_path='' as $$
declare who uuid := public.fs_who(); lid uuid; nm text := btrim(coalesce(p_name,''));
begin
 if length(nm) not between 1 and 40 then raise exception 'El nombre de la liga debe tener entre 1 y 40 caracteres'; end if;
 if p_division not in (1,2) then raise exception 'Elige Primera (1) o Segunda (2)'; end if;
 if (select count(*) from public.fantasy_leagues where created_by=who and created_at>now()-interval '1 day')>=5
  then raise exception 'Has creado demasiadas ligas hoy'; end if;
 insert into public.fantasy_leagues(name,division,season_start,created_by)
 values(nm, case p_division when 1 then 140 else 141 end, date '2026-08-01', who) returning id into lid;
 insert into public.fantasy_members(league,actor,alias,role) values(lid,who,public.fs_alias(p_alias),'owner');
 perform public.fs_refresh_previous_round(lid);
 perform public.fs_deal(lid,who);
 perform public.rotate_market(lid);
 return lid;
end $$;

create function public.league_invite(lid uuid) returns text language plpgsql security definer set search_path='' as $$
declare who uuid := public.fs_who(); m public.fantasy_members := public.fs_member(lid,who); c text;
begin
 if m.role<>'owner' then raise exception 'Solo quien creó la liga puede invitar' using errcode='42501'; end if;
 if (select count(*) from public.fantasy_invites where league=lid and created_by=who and expires_at>now()+interval '6 days 23 hours')>=10
  then raise exception 'Demasiadas invitaciones seguidas'; end if;
 c := upper(substr(encode(extensions.gen_random_bytes(8),'hex'),1,10));
 insert into public.fantasy_invites(code,league,created_by,expires_at) values(c,lid,who,now()+interval '7 days');
 return c;
end $$;

create function public.league_join(p_code text, p_alias text) returns uuid language plpgsql security definer set search_path='' as $$
declare who uuid := public.fs_who(); inv public.fantasy_invites;
begin
 select * into inv from public.fantasy_invites where code=upper(btrim(coalesce(p_code,''))) for update;
 if not found or inv.expires_at<now() or inv.uses>=inv.max_uses then raise exception 'Invitación no válida o caducada'; end if;
 perform 1 from public.fantasy_leagues where id=inv.league for update;
 if exists(select from public.fantasy_members where league=inv.league and actor=who) then return inv.league; end if;
 if (select count(*) from public.fantasy_members where league=inv.league)>=30 then raise exception 'La liga está completa'; end if;
 insert into public.fantasy_members(league,actor,alias) values(inv.league,who,public.fs_alias(p_alias));
 perform public.fs_deal(inv.league,who);
 update public.fantasy_invites set uses=uses+1 where code=inv.code;
 return inv.league;
end $$;

-- Guarda once, banquillo y reservas, y liquida en la misma transacción las compras (jugadores
-- nuevos de las ofertas de hoy) y ventas (jugadores que desaparecen). El saldo, las cláusulas y
-- los precios del cuerpo enviado se ignoran: el servidor los recalcula.
create function public.league_save(lid uuid, team jsonb, base_version int, request uuid)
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
 select coalesce(array_agg(public.fs_pid(x)),'{}') into xi from jsonb_array_elements_text(coalesce(team->'players','[]')) x;
 select coalesce(array_agg(public.fs_pid(x) order by o),'{}') into bench from jsonb_array_elements_text(coalesce(team->'bench','[]')) with ordinality t(x,o);
 select coalesce(array_agg(public.fs_pid(x)),'{}') into res from jsonb_array_elements_text(coalesce(team->'reserves','[]')) x;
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
 update public.fantasy_roster set slot='xi' where league=lid and actor=who and player = any (xi);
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

-- Premio diario, protección y clausulazo. Las compras y ventas van con league_save.
create function public.league_play(lid uuid, request uuid, kind text, pid text default null,
 expected10 int default null, seller uuid default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare who uuid := public.fs_who(); cash int; p int;
begin
 perform public.fs_member(lid,who);
 if kind not in ('reward','boost','clause') then raise exception 'Operación no válida'; end if;
 p := case when kind='reward' then null else public.fs_pid(pid) end;
 cash := public.fantasy_action(lid,who,request,kind,p,case when kind='reward' then null else expected10 end,
   case when kind='clause' then seller else null end);
 update public.fantasy_members set version=version+1 where league=lid and actor in (who, seller);
 return jsonb_build_object('cash10',cash,'version',(select version from public.fantasy_members where league=lid and actor=who));
exception
 when unique_violation then raise exception 'Esa operación ya se hizo hoy';
end $$;

-- Cierre de jornada (por ahora lo lanza el creador de la liga). Congela once y banquillo.
create function public.league_close_round(lid uuid) returns jsonb language plpgsql security definer set search_path='' as $$
declare who uuid := public.fs_who(); l public.fantasy_leagues; m public.fantasy_members;
 r record; lineups jsonb := '{}'; benches jsonb := '{}'; excluded jsonb := '{}'; problem text;
begin
 m := public.fs_member(lid,who);
 if m.role<>'owner' then raise exception 'Solo quien creó la liga puede cerrar la jornada' using errcode='42501'; end if;
 select * into strict l from public.fantasy_leagues where id=lid for update;
 for r in select actor from public.fantasy_members where league=lid for update loop
  problem := public.fs_xi_problem(lid,r.actor);
  if problem is not null then excluded := excluded || jsonb_build_object(r.actor::text,problem); continue; end if;
  lineups := lineups || jsonb_build_object(r.actor::text,
   (select jsonb_agg('af'||player order by player) from public.fantasy_roster where league=lid and actor=r.actor and slot='xi'));
  benches := benches || jsonb_build_object(r.actor::text,
   coalesce((select jsonb_agg('af'||player order by ord) from public.fantasy_roster where league=lid and actor=r.actor and slot='bench'),'[]'));
 end loop;
 insert into public.fantasy_rounds(league,n,closed_at,lineups,benches,excluded)
 values(lid,l.current_round,now(),lineups,benches,excluded);
 update public.fantasy_leagues set current_round=current_round+1 where id=lid;
 return jsonb_build_object('closed',l.current_round,'excluded',excluded);
end $$;

-- Correcciones manuales del creador de la liga. Solo se guardan los mapas manuales.
create function public.league_round_edit(lid uuid, n int, pts jsonb, bench_manual jsonb, coach_scores jsonb)
returns void language plpgsql security definer set search_path='' as $$
declare m public.fantasy_members := public.fs_member(lid,public.fs_who());
begin
 if m.role<>'owner' then raise exception 'Solo quien creó la liga puede corregir puntos' using errcode='42501'; end if;
 if jsonb_typeof(coalesce(pts,'{}'))<>'object' or jsonb_typeof(coalesce(bench_manual,'{}'))<>'object' then raise exception 'Datos no válidos'; end if;
 update public.fantasy_rounds r set pts=coalesce(league_round_edit.pts,'{}'), bench_manual=coalesce(league_round_edit.bench_manual,'{}'),
  coach_scores=coalesce(league_round_edit.coach_scores,'{}')
 where r.league=lid and r.n=league_round_edit.n;
 if not found then raise exception 'Esa jornada no está cerrada'; end if;
end $$;

create function public.league_rename(lid uuid, p_name text) returns void language plpgsql security definer set search_path='' as $$
declare m public.fantasy_members := public.fs_member(lid,public.fs_who()); nm text := btrim(coalesce(p_name,''));
begin
 if m.role<>'owner' then raise exception 'Solo quien creó la liga puede renombrarla' using errcode='42501'; end if;
 if length(nm) not between 1 and 40 then raise exception 'Nombre no válido'; end if;
 update public.fantasy_leagues set name=nm where id=lid;
end $$;

-- Foto completa de la liga con la forma de las colecciones que ya entiende web/index.html.
create function public.league_snapshot(lid uuid) returns jsonb language plpgsql security definer set search_path='' as $$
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
   'players',coalesce((select jsonb_agg('af'||player order by player) from public.fantasy_roster where league=lid and actor=m.actor and slot='xi'),'[]'),
   'bench',coalesce((select jsonb_agg('af'||player order by ord) from public.fantasy_roster where league=lid and actor=m.actor and slot='bench'),'[]'),
   'reserves',coalesce((select jsonb_agg('af'||player order by player) from public.fantasy_roster where league=lid and actor=m.actor and slot='reserve'),'[]'),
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

-- Permisos: solo estas funciones, solo con sesión iniciada.
do $$
declare f text;
begin
 foreach f in array array[
  'public.fs_who()','public.fs_pid(text)','public.fs_member(uuid,uuid,boolean)','public.fs_round_no(text)',
  'public.fs_refresh_previous_round(uuid)','public.fs_xi_problem(uuid,uuid)','public.fs_deal(uuid,uuid)','public.fs_alias(text)',
  'public.league_list()','public.league_create(text,int,text)','public.league_invite(uuid)','public.league_join(text,text)',
  'public.league_save(uuid,jsonb,int,uuid)','public.league_play(uuid,uuid,text,text,int,uuid)','public.league_close_round(uuid)',
  'public.league_round_edit(uuid,int,jsonb,jsonb,jsonb)','public.league_rename(uuid,text)','public.league_snapshot(uuid)']
 loop
  execute 'revoke execute on function '||f||' from public, anon, authenticated';
 end loop;
 foreach f in array array[
  'public.league_list()','public.league_create(text,int,text)','public.league_invite(uuid)','public.league_join(text,text)',
  'public.league_save(uuid,jsonb,int,uuid)','public.league_play(uuid,uuid,text,text,int,uuid)','public.league_close_round(uuid)',
  'public.league_round_edit(uuid,int,jsonb,jsonb,jsonb)','public.league_rename(uuid,text)','public.league_snapshot(uuid)']
 loop
  execute 'grant execute on function '||f||' to authenticated';
 end loop;
end $$;
