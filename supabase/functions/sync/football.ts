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
