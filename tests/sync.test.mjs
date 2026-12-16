import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {stripTypeScriptTypes} from 'node:module';
import {runInNewContext} from 'node:vm';
import {points,hasMatchData,POSMAP} from '../supabase/functions/sync/football.ts';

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
function worker(max){
  const files=new URL('../supabase/functions/sync/index.ts',import.meta.url);
  const ts=readFileSync(files,'utf8').replace(/^import .*$/gm,'');
  const log=[],written=[],processed=[],order=[],pages=[];
  const teams=[140,141].map(league=>({league,updated_at:new Date().toISOString()}));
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
  const env={API_FOOTBALL_KEY:'test',MAX_REQUESTS:String(max)};
  const Deno={env:{get:k=>env[k]},serve:fn=>{handle=fn}};
  const fetch=async url=>{
    const f=Number(url.searchParams.get('fixture'));
    if(f)order.push(f);
    return {ok:true,json:async()=>({response:f>1?[side(1),side(2)]:[]})};
  };
  runInNewContext(stripTypeScriptTypes(ts),{createClient:()=>sb,Deno,URL,Response,fetch,points,hasMatchData,POSMAP});
  return {handle,log,processed,written,order,pages};
}

test('el contador se reinicia, se recorren más de 1000 jugadores y se reintentan partidos incompletos',async()=>{
  const w=worker(4);
  assert.equal((await w.handle({method:'GET'})).status,405);
  const first=await (await w.handle({method:'POST'})).json();
  assert.equal(first.ok,true);
  assert.equal(first.requests,4);
  assert.deepEqual(first.pending_stats,[1]);
  assert.deepEqual(w.processed,[2]);
  assert.deepEqual(w.pages,[0,500,1000,1001]);
  assert.equal(w.written[0].pos,'DEF');
  assert.equal(w.written[0].points,6);
  const second=await (await w.handle({method:'POST'})).json();
  assert.equal(second.requests,4);
  assert.deepEqual(w.order,[1,2,3,1]);
  assert.deepEqual(w.processed,[2,3]);
  assert.equal(w.log.length,2);
});
