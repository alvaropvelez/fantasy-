# Fantasy LaLiga

Juego de fantasy para un grupo de amigos con LaLiga EA Sports y LaLiga Hypermotion (temporada 2026/27).

## Cómo funciona

```
API-Football ──(cada día 04:17 UTC)──> Supabase: función "sync"
                                         │  equipos, plantillas, calendario,
                                         │  estadísticas, puntos y precios
                                         ▼
                                   Tablas en Postgres
                                         │
                       tarea programada de Claude (06:35 Madrid)
                                         ▼
                        Web de la liga (artifact de Claude, web/index.html)
                        mercado, mi equipo, clasificación, admin
```

- `web/index.html`: la web. Es un artifact de Claude: guarda los datos con `claude.use("db")` (colecciones `players`, `market`, `teams`, `points`, `config`) y no puede llamar a APIs externas.
- `supabase/functions/sync/index.ts`: Edge Function que llama a API-Football (ligas 140 y 141), calcula los puntos y actualiza los precios. Respeta un límite de peticiones por ejecución (`MAX_REQUESTS`, 90 por defecto) para el plan gratuito de 100 al día.
- `supabase/migrations/`: tablas, precios, cron diario y funciones de exportación (`market_export`, `jornada_points`).

## Reglas del juego

- 11 jugadores: 1 portero, 3–5 defensas, 3–5 medios, 1–3 delanteros. Máximo 3 por club.
- Presupuesto: 100 M por defecto (se cambia en Admin).
- Al cerrar una jornada se congelan los equipos; los puntos de esa jornada son los de los partidos jugados hasta el cierre de la siguiente.

## Tabla de puntos

| | Portero | Defensa | Medio | Delantero |
|---|---|---|---|---|
| Gol | +10 | +6 | +5 | +4 |
| Asistencia | +8 | +5 | +3 | +3 |
| Portería a cero (60+ min) | +6 | +4 | +2 | +1 |

- Minutos: 1 punto si juega menos de 60, 2 si juega 60 o más.
- Porteros y defensas: −1 por cada 2 goles encajados.
- Portero: +1 por cada 3 paradas.
- Penalti parado +5, penalti fallado −2, amarilla −1, roja −3.

## Puesta en marcha

1. Crea un proyecto de Supabase y aplica las migraciones en orden (en la 3.ª, pon la URL y la clave anon de tu proyecto).
2. Despliega la función: `supabase functions deploy sync`.
3. Guarda los secretos: `supabase secrets set API_FOOTBALL_KEY=...` (opcional: `SEASON=2026`, `MAX_REQUESTS=90`).
4. Prueba: llama a `POST /functions/v1/sync` con la clave anon y mira la tabla `sync_log`.

Nunca subas claves al repositorio.
