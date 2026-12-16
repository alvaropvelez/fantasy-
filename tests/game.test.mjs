import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

// El artifact debe poder copiarse como un único HTML. Se comprueba su código real
// en memoria con la misma interfaz de documentos y sin conectar la liga.
const page = readFileSync(new URL('../web/index.html', import.meta.url), 'utf8');
const script = page.split('<script>')[1].split('</script>')[0];

function setup({storage = new Map(), claude} = {}) {
  const elements = new Map();
  const element = key => {
    if (!elements.has(key)) {
      const field = {
        value: '', hidden: false, checked: false, textContent: '', options: [],
        classList: { toggle() {} }, setAttribute() {}, insertAdjacentHTML() {},
        showModal() { this.open = true; }, close() { this.open = false; },
        set innerHTML(content) {
          this.html = content;
          if (!String(content).includes('<option')) return;
          this.options = [...content.matchAll(/<option(?: value="([^"]*)")?[^>]*>([^<]*)/g)];
          this.value = this.options[0]?.[1] ?? this.options[0]?.[2] ?? '';
        },
        get innerHTML() { return this.html ?? ''; }
      };
      elements.set(key, field);
    }
    return elements.get(key);
  };
  element('#fsort').value = 'pts';
  const context = {
    window: {claude, scrollTo() {}}, location: {pathname: '/test'},
    document: {
      querySelector: element, querySelectorAll: () => [], body: element('body'),
      addEventListener() {}
    },
    localStorage: {
      getItem: key => storage.get(key), setItem: (key,v) => storage.set(key,v),
      removeItem: key => storage.delete(key)
    },
    setTimeout() {}, clearTimeout() {}, structuredClone
  };
  runInNewContext(script.replace(/start\(\);\s*}\s*$/, `
    globalThis.app = {
      element: $, actions, choose: deal, navigate, edit, save, sample, formations, slots,
      snapshot, problem, ranking, linePts, cash, render, openMarket, changeForm,
      benchGame, benchResult, benchPts, roster, initialSquad, nextSquad, move, putOnBench, squadProblem,
      toggleFavorite, change, updateQuotes, restore, dirty, bestForm, possible, inspect,
      get state() { return {P,T,J,C,draft,db,ready,failed,conflict,admin,uid,favorites}; },
      started: start()
    };
  }`),context);
  return context.app;
}

test('la demo arranca y presenta el once, los rivales y todas las secciones', async () => {
  const a = setup();
  await a.started;
  assert.equal(a.state.ready, true);
  assert.equal(a.state.failed, false);
  assert.equal(a.state.admin, true);
  assert.equal((a.element('#pitch').innerHTML.match(/data-player=/g)||[]).length,11);
  for (const t of Object.values(a.state.T)) assert.equal(a.problem(t.players),'',t.name);
  for (const v of ['market','table','rounds','admin','team']) a.navigate(v);
  assert.match(a.element('#mini').innerHTML,/Racing Norte/);
  assert.match(a.element('#breakdown').innerHTML,/Automático/);
});

test('siete formaciones completas y ningún once fuera de los límites', () => {
  const {state:{P},problem,formations,slots}=setup();
  const pos=['POR','DEF','MED','DEL'];
  const make=(q,n)=>Array.from({length:n},(_,i)=>{
    const id=q+i;
    P[id]={name:id,team:id,pos:q,price:5};
    return id;
  });
  assert.equal(new Set(formations).size,7);
  for (const f of formations) {
    const ids=slots(f).flatMap((n,i)=>make(pos[i],n));
    assert.equal(ids.length,11);
    assert.equal(problem(ids),'');
    assert.match(problem(ids.slice(1)),/Falta/);
  }
  assert.match(problem([...make('POR',2),...make('DEF',3),...make('MED',3),...make('DEL',3)]),/posiciones/);
  assert.match(problem([...make('POR',1),...make('DEF',6)],false),/posiciones/);
});

test('los precios no reducen el saldo inicial, bajas, duplicados y límite de tres por club', () => {
  const a=setup(), {draft,P}=a.state, ids=draft.players;
  assert.equal(a.cash(draft),150);
  assert.equal(a.squadProblem(draft),'');
  P.d1.price=5.1;
  assert.equal(a.cash(draft),150);
  assert.match(a.squadProblem({...draft,cash10:-1}),/saldo/);
  P.d1.team='Barcelona';
  assert.match(a.problem(ids),/Máximo 3/);
  assert.match(a.problem(['d1','d1'],false),/repetidos/);
  assert.match(a.problem(['ausente'],false),/fuera/);
});

test('cancelar un cambio mantiene el titular, los borradores sobreviven a la recarga', async () => {
  const storage=new Map();
  const a=setup({storage});
  a.openMarket('DEL','d9');
  a.choose('d11');
  assert.match(a.element('#preview').innerHTML,/Saldo después/);
  a.actions.dismiss();
  assert.ok(a.state.draft.players.includes('d9'));
  a.choose('d11');
  a.element('#out').value='d9';
  a.actions.confirm();
  assert.ok(a.state.draft.players.includes('d11'));
  assert.ok(a.state.T.local.players.includes('d9'));
  a.actions.undo();
  assert.equal(a.dirty(),false);
  a.edit({...a.state.draft,name:'Santander'});
  a.toggleFavorite('d11');
  const b=setup({storage});
  assert.equal(b.state.draft.name,'Santander');
  assert.ok(b.state.favorites.has('d11'));
  assert.equal(b.dirty(),true);
  await b.save();
  assert.equal(b.state.T.local.name,'Santander');
  const c=setup({storage});
  assert.equal(c.dirty(),false);
  assert.equal(c.state.draft.name,'Santander');
});

test('no se publica un borrador incompleto ni se pierde al fallar la escritura', async () => {
  const a=setup(), {draft,db}=a.state;
  a.edit({...draft,players:draft.players.slice(1)});
  await a.save();
  assert.equal(a.state.T.local.players.length,11);
  a.actions.undo();
  a.edit({...draft,name:'Cambio'});
  db.doc=()=>({set:async()=>{throw Error('offline')}});
  await a.save();
  assert.ok(a.dirty());
  assert.equal(a.state.draft.name,'Cambio');
  assert.equal(a.element('#tsave').disabled,false);
});

test('el filtro recorre más de 150 resultados y la búsqueda ignora tildes', () => {
  const a=setup();
  for(let i=0;i<180;i++) a.state.P['more'+i]={name:'Álvaro '+i,team:'Racing',pos:'DEF',price:5};
  a.navigate('market');
  a.element('#fq').value='alvaro';
  a.element('#fq').oninput();
  assert.match(a.element('#mcount').textContent,/180/);
  for(let i=0;i<4;i++)a.actions.more();
  assert.equal((a.element('#mlist').innerHTML.match(/data-player=/g)||[]).length,180);
  assert.equal(a.element('#more').hidden,true);
  a.element('#fprice').value='4.9';
  a.element('#fprice').oninput();
  assert.equal(a.element('#mcount').textContent,'0 jugadores');
});

test('un cierre conserva los onces y las fichas, y excluye inválidos sin alterar jornadas previas', () => {
  const a=setup(), {P,T,J}=a.state;
  T.a.players=['d1'];
  const prior=a.linePts(J.j1,'a');
  const j=a.snapshot(4,'2026-12-10T00:00:00.000Z');
  assert.equal(j.lineups.a.length,0);
  assert.match(j.excluded.a,/Faltan/);
  assert.ok(prior>0);
  assert.equal(a.linePts(J.j1,'a'),prior);
  const old=P.d0.name;
  T.local.players=[];
  delete P.d0;
  assert.equal(j.cards.d0.name,old);
  assert.equal(j.lineups.local.length,11);
  j.apts={d0:5,d9:-1};
  assert.equal(a.linePts(j,'local'),4);
  j.pts.d0=0;
  assert.equal(a.linePts(j,'local'),-1);
  delete j.pts.d0;
  assert.equal(a.linePts(j,'local'),4);
});

test('empates, desglose de otro equipo y distinción entre cero y datos pendientes', () => {
  const a=setup(), {J,T}=a.state;
  const j=a.snapshot(4,'2026-12-10T00:00:00.000Z');
  J.j4=j;
  assert.ok(a.ranking(j).every(r=>r.rank===1));
  j.apts={d14:0};
  j.pts={d9:7};
  a.inspect('a');
  assert.equal(a.element('#manager').value,'a');
  assert.match(a.element('#breakdown').innerHTML,/Manual/);
  assert.match(a.element('#breakdown').innerHTML,/Automático/);
  assert.match(a.element('#breakdown').innerHTML,/Sin datos/);
  assert.equal(a.ranking(j).length,Object.keys(T).length);
});

test('segundo intento de cierre conserva la foto y los puntos si el avance falló', async () => {
  const a=setup(), {J,db}=a.state;
  a.navigate('admin');
  const doc=db.doc;
  db.doc=k=>k==='config/main'?{set:async()=>{throw Error('offline')}}:doc(k);
  a.element('#jclose').onclick();
  a.actions.confirm();
  await new Promise(resolve=>setImmediate(resolve));
  const first=a.state.J.j4;
  assert.ok(first.closedAt);
  assert.equal(a.state.C.jornada,4);
  first.apts={d1:3};
  db.doc=doc;
  a.element('#jclose').onclick();
  a.actions.confirm();
  await new Promise(resolve=>setImmediate(resolve));
  assert.equal(a.state.J.j4,first);
  assert.equal(a.state.J.j4.apts.d1,3);
  assert.equal(a.state.C.jornada,5);
});

test('la fuente de Claude no se mezcla con la demo y detecta otra sesión',async()=>{
  const watchers={};
  const db={
    collection:k=>({onSnapshot(fn){watchers[k]=fn}}),
    doc:()=>({onSnapshot(fn){watchers.config=fn}})
  };
  const user={id:async()=>'real',canEdit:async()=>false,isOwner:async()=>false};
  const a=setup({claude:{use:async key=>key==='user'?user:db}});
  await a.started;
  const docs=(key,values)=>watchers[key]({docs:Object.entries(values).map(([id,v])=>({id,data:()=>v}))});
  docs('teams',{real:{name:'Real',players:[]}});
  docs('players',{});
  docs('points',{});
  watchers.config({exists:true,data:()=>({jornada:9,budget:100})});
  assert.equal(a.state.ready,false);
  docs('market',{t1:{league:141,team:'Cádiz',players:[[123,'A. Pérez','DEF',5,9]]}});
  assert.equal(a.state.ready,true);
  assert.equal(a.state.admin,false);
  assert.deepEqual(Object.keys(a.state.P),['af123']);
  assert.equal(a.state.P.af123.division,2);
  a.edit({...a.state.draft,name:'Borrador'});
  docs('teams',{real:{name:'Otra sesión',players:[]}});
  assert.ok(a.state.conflict);
  assert.equal(a.state.draft.name,'Borrador');
  a.actions.remote();
  assert.equal(a.state.draft.name,'Otra sesión');
  assert.equal(a.state.conflict,false);
});

test('completar el once mantiene las elecciones y solo edita el borrador', () => {
  const a=setup(), {draft}=a.state;
  const original=[...a.state.T.local.players];
  const kept=['d9','d1','d3'];
  for (const form of a.formations) {
    a.edit({...draft,players:kept,form,reserves:Object.keys(a.state.P).filter(id=>!kept.includes(id)),bench:[]});
    a.actions.suggest();
    a.actions.confirm();
    const ids=a.state.draft.players;
    assert.equal(a.problem(ids),'');
    assert.ok(kept.every(id=>ids.includes(id)));
    assert.equal(a.bestForm(ids,form),form);
    assert.deepEqual([...a.state.T.local.players],original);
  }
  a.edit({...draft,players:[],bench:[],reserves:[],form:'433'});
  a.actions.suggest();
  assert.equal(a.state.draft.players.length,0);
  assert.match(a.element('#toast').textContent,/Faltan opciones/);
});

test('la cotización solo compara con un día anterior observado',()=>{
  const storage=new Map();
  const a=setup({storage});
  assert.equal(a.change('d9'),null);
  storage.set('once.v1.demo.prefs.quotes',JSON.stringify({d9:{day:'01/01/2020',price:14}}));
  const b=setup({storage});
  assert.equal(b.change('d9'),0.5);
  b.state.P.d9.price=13;
  b.updateQuotes();
  assert.equal(b.change('d9'),-1);
});

test('un precio nuevo obliga a revisar el cambio antes de aplicarlo',()=>{
  const a=setup(),before=[...a.state.draft.players];
  a.openMarket('DEL','d9');
  a.choose('d11');
  a.element('#out').value='d9';
  a.state.P.d11.price+=0.5;
  a.actions.confirm();
  assert.deepEqual([...a.state.draft.players],before);
  assert.match(a.element('#toast').textContent,/mercado ha cambiado/);
});

test('la demo avisa si solo puede funcionar en memoria',async()=>{
  const storage={get(){return null},set(){throw Error('Storage disabled')}};
  const a=setup({storage});
  a.edit({...a.state.draft,name:'Temporal'});
  await a.save();
  assert.equal(a.state.T.local.name,'Temporal');
  assert.match(a.element('#status').textContent,/Demo temporal/);
});

test('un nuevo mánager recibe 18 jugadores distintos, un once válido y 150 M adicionales una sola vez',()=>{
  const a=setup(), {P}=a.state;
  const empty={name:'Norte',players:[]};
  const t=a.initialSquad(empty,'manager1',P);
  assert.equal(a.roster(t).length,18);
  assert.equal(new Set(a.roster(t)).size,18);
  assert.equal(t.players.length,11);
  assert.equal(t.bench.length,4);
  assert.equal(t.reserves.length,3);
  assert.equal(a.squadProblem(t),'');
  assert.equal(a.cash(t),150);
  assert.deepEqual(t,a.initialSquad(empty,'manager1',P));
  assert.equal(a.initialSquad(empty,'manager1',{}),null);
  const old=a.initialSquad({name:'Equipo',players:t.players},'another',P);
  assert.deepEqual(old.players,t.players);
  const spent={...t,cash10:12,reserves:[]};
  assert.equal(a.initialSquad(spent,'manager1',P),spent);
  assert.equal(a.cash(spent),1.2);
});

test('cuatro plazas opcionales de cualquier posición sin duplicar ni sumar reservas',()=>{
  const a=setup(), {T}=a.state;
  const t=T.local;
  t.reserves=[];
  t.bench=[];
  assert.equal(a.squadProblem(t),'');
  t.bench=['d11','d13','d16','d18'];
  t.reserves=['d19'];
  assert.equal(a.squadProblem(t),'');
  const j=a.snapshot(4,null);
  j.benchStats=Object.fromEntries([...t.bench,...t.reserves].map(id=>[id,[{role:'sub',minutes:1,goals:0,assists:0,clean:true}]]));
  assert.equal(a.linePts(j,'local'),8);
  t.bench.pop();
  assert.equal(j.benches.local.length,4);
  assert.equal(a.linePts(j,'local'),8);
  assert.match(a.squadProblem({...t,bench:[...t.bench,'d18','d22']}),/4/);
  assert.match(a.squadProblem({...t,bench:['d9']}),/dos plazas/);
  assert.match(a.squadProblem({...t,bench:['d19']}),/dos plazas/);
});

test('goles, asistencias y bonus del banquillo por posición y sin penalizaciones del once',()=>{
  const a=setup();
  for(const [pos,g,a1,c] of [['POR',10,8,5],['DEF',8,6,4],['MED',7,5,2],['DEL',6,4,1]]){
    const game={role:'sub',minutes:21,goals:2,assists:3,clean:true};
    assert.equal(a.benchGame(pos,game).points,2+2*g+3*a1+c);
    assert.equal(a.benchGame(pos,{...game,minutes:20}).points,2+2*g+3*a1);
    assert.equal(a.benchGame(pos,{...game,clean:false}).points,2+2*g+3*a1);
    assert.equal(a.benchGame(pos,{...game,minutes:0,goals:0,assists:0}).points,2);
    for(const role of ['starter','unused']){
      const r=a.benchGame(pos,{...game,role});
      assert.equal(r.points,0);
      assert.ok(!r.pending);
    }
    assert.ok(a.benchGame(pos,{...game,role:null}).pending);
    assert.ok(a.benchGame(pos,{...game,clean:null}).pending);
    assert.equal(a.benchGame(pos,{...game,clean:null}).points,2+2*g+3*a1);
  }
});

test('mismo jugador, dos partidos y dos mánager con distinto rol fantasy',()=>{
  const a=setup(), {P,T}=a.state;
  T.local.bench=['d14'];
  const j=a.snapshot(4,null);
  j.pts={d14:33};
  j.benchStats={d14:[
    {role:'starter',minutes:90,goals:3,assists:1,clean:true},
    {role:'sub',minutes:21,goals:1,assists:1,clean:true}
  ]};
  P.d14.pos='DEL';
  assert.equal(a.linePts(j,'local'),25);
  assert.equal(a.linePts(j,'a'),33);
  assert.equal(a.linePts({lineups:j.lineups,pts:j.pts},'local'),0);
  assert.equal(a.linePts({lineups:j.lineups,pts:j.pts},'a'),33);
  assert.equal(a.benchResult(j,'d14').results.length,2);
});

test('saldo, cambios internos, fichajes, persistencia y un cierre protegen el mismo banquillo',async()=>{
  const storage=new Map();
  const a=setup({storage});
  a.move('d24','reserves');
  assert.equal(a.state.draft.bench.length,3);
  a.move('d25','bench');
  assert.equal(a.cash(a.state.draft),150);
  assert.equal(a.state.draft.bench.length,4);
  a.openMarket('','d23','bench');
  a.choose('d11');
  a.actions.confirm();
  assert.equal(a.cash(a.state.draft),138.5);
  assert.equal(a.roster(a.state.draft).length,19);
  assert.ok(a.state.draft.reserves.includes('d23'));
  assert.ok(a.state.draft.bench.includes('d11'));
  assert.ok(!a.snapshot(4,null).benches.local.includes('d11'));
  const b=setup({storage});
  assert.equal(b.cash(b.state.draft),138.5);
  assert.ok(b.state.draft.bench.includes('d11'));
  await b.save();
  const c=setup({storage});
  assert.equal(c.cash(c.state.draft),138.5);
  assert.equal(c.dirty(),false);
  assert.ok(c.snapshot(4,null).benches.local.includes('d11'));
  assert.ok(!c.state.J.j3.benches.local.includes('d11'));
  const poor=c.nextSquad({...c.state.draft,cash10:10},'d12','reserves');
  assert.match(c.squadProblem(poor),/saldo/);
});

test('la suma del desglose coincide con el total general y el de cada jornada',()=>{
  const a=setup();
  const j=a.state.J.j3;
  const row=a.ranking(j).find(r=>r.u==='local');
  const xi=j.lineups.local.reduce((n,id)=>n+j.apts[id],0);
  assert.equal(a.benchPts(j,'local'),20);
  assert.equal(row.last,xi+20);
  assert.equal(row.total,Object.values(a.state.J).reduce((n,j)=>n+a.linePts(j,'local'),0));
  a.inspect('local');
  const text=a.element('#breakdown').innerHTML;
  for(const label of ['Fue titular','No entró al campo','Portería a cero +4','Sin bonus','+20 pts'])assert.ok(text.includes(label));
});

test('el acta real prevalece sobre un parte manual y el campo de puntos del once',()=>{
  const a=setup(),j=a.snapshot(4,null),id='d23';
  j.pts[id]=40;
  assert.equal(a.benchResult(j,id).points,0);
  assert.ok(a.benchResult(j,id).pending);
  j.benchManual={[id]:[{role:'sub',minutes:25,goals:0,assists:1,clean:true}]};
  assert.equal(a.benchResult(j,id).points,12);
  j.benchStats={[id]:[{role:'starter',minutes:90,goals:1,assists:0,clean:true}]};
  assert.equal(a.benchResult(j,id).points,0);
  assert.equal(a.linePts(j,'local'),0);
});

test('un suplente y un titular se intercambian sin coste ni jugadores perdidos',()=>{
  const a=setup();
  const old=a.state.draft;
  const next=a.nextSquad(old,'d23','players','d3');
  assert.equal(a.cash(old),a.cash(next));
  assert.deepEqual([...a.roster(next)].sort(),[...a.roster(old)].sort());
  assert.ok(next.bench.includes('d3'));
  assert.ok(next.players.includes('d23'));
  assert.equal(a.squadProblem(next),'');
});
