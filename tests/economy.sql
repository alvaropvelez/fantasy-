-- Ejecutar solo en una base local desechable.
begin;
insert into public.teams(id,name,api_name,league) values(-1,'A','A',140),(-2,'B','B',141);
insert into public.players(id,name,team_id,pos,price)
 select -x,'Jugador '||x,case when x=60 then -2 else -1 end,'MED',6 from generate_series(1,60) x;
insert into public.fixtures(id,league,round,kickoff,processed) values(-900,140,'J1',now()-interval '1 day',true);
insert into public.player_stats(fixture_id,player_id,points)
 select -900,-x,case when x<=10 then 12 else 3 end from generate_series(1,60) x;
do $$
begin
 if has_table_privilege('authenticated','public.fantasy_members','update')
 or has_table_privilege('anon','public.fantasy_ledger','select')
 or has_function_privilege('authenticated','public.fantasy_action(uuid,uuid,uuid,text,integer,integer,uuid)','execute')
 or has_function_privilege('anon','public.recompute_prices()','execute') then raise exception 'permisos excesivos'; end if;
end $$;
set local role service_role;
do $$
declare
 l uuid:=gen_random_uuid(); l2 uuid:=gen_random_uuid(); a uuid:=gen_random_uuid(); b uuid:=gen_random_uuid();
 req uuid:=gen_random_uuid(); pid int; pid2 int; ids int[]; day0 date:=(now() at time zone 'Europe/Madrid')::date;
begin
 insert into public.fantasy_leagues values(l,'Norte',140,day0-30,'J1'),(l2,'Sur',141,day0-30,'J1');
 insert into public.fantasy_members(league,actor,alias,total_points) values(l,a,'A',30),(l,b,'B',60),(l2,a,'A2',80);
 if (select count(*) from public.fantasy_world)<>2 or (select alias from public.fantasy_world where place=1)<>'A2' then raise exception 'mundial'; end if;
 perform public.rotate_market(l);
 perform public.rotate_market(l);
 select array_agg(player) into ids from public.fantasy_market where league=l;
 if cardinality(ids)<>15 or -60=any(ids) or (select count(*) from public.fantasy_market where league=l and last_points>=10)<3 then raise exception 'mercado'; end if;
 pid:=ids[1];pid2:=ids[2];
 if public.fantasy_action(l,a,req,'reward')<>1505 then raise exception 'recompensa'; end if;
 if public.fantasy_action(l,a,req,'reward')<>1505 then raise exception 'idempotencia'; end if;
 begin
  perform public.fantasy_action(l,a,gen_random_uuid(),'reward');
  raise exception 'premio duplicado';
 exception when unique_violation then null;end;
 begin
  perform public.fantasy_action(l,a,gen_random_uuid(),'buy',-60,60);
  raise exception 'otra división';
 exception when no_data_found then null;end;
 begin
  perform public.fantasy_action(l,a,gen_random_uuid(),'buy',pid,59);
  raise exception 'precio incorrecto';
 exception when raise_exception then if sqlerrm<>'price changed' then raise; end if;end;
 if public.fantasy_action(l,a,gen_random_uuid(),'buy',pid,60)<>1445 then raise exception 'compra'; end if;
 if public.fantasy_action(l,a,gen_random_uuid(),'boost',pid,10)<>1435 then raise exception 'protección'; end if;
 if (select extra10 from public.fantasy_roster where league=l and player=pid)<>20 then raise exception 'factor dos'; end if;
 update public.fantasy_members set cash10=79 where league=l and actor=b;
 begin
  perform public.fantasy_action(l,b,gen_random_uuid(),'clause',pid,80,a);
  raise exception 'saldo insuficiente';
 exception when raise_exception then if sqlerrm<>'insufficient funds' then raise; end if;end;
 if (select cash10 from public.fantasy_members where league=l and actor=a)<>1435 then raise exception 'abono indebido'; end if;
 update public.fantasy_members set cash10=1500 where league=l and actor=b;
 if public.fantasy_action(l,b,gen_random_uuid(),'clause',pid,80,a)<>1420 then raise exception 'cláusula'; end if;
 if (select cash10 from public.fantasy_members where league=l and actor=a)<>1515 then raise exception 'vendedor'; end if;
 insert into public.fantasy_roster(league,actor,player)
  select l,a,id from public.players where team_id=-1 and id not in (pid,pid2) limit 25;
 begin
  perform public.fantasy_action(l,a,gen_random_uuid(),'buy',pid2,60);
  raise exception 'ficha 26';
 exception when raise_exception then if sqlerrm<>'roster full' then raise; end if;end;
 update public.fantasy_ledger set day=day0-1;
 perform public.recompute_prices();perform public.recompute_prices();
 -- Precio = valor por rendimiento (fórmula original) + 0,1 M por el voto neto de compra.
 select (round(least(15,greatest(3,5.5+0.6*coalesce(avg(points) filter (where minutes>0),0)+0.03*sum(points)))*2)*5)::int+1 into pid2
  from public.player_stats where player_id=pid;
 if (select (price*10)::int from public.players where id=pid)<>pid2 then raise exception 'cotización';end if;
 if public.fantasy_action(l,b,gen_random_uuid(),'sell',pid,pid2)<>1420+pid2 then raise exception 'venta'; end if;
 update public.fantasy_market set day=day0-1;
 perform public.rotate_market(l);
 if exists(select from public.fantasy_market where day=day0 and player=any(ids)) then raise exception 'repetición';end if;
end $$;
rollback;
