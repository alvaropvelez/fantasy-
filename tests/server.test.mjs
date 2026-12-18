import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';

// Modo servidor de web/index.html con un Supabase simulado en memoria.
// Comprueba que la web solo envía la plantilla deseada y que el saldo lo decide el servidor.
const page = readFileSync(new URL('../web/index.html', import.meta.url), 'utf8');
const script = page.split('<script>')[1].split('</script>')[0];

const CLUBS = ['Barcelona','Real Madrid','Sevilla','Valencia','Getafe','Osasuna'];
const ME = '00000000-0000-0000-0000-00000000000a';
function snapshot(over = {}) {
  const market = {}; let id = 100;
  const xi = [], reserves = [];
  for (const [c, club] of CLUBS.entries()) {
    const players = [];
    for (const pos of ['POR','DEF','DEF','MED','MED','DEL']) players.push([++id, club + ' ' + id, pos, 5, 0]);
    market['t' + c] = { team: club, league: 140, players, history: {}, demand: {} };
  }
  // Intercalar clubes para no superar tres titulares por club.
  const all = [0,1,2,3,4,5].flatMap(k => Object.values(market).map(m => m.players[k]));
  const pick = (pos, n, used) => all.filter(p => p[2] === pos && !used.has(p[0])).slice(0, n).map(p => { used.add(p[0]); return 'af' + p[0]; });
  const used = new Set();
  // 4-4-2 repartido entre clubes (máximo 3 por club)
  xi.push(...pick('DEF', 4, used), ...pick('MED', 4, used));
  const tail = (pos, n) => all.filter(p => p[2] === pos && !used.has(p[0])).slice(-n).map(p => { used.add(p[0]); return 'af' + p[0]; });
  xi.unshift(...tail('POR', 1)); xi.push(...tail('DEL', 2));
  reserves.push(...pick('DEF', 2, used), ...pick('MED', 2, used));
  const offer = all.find(p => !used.has(p[0]) && p[2] === 'MED');
  return {
    me: ME, role: 'owner', version: 3, players: {}, market,
    teams: { [ME]: { name: 'Mi equipo', form: '442', cash10: 1500, coach: '', players: xi, bench: [], reserves, protection: {}, reward: '' } },
    points: {}, profiles: { [ME]: { name: 'Ana' } },
    config: { main: { name: 'Amigos', division: 1, seasonStart: '2026-08-01', budget: 150, jornada: 1, coaches: [], offersDay: '2026-12-16', offers: ['af' + offer[0]], transfers: [], fixtures: [], world: [] } },
    ...over
  };
}

function setup(snap) {
  const calls = [];
  const storage = new Map([['once.server.league', 'L1']]);
  const elements = new Map();
  const element = key => {
    if (!elements.has(key)) elements.set(key, {
      value: '', hidden: false, textContent: '', options: [], classList: { toggle() {} }, setAttribute() {},
      insertAdjacentHTML() {}, showModal() { this.open = true; }, close() { this.open = false; },
      set innerHTML(v) { this.html = v; }, get innerHTML() { return this.html ?? ''; }, querySelectorAll: () => []
    });
    return elements.get(key);
  };
  element('#fsort').value = 'pts';
  const supabase = {
    createClient: () => ({
      auth: { getSession: async () => ({ data: { session: { user: { id: ME } } } }), signOut: async () => ({}) },
      rpc: async (name, args) => {
        calls.push([name, structuredClone(args)]);
        if (name === 'league_snapshot') return { data: structuredClone(snap) };
        if (name === 'league_save') return { data: { version: snap.version + 1, cash10: 1490 } };
        if (name === 'league_play') return { data: { version: snap.version + 1, cash10: 1505 } };
        if (name === 'league_cup_draw') return { data: { start: args.p_start, ordered: [ME] } };
        return { data: null, error: { message: 'inesperado ' + name } };
      }
    })
  };
  const context = {
    window: { supabase, scrollTo() {} },
    location: { pathname: '/fantasy-/web/', hostname: 'alvaropvelez.github.io', search: '', origin: 'https://alvaropvelez.github.io', reload() {} },
    history: { replaceState() {} },
    document: { querySelector: element, querySelectorAll: () => [], body: element('body'), head: { appendChild() {} }, addEventListener() {}, createElement: () => element('new') },
    localStorage: { getItem: k => storage.get(k) ?? null, setItem: (k, v) => storage.set(k, v), removeItem: k => storage.delete(k), get length() { return storage.size; }, key: i => [...storage.keys()][i] },
    crypto: { randomUUID: () => 'req-' + calls.length },
    setTimeout() {}, clearTimeout() {}, structuredClone, URLSearchParams, Promise
  };
  runInNewContext(script.replace(/start\(\);\s*}\s*$/, `
    globalThis.app = { save, edit, executeOp, actions, shirt, clubBadge, clubMini,
      get state() { return {P,T,C,draft,ready,failed,admin,uid,server,db}; }, started: start() };
  }`), context);
  return { app: context.app, calls };
}

test('el modo servidor abre la liga guardada con la sesión y sin datos de ejemplo', async () => {
  const snap = snapshot();
  const { app, calls } = setup(snap);
  await app.started;
  await new Promise(r => setImmediate(r));
  const s = app.state;
  assert.equal(s.server, true);
  assert.equal(s.uid, ME);
  assert.equal(s.admin, true);
  assert.equal(s.ready, true, 'la app debe quedar lista');
  assert.equal(s.T[ME].players.length, 11);
  assert.ok(Object.keys(s.P).every(id => /^af\d+$/.test(id)), 'solo jugadores reales');
  assert.deepEqual(calls.map(c => c[0]), ['league_snapshot']);
  assert.equal(calls[0][1].lid, 'L1');
});

test('guardar envía la plantilla con la versión y el saldo lo fija el servidor', async () => {
  const snap = snapshot();
  const { app, calls } = setup(snap);
  await app.started;
  await new Promise(r => setImmediate(r));
  const offer = snap.config.main.offers[0];
  const s = app.state;
  app.edit({ ...s.draft, reserves: [...s.draft.reserves, offer], cash10: s.draft.cash10 - 50 });
  await app.save();
  const call = calls.find(c => c[0] === 'league_save');
  assert.ok(call, 'debe llamar a league_save');
  assert.equal(call[1].base_version, 3);
  assert.ok(call[1].team.reserves.includes(offer));
  assert.equal(app.state.T[ME].cash10, 1490, 'saldo del servidor, no del navegador');
});

test('el premio diario pasa por league_play sin importe ni jugador', async () => {
  const snap = snapshot();
  const { app, calls } = setup(snap);
  await app.started;
  await new Promise(r => setImmediate(r));
  await app.executeOp({ kind: 'reward' });
  const call = calls.find(c => c[0] === 'league_play');
  assert.ok(call);
  assert.equal(call[1].kind, 'reward');
  assert.equal(call[1].pid, null);
  assert.equal(call[1].expected10, null);
});

test('el sorteo de copa solo envía la jornada de inicio; el orden lo decide el servidor', async () => {
  const snap = snapshot();
  const { app, calls } = setup(snap);
  await app.started;
  await new Promise(r => setImmediate(r));
  await app.state.db.doc('config/main').set({ ...app.state.C, copa: { start: 7, ordered: ['manipulado'] } });
  const call = calls.find(c => c[0] === 'league_cup_draw');
  assert.ok(call);
  assert.deepEqual(Object.keys(call[1]).sort(), ['lid', 'p_start']);
  assert.equal(call[1].p_start, 7);
});

test('fotos y escudos de API-Football; cualquier otro enlace se ignora', async () => {
  const snap = snapshot();
  const [barca, madrid] = [snap.market.t0, snap.market.t1];
  barca.logo = 'https://media.api-sports.io/football/teams/529.png';
  barca.players[0][5] = 'https://media.api-sports.io/football/players/' + barca.players[0][0] + '.png';
  madrid.logo = 'https://evil.example/logo.png';
  madrid.players[0][5] = 'javascript:alert(1)';
  const { app } = setup(snap);
  await app.started;
  await new Promise(r => setImmediate(r));
  const { P } = app.state;
  const face = app.shirt(P['af' + barca.players[0][0]]);
  assert.match(face, /^<img class="kit face" src="https:\/\/media\.api-sports\.io\/football\/players\/\d+\.png"/);
  assert.match(face, /data-team="Barcelona"/);
  assert.match(app.clubBadge('Barcelona'), /<img class="crest" src="https:\/\/media\.api-sports\.io\/football\/teams\/529\.png"/);
  assert.match(app.clubMini('Barcelona'), /<img class="mini"/);
  // Enlaces ajenos: camiseta y escudo genérico, nunca la URL.
  assert.equal(P['af' + madrid.players[0][0]].photo, undefined);
  assert.match(app.shirt(P['af' + madrid.players[0][0]]), /^<svg/);
  assert.match(app.clubBadge('Real Madrid'), /^<svg class="crest"/);
  assert.equal(app.clubMini('Real Madrid'), '');
  assert.doesNotMatch(app.shirt(P['af' + madrid.players[1][0]]) + app.clubBadge('Real Madrid'), /evil|javascript/);
});
