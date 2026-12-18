export const POSMAP: Record<string, string> = { Goalkeeper: "POR", Defender: "DEF", Midfielder: "MED", Attacker: "DEL", G: "POR", D: "DEF", M: "MED", F: "DEL" };

// Tabla de puntos
const GOAL: Record<string, number> = { POR: 10, DEF: 6, MED: 5, DEL: 4 };
const ASSIST: Record<string, number> = { POR: 8, DEF: 5, MED: 3, DEL: 3 };
const CLEAN: Record<string, number> = { POR: 6, DEF: 4, MED: 2, DEL: 1 };
type Stat = Partial<Record<"minutes" | "goals" | "assists" | "saves" | "pen_saved" | "pen_missed" | "yellow" | "red", number>>;
export function points(pos: string, s: Stat, against: number) {
  const m = s.minutes ?? 0;
  if (m <= 0) return 0;
  let p = m >= 60 ? 2 : 1;
  p += (s.goals ?? 0) * GOAL[pos];
  p += (s.assists ?? 0) * ASSIST[pos];
  if (m >= 60 && against === 0) p += CLEAN[pos];
  if (pos === "POR" || pos === "DEF") p -= Math.floor(against / 2);
  if (pos === "POR") p += Math.floor((s.saves ?? 0) / 3);
  p += 5 * (s.pen_saved ?? 0) - 2 * (s.pen_missed ?? 0) - (s.yellow ?? 0) - 3 * (s.red ?? 0);
  return p;
}

type Side = {
  team: { id: number };
  players?: { player?: { id?: number }; statistics?: { games?: { minutes?: number } }[] }[];
};

// Un partido puede aparecer como terminado antes de que estén listas las estadísticas.
// No convertir una respuesta vacía, unilateral o sin minutos en ceros definitivos.
export function hasMatchData(sides: Side[], home: number, away: number) {
  return Array.isArray(sides) && sides.length === 2 && [home, away].every(id => {
    const list = sides.find(s => s.team?.id === id)?.players;
    return Array.isArray(list) && list.every(p => Number.isInteger(p.player?.id))
      && list.some(p => (p.statistics?.[0]?.games?.minutes ?? 0) > 0);
  });
}

type PlayerRef = { player?: { id?: number | null } };
type Lineup = {
  team?: { id?: number };
  startXI?: PlayerRef[];
  substitutes?: PlayerRef[];
};
type Event = PlayerRef & {
  team?: { id?: number };
  type?: string;
  detail?: string;
  comments?: string | null;
  time?: { elapsed?: number | null; extra?: number | null };
  assist?: { id?: number | null };
};
type Games = { minutes?: number | null; substitute?: boolean | null };
type Role = "starter" | "sub" | "unused" | null;

// Se consulta el acta una sola vez por equipo. La participación en un cambio
// también acredita una entrada en el descuento con cero minutos redondeados.
export function matchRoles(team: number, lineups: Lineup[] = [], events: Event[] = []) {
  const lineup = lineups?.find(l => l.team?.id === team);
  const starters = new Set(lineup?.startXI?.map(x => x.player?.id));
  const subs = new Set(lineup?.substitutes?.map(x => x.player?.id));
  const changed = new Set((events ?? [])
    .filter(e => e.team?.id === team && e.type?.toLowerCase() === "subst")
    .flatMap(e => [e.player?.id, e.assist?.id]));

  return (id: number, games?: Games): Role => {
    if (!Number.isInteger(id)) return null;
    // Un titular sustituido también aparece en el evento. Nunca premiar su salida.
    if (starters.has(id) || games?.substitute === false) return "starter";
    if (!subs.has(id) && games?.substitute !== true) return null;
    return changed.has(id) || (games?.minutes ?? 0) > 0 ? "sub" : "unused";
  };
}

// El marcador por sí solo no dice qué suplente presenció el gol. Ordenar por
// minuto y añadido, conservando el orden del acta en eventos simultáneos.
export function cleanWindows(team: number, opponent: number, against: number | null, events: Event[] = []) {
  const relevant = (events ?? []).filter(e => {
    const type = e.type?.toLowerCase();
    if (e.team?.id === team) {
      return type === "subst" || (type === "card" && /red|second yellow/i.test(e.detail ?? ""));
    }
    return e.team?.id === opponent && type === "goal"
      && !/missed|cancelled|disallowed|shootout/i.test([e.detail, e.comments].join(" "));
  });
  const timed = relevant.every(e => Number.isInteger(e.time?.elapsed));
  relevant.sort((a,b) => (a.time?.elapsed ?? 0) - (b.time?.elapsed ?? 0)
    || (a.time?.extra ?? 0) - (b.time?.extra ?? 0));
  const goals = relevant.flatMap((e,i) => e.team?.id === opponent ? [i] : []);

  return (id: number): boolean | null => {
    if (against === 0) return true;
    if (!timed || against === null || goals.length !== against) return null;
    // Para un suplente confirmado, el primer cambio es su entrada y un segundo
    // cambio o una expulsión marcan el fin de su participación.
    let start = -1;
    let end = relevant.length;
    for (const [i,e] of relevant.entries()) {
      if (e.team?.id !== team) continue;
      const sub = e.type?.toLowerCase() === "subst";
      if (e.player?.id !== id && !(sub && e.assist?.id === id)) continue;
      if (start === -1) {
        if (sub) start = i;
      } else {
        end = i;
        break;
      }
    }
    if (start < 0) return null;
    return !goals.some(i => start < i && i < end);
  };
}

// Enlace a una imagen de API-Football (escudo o foto). Cualquier otra cosa se descarta.
export function media(url: unknown): string | null {
  return typeof url === "string" && url.length < 200 && /^https:\/\/media(-\d+)?\.api-sports\.io\/[\w./-]+$/.test(url) ? url : null;
}
