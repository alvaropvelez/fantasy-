import { timingSafeEqual } from "node:crypto";
import { POSMAP, points, hasMatchData, matchRoles, cleanWindows, media } from "./football.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

// Sincroniza LaLiga (140) y LaLiga Hypermotion (141) desde API-Football.
// Orden: equipos -> calendario -> plantillas caducadas -> estadísticas de partidos terminados -> entrenadores -> precios.
const ENV_KEY = Deno.env.get("API_FOOTBALL_KEY") ?? "";
const SEASON = Number(Deno.env.get("SEASON") ?? 2026);
const configured = Number(Deno.env.get("MAX_REQUESTS") ?? 90);
const MAX = Number.isSafeInteger(configured) && configured >= 0 ? configured : 90;
const LEAGUES = [140, 141];
// Tiempo máximo de una ejecución (el cron espera 140 s). Con el plan gratuito (10 peticiones por
// minuto) caben unas 20 peticiones; lo que falte se hace en la siguiente ejecución.
const budgetMs = Number(Deno.env.get("TIME_BUDGET_MS") ?? 125000);
const TIME_BUDGET = Number.isFinite(budgetMs) && budgetMs > 0 ? budgetMs : 125000;
const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

const NAMES: Record<number, [string, string[]][]> = {
  140: [["Alavés",["alaves"]],["Athletic Club",["athletic"]],["Atlético de Madrid",["atletico"]],["Barcelona",["barcelona"]],["Celta",["celta"]],["Deportivo",["deportivo","coruna"]],["Elche",["elche"]],["Espanyol",["espanyol"]],["Getafe",["getafe"]],["Levante",["levante"]],["Málaga",["malaga"]],["Osasuna",["osasuna"]],["Racing",["racing","santander"]],["Rayo Vallecano",["rayo"]],["Real Betis",["betis"]],["Real Madrid",["real-madrid"]],["Real Sociedad",["sociedad"]],["Sevilla",["sevilla"]],["Valencia",["valencia"]],["Villarreal",["villarreal"]]],
  141: [["Albacete",["albacete"]],["Almería",["almeria"]],["Andorra",["andorra"]],["Burgos",["burgos"]],["Cádiz",["cadiz"]],["Castellón",["castellon"]],["Celta Fortuna",["celta","fortuna"]],["Ceuta",["ceuta"]],["Córdoba",["cordoba"]],["Eibar",["eibar"]],["Eldense",["eldense"]],["Girona",["girona"]],["Granada",["granada"]],["Las Palmas",["palmas"]],["Leganés",["leganes"]],["Mallorca",["mallorca"]],["Real Oviedo",["oviedo"]],["Real Sociedad B",["sociedad"]],["Sabadell",["sabadell"]],["Sporting",["sporting","gijon"]],["Tenerife",["tenerife"]],["Valladolid",["valladolid"]]],
};
const slug = (s: string) => s.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "");
function localName(league: number, api: string) {
  const s = slug(api), words = s.split("-");
  for (const [name, keys] of NAMES[league] ?? []) if (keys.some(k => k.includes("-") ? s.includes(k) : words.includes(k))) return name;
  return api;
}
class Budget extends Error {}
// El plan no da acceso a lo pedido (p. ej. la temporada en curso con el plan gratuito).
class PlanLimit extends Error {}
const sleep = (ms: number) => new Promise(r => setTimeout(r, ms));

const check = (r: { error: any }) => { if (r.error) throw new Error("DB: " + r.error.message); return r; };

Deno.serve(async (request) => {
  if (request.method !== "POST") return new Response(null, { status: 405, headers: { Allow: "POST" } });
  const token = Deno.env.get("SYNC_SECRET") ?? "";
  const header = request.headers.get("X-Sync-Secret") ?? "";
  const enc = new TextEncoder();
  const expected = enc.encode(token), presented = enc.encode(header);
  let allowed = token.length >= 32 && expected.length === presented.length && timingSafeEqual(expected, presented);
  // Sin SYNC_SECRET en Edge, se compara con fantasy_sync_secret de Vault (el mismo que envía el cron).
  if (!allowed && token.length === 0 && header.length >= 32) {
    const { data, error } = await sb.rpc("sync_secret_ok", { presented: header });
    allowed = !error && data === true;
  }
  if (!allowed) return new Response(null, { status: 403 });
  // Clave de Edge o, si no hay, la guardada en Vault (api_football_key).
  let KEY = ENV_KEY;
  if (!KEY) {
    const { data, error } = await sb.rpc("sync_api_key");
    KEY = !error && typeof data === "string" ? data : "";
  }
  // Un mismo worker puede atender varias ejecuciones, incluso simultáneas.
  let used = 0;
  const started = Date.now();
  const calls: number[] = [];
  let perMinute = 10, dayLeft = Infinity;
  // Respeta el límite por minuto de API-Football (cabeceras x-ratelimit-*) sin pasarse del tiempo.
  async function pace() {
    for (;;) {
      const now = Date.now();
      while (calls.length && calls[0] <= now - 60000) calls.shift();
      if (calls.length < perMinute) return;
      const wait = calls[0] + 60500 - now;
      if (now + wait - started > TIME_BUDGET) throw new Budget("time");
      await sleep(wait);
    }
  }
  async function af(path: string, params: Record<string, string | number>, retry = true): Promise<any> {
    if (used >= MAX || dayLeft <= 0) throw new Budget("budget");
    await pace();
    used++;
    calls.push(Date.now());
    const u = new URL("https://v3.football.api-sports.io/" + path);
    for (const [k, v] of Object.entries(params)) u.searchParams.set(k, String(v));
    const r = await fetch(u, { headers: { "x-apisports-key": KEY } });
    const limit = Number(r.headers?.get?.("x-ratelimit-limit"));
    if (Number.isSafeInteger(limit) && limit > 0) perMinute = limit;
    const left = Number(r.headers?.get?.("x-ratelimit-requests-remaining") ?? NaN);
    if (Number.isFinite(left)) dayLeft = left;
    const j = await r.json();
    const raw = j.errors ?? {};
    const errs = Array.isArray(raw) ? raw : Object.values(raw);
    const keys = Array.isArray(raw) ? [] : Object.keys(raw);
    if ((r.status === 429 || keys.includes("rateLimit")) && retry) {
      // Ventana por minuto agotada: llenarla y esperar a que se libere.
      while (calls.length < perMinute) calls.push(Date.now());
      return af(path, params, false);
    }
    if (keys.includes("plan")) throw new PlanLimit(String((raw as any).plan));
    if (keys.includes("requests")) throw new Budget("day");
    if (!r.ok || errs.length) throw new Error("API-Football: " + JSON.stringify(j.errors ?? r.status));
    return j;
  }

  const out: Record<string, unknown> = { season: SEASON };
  try {
    if (!KEY) throw new Error("Falta el secreto API_FOOTBALL_KEY");
    // 1. Equipos (si faltan o cada 7 días)
    const { data: teams } = check(await sb.from("teams").select("id,league,updated_at,logo")) as any;
    const weekAgo = Date.now() - 7 * 864e5;
    if (LEAGUES.some(lg => !teams.some((t: any) => t.league === lg)) ||
        teams.some((t: any) => !t.logo || new Date(t.updated_at).getTime() < weekAgo)) {
      const missing: number[] = [];
      for (const lg of LEAGUES) {
        let j;
        try { j = await af("teams", { league: lg, season: SEASON }); } catch (e) {
          // Sin acceso a la temporada: se siguen usando los clubes cargados (supabase/seed_teams_2026.sql).
          if (!(e instanceof PlanLimit)) throw e;
          out.plan = e.message;
          if (!teams.some((t: any) => t.league === lg)) missing.push(lg);
          continue;
        }
        const rows = j.response.map((x: any) => ({ id: x.team.id, api_name: x.team.name, name: localName(lg, x.team.name), league: lg, logo: media(x.team.logo), updated_at: new Date().toISOString() }));
        check(await sb.from("teams").upsert(rows));
        out["teams_" + lg] = rows.length;
      }
      if (missing.length) out.missing_teams = missing;
      if (missing.length === LEAGUES.length) throw new Error("Sin clubes cargados: " + out.plan);
    }
    // 2. Calendario completo de las dos ligas
    let fx = 0;
    for (const lg of LEAGUES) {
      let j;
      try { j = await af("fixtures", { league: lg, season: SEASON }); } catch (e) {
        if (e instanceof PlanLimit) { out.plan = e.message; continue; } // plan gratuito: sin calendario
        throw e;
      }
      const rows = j.response.map((x: any) => ({ id: x.fixture.id, league: lg, round: x.league.round, kickoff: x.fixture.date, status: x.fixture.status.short, home_id: x.teams.home.id, away_id: x.teams.away.id, home_goals: x.goals.home, away_goals: x.goals.away, updated_at: new Date().toISOString() }));
      for (let i = 0; i < rows.length; i += 200) check(await sb.from("fixtures").upsert(rows.slice(i, i + 200)));
      fx += rows.length;
    }
    out.fixtures = fx;
    // 3. Plantillas sin sincronizar en 7 días
    const { data: stale } = check(await sb.from("teams").select("id,squad_at").or(`squad_at.is.null,squad_at.lt.${new Date(weekAgo).toISOString()}`).order("squad_at", { nullsFirst: true })) as any;
    let squads = 0;
    // Los filiales (Celta Fortuna, Real Sociedad B) comparten jugadores con el primer equipo:
    // un jugador activo en un club de Primera se queda en Primera.
    const { data: clubs } = check(await sb.from("teams").select("id,league")) as any;
    const primera = (clubs ?? []).filter((c: any) => c.league === 140).map((c: any) => c.id);
    const second = new Set((clubs ?? []).filter((c: any) => c.league === 141).map((c: any) => c.id));
    for (const t of stale) {
      if (used >= MAX - 5) break; // deja margen para estadísticas
      const j = await af("players/squads", { team: t.id });
      const list = j.response[0]?.players ?? [];
      let rows = list.filter((p: any) => POSMAP[p.position]).map((p: any) => ({ id: p.id, name: p.name, team_id: t.id, pos: POSMAP[p.position], photo: media(p.photo), active: true, updated_at: new Date().toISOString() }));
      if (rows.length && second.has(t.id) && primera.length) {
        const { data: taken } = check(await sb.from("players").select("id").in("id", rows.map((r: any) => r.id)).in("team_id", primera).eq("active", true)) as any;
        const skip = new Set((taken ?? []).map((x: any) => x.id));
        rows = rows.filter((r: any) => !skip.has(r.id));
      }
      if (rows.length) {
        check(await sb.from("players").upsert(rows, { ignoreDuplicates: false }));
        check(await sb.from("players").update({ active: false }).eq("team_id", t.id).not("id", "in", `(${rows.map((r: any) => r.id).join(",")})`));
      } else {
        continue; // Reintentar una plantilla vacía en la siguiente sincronización.
      }
      check(await sb.from("teams").update({ squad_at: new Date().toISOString() }).eq("id", t.id));
      squads++;
    }
    out.squads = squads;
    // 4. Priorizar la jornada reciente. Los partidos sin datos del último intento
    // pasan al final de la cola para que no consuman siempre el mismo cupo.
    const room = MAX - used;
    const previous = await sb.from("sync_log").select("summary").order("ran_at", { ascending: false }).limit(1);
    check(previous);
    const retry = new Set<number>(previous.data?.[0]?.summary?.pending_stats ?? []);
    const fixtures = await sb.from("fixtures")
      .select("id,kickoff,home_id,away_id,home_goals,away_goals")
      .eq("processed", false).in("status", ["FT", "AET", "PEN"])
      .order("kickoff", { ascending: false }).order("id").limit(room + retry.size);
    check(fixtures);
    const done = (fixtures.data ?? [])
      .sort((a, b) => Number(retry.has(a.id)) - Number(retry.has(b.id)))
      .slice(0, room);
    const posOf = new Map<number, string>();
    // Con dos divisiones se supera fácilmente el límite de una página de PostgREST.
    let offset = 0;
    while (done.length > 0) {
      const result = await sb.from("players").select("id,pos").order("id").range(offset, offset + 499);
      check(result);
      const page = result.data ?? [];
      if (!page.length) break;
      for (const p of page) posOf.set(p.id, p.pos);
      offset += page.length;
    }
    const pending: number[] = [];
    let matches = 0;
    for (const f of done) {
      // Los jugadores, los cambios y el once real llegan en una sola petición.
      const j = await af("fixtures", { id: f.id });
      const match = j.response?.find((x: any) => x.fixture?.id === f.id);
      if (f.home_goals == null || f.away_goals == null || !hasMatchData(match?.players, f.home_id, f.away_id)) {
        pending.push(f.id);
        continue;
      }
      const rows: any[] = [];
      for (const side of match.players) {
        const role = matchRoles(side.team.id, match.lineups, match.events);
        const against = side.team.id === f.home_id ? (f.away_goals ?? 0) : (f.home_goals ?? 0);
        const home = side.team.id === f.home_id;
        const beforeShootout = match.fixture.status?.short === "PEN"
          ? (home ? match.score?.extratime?.away : match.score?.extratime?.home) ?? null
          : against;
        const clean = cleanWindows(side.team.id, home ? f.away_id : f.home_id, beforeShootout, match.events);
        for (const pl of side.players) {
          const st = pl.statistics?.[0] ?? {};
          const pos = posOf.get(pl.player.id) ?? POSMAP[st.games?.position] ?? "MED";
          const s = { minutes: st.games?.minutes ?? 0, goals: st.goals?.total ?? 0, assists: st.goals?.assists ?? 0, conceded: st.goals?.conceded ?? 0, saves: st.goals?.saves ?? 0, yellow: st.cards?.yellow ?? 0, red: st.cards?.red ?? 0, pen_saved: st.penalty?.saved ?? 0, pen_missed: st.penalty?.missed ?? 0 };
          const appearance = role(pl.player.id, st.games);
          const bench_clean = appearance === "sub" ? clean(pl.player.id) : null;
          rows.push({ appearance, bench_clean, fixture_id: f.id, player_id: pl.player.id, team_id: side.team.id, kickoff: f.kickoff, pos, ...s, minutes: st.games?.minutes ?? null, rating: st.games?.rating ? Number(st.games.rating) : null, points: points(pos, s, against) });
        }
      }
      if (rows.length) check(await sb.from("player_stats").upsert(rows));
      check(await sb.from("fixtures").update({ processed: true }).eq("id", f.id));
      matches++;
    }
    out.matches = matches;
    out.pending_stats = pending;
    // 4b. Nombres de entrenadores cada 7 días, solo con el cupo que sobre tras las estadísticas.
    let coaches = 0;
    if (used < MAX) {
      const stale = await sb.from("teams").select("id")
        .or(`coach_at.is.null,coach_at.lt.${new Date(weekAgo).toISOString()}`)
        .order("coach_at", { nullsFirst: true }).limit(MAX - used);
      check(stale);
      for (const t of stale.data ?? []) {
        if (used >= MAX) break;
        const j = await af("coachs", { team: t.id });
        const list = j.response ?? [];
        const current = list.find((c: any) => c.career?.some((k: any) => k.team?.id === t.id && !k.end)) ?? list[0];
        check(await sb.from("teams").update({ coach_name: current?.name ?? null, coach_at: new Date().toISOString() }).eq("id", t.id));
        coaches++;
      }
    }
    out.coaches = coaches;
    // 5. Cotización diaria por operaciones liquidadas
    check(await sb.rpc("recompute_prices"));
    out.ok = true;
  } catch (e) {
    // Llegar al límite de peticiones es normal durante la carga inicial: sigue en la próxima ejecución.
    out.ok = e instanceof Budget;
    out.budget = e instanceof Budget;
    out.error = e instanceof Budget ? "Límite de peticiones o de tiempo de esta ejecución alcanzado; seguirá en la próxima" : String((e as Error).message ?? e);
  }
  out.requests = used;
  await sb.from("sync_log").insert({ requests: used, summary: out });
  return new Response(JSON.stringify(out.ok ? out : { ok: false, error: "Consulta el registro privado de sincronización." }), { status: out.ok ? 200 : 502, headers: { "Content-Type": "application/json" } });
});
