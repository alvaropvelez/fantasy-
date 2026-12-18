import {timingSafeEqual} from 'node:crypto';
const secret='test'.repeat(10);
const authorized=()=>({method:'POST',headers:new Headers({'X-Sync-Secret':secret})});
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {runInNewContext} from 'node:vm';
import {points,hasMatchData,POSMAP,matchRoles,cleanWindows,media} from '../supabase/functions/sync/football.ts';

test('goles, asistencias y porterías a cero por posición',()=>{
  const stats={minutes:60,goals:1,assists:1};
  assert.equal(points('POR',stats,0),26);
  assert.equal(points('DEF',stats,0),17);
  assert.equal(points('MED',stats,0),12);
  assert.equal(points('DEL',stats,0),10);
});

test('minutos, goles encajados, paradas, penaltis y tarjetas',()=>{
  assert.equal(points('DEF',{minutes:0,red:1},2),0);
  assert.equal(points('DEF',{minutes:59},0),1);
  assert.equal(points('MED',{minutes:60},2),2);
  assert.equal(points('DEF',{minutes:90},5),0);
  assert.equal(points('POR',{minutes:90,saves:8,pen_saved:1},2),8);
  assert.equal(points('DEL',{minutes:10,pen_missed:1,red:1,yellow:1},1),-5);
});

function side(id,minutes=90){
  return {team:{id},players:[{player:{id:1000+id},statistics:[{games:{minutes,position:'M'}}]}]};
}
test('falta de minutos, de un equipo o de la respuesta completa',()=>{
  assert.equal(hasMatchData([],1,2),false);
  assert.equal(hasMatchData([side(1)],1,2),false);
  assert.equal(hasMatchData([side(1),side(2,0)],1,2),false);
  assert.equal(hasMatchData([side(1),side(3)],1,2),false);
  assert.equal(hasMatchData([side(2),side(1)],1,2),true);
});

// Ejecuta el manejador real con dobles de PostgREST y API-Football, sin credenciales.
function worker(max,fixture=f=>({fixture:{id:f},players:[side(1),side(2)]})){
  const files=new URL('../supabase/functions/sync/index.ts',import.meta.url);
  const ts=readFileSync(files,'utf8').replace(/^import .*$/gm,'');
  const log=[],written=[],processed=[],order=[],pages=[];
  const teams=[140,141].map(league=>({league,updated_at:new Date().toISOString(),logo:'https://media.api-sports.io/football/teams/'+league+'.png'}));
  const games=[1,2,3].map(id=>({id,home_id:1,away_id:2,home_goals:1,away_goals:0}));
  const known=Array.from({length:1001},(_,i)=>({id:i+1,pos:'DEF'}));
  const sb={
    rpc:async name=>{assert.equal(name,'recompute_prices');return {error:null}},
    from(table){
      let data=[];
      return {
        select(fields){
          if(table==='teams'&&fields.includes('league'))data=teams;
          if(table==='fixtures')data=games.filter(f=>!processed.includes(f.id));
          if(table==='sync_log')data=log.slice(-1);
          if(table==='players')data=known;
          return this;
        },
        order(){return this}, or(){return this}, eq(){return this}, in(){return this},
        range(a,b){pages.push(a);data=data.slice(a,b+1);return this},
        limit(n){data=data.slice(0,n);return this},
        then(ok){ok({data,error:null})},
        insert(row){log.push(row);return this},
        upsert(rows){assert.equal(table,'player_stats');written.push(...rows);return this},
        update(value){
          assert.equal(table,'fixtures');assert.equal(value.processed,true);
          return {eq:(_,id)=>{processed.push(id);return {error:null}}};
        }
      };
    }
  };
  let handle;
  const env={SYNC_SECRET:secret,API_FOOTBALL_KEY:'test',MAX_REQUESTS:String(max)};
  const Deno={env:{get:k=>env[k]},serve:fn=>{handle=fn}};
  const fetch=async url=>{
    const f=Number(url.searchParams.get('id'));
    if(f)order.push(f);
    return {ok:true,json:async()=>({response:f>1?[fixture(f)]:[]})};
  };
  runInNewContext(stripTypeScriptTypes(ts),{TextEncoder,timingSafeEqual,createClient:()=>sb,Deno,URL,Response,fetch,points,hasMatchData,POSMAP,matchRoles,cleanWindows,media});
  return {handle,log,processed,written,order,pages};
}

test('el contador se reinicia, se recorren más de 1000 jugadores y se reintentan partidos incompletos',async()=>{
  const w=worker(4);
  assert.equal((await w.handle({method:'GET'})).status,405);
  const first=await (await w.handle(authorized())).json();
  assert.equal(first.ok,true);
  assert.equal(first.requests,4);
  assert.deepEqual(first.pending_stats,[1]);
  assert.deepEqual(w.processed,[2]);
  assert.deepEqual(w.pages,[0,500,1000,1001]);
  assert.equal(w.written[0].pos,'DEF');
  assert.equal(w.written[0].points,6);
  const second=await (await w.handle(authorized())).json();
  assert.equal(second.requests,4);
  assert.deepEqual(w.order,[1,2,3,1]);
  assert.deepEqual(w.processed,[2,3]);
  assert.equal(w.log.length,2);
});

const sub=(elapsed,from,to,extra=0)=>({type:'subst',team:{id:1},time:{elapsed,extra},player:{id:from},assist:{id:to}});
const goal=(elapsed,extra=0)=>({type:'Goal',detail:'Normal Goal',team:{id:2},time:{elapsed,extra}});

test('el acta distingue el titular sustituido, cambios en el descuento y no utilizados',()=>{
  const list=[{team:{id:1},startXI:[{player:{id:8}}],substitutes:[{player:{id:9}},{player:{id:10}}]}];
  const role=matchRoles(1,list,[sub(90,8,9,5)]);
  assert.equal(role(8,{minutes:90,substitute:true}),'starter');
  assert.equal(role(9,{minutes:0}),'sub');
  assert.equal(role(10,{minutes:0}),'unused');
  assert.equal(role(12,{minutes:20}),null);
  assert.equal(role(13,{minutes:20,substitute:true}),'sub');
  assert.equal(role(14,{minutes:20,substitute:false}),'starter');
});

test('un gol solo anula la portería a cero durante la participación del suplente',()=>{
  const enter=sub(45,1,7),exit=sub(80,7,9);
  assert.equal(cleanWindows(1,2,2,[goal(5),enter,exit,goal(85)])(7),true);
  assert.equal(cleanWindows(1,2,1,[exit,goal(60),enter])(7),false);
  assert.equal(cleanWindows(1,2,1,[enter,goal(80),exit])(7),false);
  assert.equal(cleanWindows(1,2,1,[enter,exit,goal(80)])(7),true);
  assert.equal(cleanWindows(1,2,1,[enter,sub(90,7,9,1),goal(90,2)])(7),true);
  const red={type:'Card',detail:'Red Card',team:{id:1},player:{id:7},time:{elapsed:73}};
  assert.equal(cleanWindows(1,2,1,[enter,red,goal(86)])(7),true);
  assert.equal(cleanWindows(1,2,0,[])(7),true);
  assert.equal(cleanWindows(1,2,1,[goal(75)])(7),null);
  assert.equal(cleanWindows(1,2,1,[enter])(7),null);
  assert.equal(cleanWindows(1,2,1,[goal(5),enter,{...goal(55),detail:'Missed Penalty'}])(7),true);
});

test('la sincronización guarda entrada, salida y portería a cero aunque el rival marcase antes',async()=>{
  const workerWithEvents=worker(4,f=>{
    const away=side(2,26);
    away.players[0].statistics[0].games.substitute=true;
    return {
      fixture:{id:f},
      players:[side(1),away],
      events:[
        {...goal(7),team:{id:1}},
        {...sub(50,5,1002),team:{id:2}},
        {...sub(76,1002,6),team:{id:2}}
      ]
    };
  });
  const result=await workerWithEvents.handle(authorized());
  assert.equal(result.status,200);
  const away=workerWithEvents.written.find(p=>p.player_id===1002);
  assert.equal(away.appearance,'sub');
  assert.equal(away.minutes,26);
  assert.equal(away.bench_clean,true);
  assert.equal(away.points,1);
});

test('la sincronización rechaza a quien no tiene el secreto, antes de consumir cuota',async()=>{
  const w=worker(4);
  for(const key of ['', 'x'.repeat(secret.length)]){
    const res=await w.handle({method:'POST',headers:new Headers({'X-Sync-Secret':key})});
    assert.equal(res.status,403);
  }
  assert.equal(w.log.length,0);
  assert.equal(w.order.length,0);
});

test('solo se guardan enlaces de imágenes de API-Football',()=>{
  assert.equal(media('https://media.api-sports.io/football/teams/541.png'),'https://media.api-sports.io/football/teams/541.png');
  assert.equal(media('https://media-4.api-sports.io/football/players/278.png'),'https://media-4.api-sports.io/football/players/278.png');
  for(const bad of ['http://media.api-sports.io/football/teams/1.png','https://media.api-sports.io.evil.com/x.png',
    'https://evil.com/football/teams/1.png','https://media.api-sports.io/a.png"onerror="x','javascript:alert(1)','',null,undefined,42])
    assert.equal(media(bad),null,String(bad));
});
