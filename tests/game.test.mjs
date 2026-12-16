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
      snapshot, problem, ranking, linePts, free, render, openMarket, changeForm,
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

test('costes en décimas, bajas, duplicados y límite de tres por club', () => {
  const a=setup(), {draft,P,C}=a.state, ids=draft.players;
  C.budget=94;
  assert.equal(a.free(ids),0);
  assert.equal(a.problem(ids),'');
  P.d1.price=5.1;
  assert.match(a.problem(ids),/0,1 M/);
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
    a.edit({...draft,players:kept,form});
    a.actions.suggest();
    a.actions.confirm();
    const ids=a.state.draft.players;
    assert.equal(a.problem(ids),'');
    assert.ok(kept.every(id=>ids.includes(id)));
    assert.equal(a.bestForm(ids,form),form);
    assert.deepEqual([...a.state.T.local.players],original);
  }
  a.state.C.budget=10;
  a.edit({...draft,players:[],form:'433'});
  a.actions.suggest();
  assert.equal(a.state.draft.players.length,0);
  assert.match(a.element('#toast').textContent,/No se encontró/);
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
