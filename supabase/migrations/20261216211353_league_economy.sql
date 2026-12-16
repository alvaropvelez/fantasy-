-- Solo el servicio que valida la sesión puede llamar a estas funciones.
-- El actor se obtiene de la sesión verificada, nunca del cuerpo recibido del navegador.
create table public.fantasy_leagues (
 id uuid primary key default gen_random_uuid(),
 name text not null check(length(trim(name)) between 1 and 40),
 division int not null check(division in (140,141)),
 season_start date not null, previous_round text
);
create table public.fantasy_members (
 league uuid references public.fantasy_leagues on delete cascade,
 actor uuid not null, alias text not null check(length(trim(alias)) between 1 and 40),
 cash10 integer not null default 1500 check(cash10>=0),
 total_points integer not null default 0,
 primary key(league,actor)
);
create index fantasy_members_actor on public.fantasy_members(actor);
create table public.fantasy_roster (
 league uuid not null, actor uuid not null, player int references public.players,
 extra10 integer not null default 0 check(extra10>=0),
 slot text not null default 'reserve' check(slot in ('xi','bench','reserve')),
 primary key(league,player),
 foreign key(league,actor) references public.fantasy_members on delete cascade
);
create index roster_owner on public.fantasy_roster(league,actor);
create index roster_player on public.fantasy_roster(player);
create table public.fantasy_market (
 league uuid references public.fantasy_leagues on delete cascade, day date not null,
 player int references public.players, last_points integer, primary key(league,day,player)
);
create index market_player on public.fantasy_market(player);
create table public.fantasy_ledger (
 league uuid not null references public.fantasy_leagues on delete cascade,
 request_id uuid not null, actor uuid not null, counterparty uuid,
 kind text not null check(kind in ('reward','buy','sell','clause','boost')),
 player int references public.players, amount10 integer not null check(amount10>0),
 at_time timestamptz not null default now(), day date not null default (now() at time zone 'Europe/Madrid')::date,
 primary key(league,actor,request_id)
);
create unique index one_reward_per_day on public.fantasy_ledger(league,actor,day) where kind='reward';
create index ledger_daily on public.fantasy_ledger(day,player);
create index ledger_player on public.fantasy_ledger(player);
create table public.fantasy_prices (
 player int references public.players, day date not null,
 price10 int not null check(price10>0), demand int not null, primary key(player,day)
);

alter table public.fantasy_leagues enable row level security;
alter table public.fantasy_members enable row level security;
alter table public.fantasy_roster enable row level security;
alter table public.fantasy_market enable row level security;
alter table public.fantasy_ledger enable row level security;
alter table public.fantasy_prices enable row level security;
revoke all on public.fantasy_leagues,public.fantasy_members,public.fantasy_roster,
 public.fantasy_market,public.fantasy_ledger,public.fantasy_prices from public,anon,authenticated;
grant select,insert,update,delete on public.fantasy_leagues,public.fantasy_members,public.fantasy_roster,
 public.fantasy_market,public.fantasy_ledger,public.fantasy_prices to service_role;
grant select,update on public.players to service_role;
grant select on public.teams,public.player_stats,public.fixtures to service_role;

-- Una fila por cuenta y temporada. No exportar identificadores internos.
create view public.fantasy_world with (security_invoker=true) as
 select season_start,alias,total_points,
 rank() over(partition by season_start order by total_points desc) as place
 from (select distinct on (l.season_start,m.actor) l.season_start,m.actor,m.alias,m.total_points
       from public.fantasy_members m join public.fantasy_leagues l on m.league=l.id
       order by l.season_start,m.actor,m.total_points desc,m.league) s;
revoke all on public.fantasy_world from public,anon,authenticated;
grant select on public.fantasy_world to service_role;

-- Mercado compartido e inmutable hasta el cambio de día de Madrid.
create function public.rotate_market(lid uuid) returns void
language plpgsql security invoker set search_path='' as $$
declare
 l public.fantasy_leagues;
 today date := (now() at time zone 'Europe/Madrid')::date;
begin
 select * into strict l from public.fantasy_leagues where id=lid for update;
 if exists(select from public.fantasy_market where league=lid and day=today) then return; end if;
 insert into public.fantasy_market(league,day,player,last_points)
 with scores as (
  select s.player_id,sum(s.points)::int n from public.player_stats s
  join public.fixtures f on f.id=s.fixture_id
  where f.league=l.division and f.round=l.previous_round
    and f.kickoff>=l.season_start::timestamp at time zone 'Europe/Madrid'
    and f.kickoff<(l.season_start+interval '1 year') at time zone 'Europe/Madrid'
    and f.processed
  group by s.player_id
 ), pool as (
  select p.id,s.n,exists(select from public.fantasy_market y
    where y.league=lid and y.player=p.id and y.day=today-1) reused,
    md5(lid::text||today::text||p.id::text) as lottery
  from public.players p join public.teams t on t.id=p.team_id
  left join scores s on s.player_id=p.id
  where p.active and t.league=l.division
  and not exists(select from public.fantasy_roster r where r.league=lid and r.player=p.id)
 ), ranked as (
  select *,row_number() over(order by reused,coalesce(n>=10,false) desc,n desc nulls last,lottery) place from pool
 )
 select lid,today,id,n from ranked order by (place<=3) desc,reused,lottery limit 15;
end $$;

-- Cotización propia. Un voto neto por liga, hasta cinco pasos diarios de 100.000 €.
-- Registrar el precio y actualizar el catálogo en la misma transacción, una sola vez.
create or replace function public.recompute_prices() returns void
language sql security invoker set search_path='' as $$
 with d as (select (now() at time zone 'Europe/Madrid')::date as today),
 votes as (
  select league,player,sign(sum(case kind when 'buy' then 1 else -1 end)) vote
  from public.fantasy_ledger,d where day=d.today-1 and kind in ('buy','sell')
  group by league,player
 ), net as (select player,sum(vote)::int as n from votes group by player),
 saved as (
  insert into public.fantasy_prices(player,day,price10,demand)
  select p.id,d.today,least(9999,greatest(10,(p.price*10)::int+least(5,greatest(-5,coalesce(net.n,0))))),coalesce(net.n,0)
  from public.players p cross join d left join net on net.player=p.id where p.active
  on conflict do nothing returning player,price10
 )
 update public.players p set price=s.price10/10.0,updated_at=now() from saved s
 where p.id=s.player and p.price<>s.price10/10.0
$$;

-- Todas las escrituras monetarias se serializan dentro de cada liga.
-- El precio esperado protege al comprador de una cotización obsoleta.
create function public.fantasy_action(lid uuid, who uuid, request uuid, action text,
 pid integer default null, expected10 integer default null, seller uuid default null)
 returns integer language plpgsql security invoker set search_path='' as $$
declare
 l public.fantasy_leagues;
 m public.fantasy_members;
 item public.fantasy_roster;
 prev public.fantasy_ledger;
 today date := (now() at time zone 'Europe/Madrid')::date;
 cost integer;
 delta integer;
begin
 select * into strict l from public.fantasy_leagues where id=lid for update;
 select * into strict m from public.fantasy_members where league=lid and actor=who for update;
 select * into prev from public.fantasy_ledger where league=lid and actor=who and request_id=request;
 if found then
  if action is distinct from prev.kind or pid is distinct from prev.player
    or seller is distinct from prev.counterparty or (action<>'reward' and expected10 is distinct from prev.amount10)
   then raise exception 'request already used'; end if;
  return m.cash10;
 end if;
 if action='reward' then
  if pid is not null or seller is not null or expected10 is not null then raise exception 'invalid reward'; end if;
  cost:=5; delta:=5;
 else
  select (p.price*10)::int into strict cost from public.players p join public.teams t on p.team_id=t.id
   where p.id=pid and t.league=l.division and p.active for share of p;
  select * into item from public.fantasy_roster where league=lid and player=pid for update;
  if action in ('buy','clause') and (select count(*) from public.fantasy_roster where league=lid and actor=who)>=25
    then raise exception 'roster full'; end if;
  if action<>'clause' and seller is not null then raise exception 'invalid seller'; end if;
  if action='buy' then
   if item.actor is not null or not exists(select from public.fantasy_market where league=lid and day=today and player=pid)
    then raise exception 'not listed'; end if;
   insert into public.fantasy_roster(league,actor,player) values(lid,who,pid);
  elsif action='clause' then
   if item.actor is null or seller is distinct from item.actor or item.actor=who then raise exception 'invalid seller'; end if;
   cost:=cost+item.extra10;
   update public.fantasy_members set cash10=cash10+cost where league=lid and actor=item.actor;
   update public.fantasy_roster set actor=who,extra10=0,slot='reserve' where league=lid and player=pid;
  elsif action='sell' then
   if item.actor is distinct from who or item.slot<>'reserve' then raise exception 'reserve only'; end if;
   delete from public.fantasy_roster where league=lid and player=pid;
  elsif action='boost' then
   if item.actor is distinct from who or expected10 is null or expected10<=0 or expected10>m.cash10
    then raise exception 'invalid boost'; end if;
   cost:=expected10;
   update public.fantasy_roster set extra10=extra10+2*cost where league=lid and player=pid;
  else raise exception 'invalid action';
  end if;
  if cost is distinct from expected10 or cost<=0 then raise exception 'price changed'; end if;
  delta:=case when action='sell' then cost else -cost end;
 end if;
 if m.cash10+delta<0 then raise exception 'insufficient funds'; end if;
 insert into public.fantasy_ledger(league,actor,request_id,kind,player,amount10,counterparty)
 values(lid,who,request,action,pid,cost,seller);
 update public.fantasy_members set cash10=cash10+delta where league=lid and actor=who;
 return m.cash10+delta;
end $$;
revoke execute on function public.rotate_market(uuid),public.recompute_prices(),
 public.fantasy_action(uuid,uuid,uuid,text,integer,integer,uuid) from public,anon,authenticated;
grant execute on function public.rotate_market(uuid),public.recompute_prices(),
 public.fantasy_action(uuid,uuid,uuid,text,integer,integer,uuid) to service_role;
