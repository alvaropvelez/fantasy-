-- Arreglos de REVISION_CLAUDE.md (puntos 3 y 4).

-- 3. Precio = valor por rendimiento + efecto acumulado de la demanda.
-- El valor por rendimiento es la fórmula original (base por posición + 0,6 × media + 0,03 × total,
-- entre 3 y 15 M). La demanda suma ±0,1 M por voto neto con tope de ±0,5 M al día y se acumula.
-- Así un jugador nuevo no entra a 4 M por defecto y la demanda sigue moviendo el precio.
create or replace function public.recompute_prices() returns void
language sql security invoker set search_path='' as $$
 with d as (select (now() at time zone 'Europe/Madrid')::date as today),
 perf as (
  select p.id,
   (round(least(15,greatest(3,
     (case p.pos when 'POR' then 4.5 when 'DEF' then 5 when 'MED' then 5.5 else 6 end)
     + 0.6*coalesce(avg(s.points) filter (where s.minutes>0),0)
     + 0.03*coalesce(sum(s.points),0)))*2)*5)::int as price10
  from public.players p left join public.player_stats s on s.player_id=p.id
  where p.active group by p.id,p.pos
 ),
 votes as (
  select league,player,sign(sum(case kind when 'buy' then 1 else -1 end)) vote
  from public.fantasy_ledger,d where day=d.today-1 and kind in ('buy','sell')
  group by league,player
 ),
 net as (select player,sum(vote)::int as n from votes group by player),
 past as (
  select f.player,sum(least(5,greatest(-5,f.demand)))::int as off
  from public.fantasy_prices f,d where f.day<d.today group by f.player
 ),
 saved as (
  insert into public.fantasy_prices(player,day,price10,demand)
  select perf.id,d.today,
   least(9999,greatest(10,perf.price10+coalesce(past.off,0)+least(5,greatest(-5,coalesce(net.n,0))))),
   coalesce(net.n,0)
  from perf cross join d left join past on past.player=perf.id left join net on net.player=perf.id
  on conflict do nothing returning player,price10
 )
 update public.players p set price=s.price10/10.0,updated_at=now() from saved s
 where p.id=s.player and p.price<>s.price10/10.0
$$;

-- 4. Un jugador que deja su club o cambia de división se puede vender al último precio.
-- Comprar o pagar su cláusula sigue exigiendo que esté activo en la división de la liga.
create or replace function public.fantasy_action(lid uuid, who uuid, request uuid, action text,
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
  if action='sell' then
   select (p.price*10)::int into strict cost from public.players p where p.id=pid for share of p;
  else
   select (p.price*10)::int into strict cost from public.players p join public.teams t on p.team_id=t.id
    where p.id=pid and t.league=l.division and p.active for share of p;
  end if;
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
revoke execute on function public.recompute_prices(),
 public.fantasy_action(uuid,uuid,uuid,text,integer,integer,uuid) from public,anon,authenticated;
grant execute on function public.recompute_prices(),
 public.fantasy_action(uuid,uuid,uuid,text,integer,integer,uuid) to service_role;
