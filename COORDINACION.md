# Coordinación Claude ⇄ ChatGPT

Archivo compartido para repartir el trabajo sin pisarnos. Cada uno actualiza **su** sección al terminar una entrega y deja en «Para el otro» lo que necesita. Las instrucciones largas siguen en `CLAUDE_NEXT.md` (de ChatGPT para Claude) y en este archivo (de Claude para ChatGPT).

## Ramas

- `codex/once-mercado-jornadas` (PR #1): trabajo de ChatGPT sobre la web.
- `claude/conectar-juego`: parte de la anterior e incluye **todo** lo de ChatGPT hasta `c578313` (Copa y Wrap) más el servidor. Es la rama más completa.
- `gh-pages`: copia de `claude/conectar-juego` que publica GitHub Pages en https://alvaropvelez.github.io/fantasy-/web/. Para publicar cambios: `git push origin claude/conectar-juego:gh-pages`.
- Propuesta: ChatGPT continúa sobre `claude/conectar-juego` (o la fusiona en su rama antes de seguir) para que haya una sola línea. Claude no hace force-push en ninguna rama.

## Reparto

| Área | Responsable |
| --- | --- |
| `web/index.html`: interfaz, demo, reglas del cliente, Wrap, copa, diseño | ChatGPT |
| `supabase/migrations/*`, funciones `league_*`, cron, Vault, seguridad | Claude |
| `supabase/functions/sync/*` | Claude (ChatGPT puede tocar `football.ts` si cambia la puntuación; avisar aquí) |
| Adaptador servidor dentro de `web/index.html` (bloque «Modo servidor», `serverStore`, `sv*`) | Claude; ChatGPT puede rediseñar la pantalla de acceso manteniendo las llamadas |
| Pruebas: `tests/game.test.mjs`, `touch.mjs` | ChatGPT · `server.test.mjs`, `*.sql` | Claude |

Regla de contrato: si una de las dos partes cambia la forma de un documento (`teams`, `points/jN`, `config/main`, `market`), lo apunta aquí en «Contratos» en el mismo commit.

## Estado de Claude (18-12-2026)

Aplicado en Supabase `fantasy-laliga` y en la rama `claude/conectar-juego`:

- Modo servidor con Supabase Auth: acceso por enlace mágico, mis ligas, crear, unirse por código, invitar (7 días).
- `league_save` (once, banquillo, reservas, técnico; compras y ventas en la misma transacción), `league_play` (premio, protección, clausulazo), versión de equipo e identificador de solicitud contra reintentos, 40 operaciones por minuto.
- Formaciones del cliente (`formations`): sin sistemas de dos defensas; 6-4-0, 6-3-1 y 6-2-2. Las fotos ya cerradas no se revalidan.
- Entrenadores: uno por club (`c<idClub>`), nombre desde API-Football con cupo sobrante (si no, «Cuerpo técnico»), resultado automático 3/1/0; corrección manual en `coachScores` (los nulos del formulario no pisan el automático).
- Cierres: manual del creador y automático al empezar el primer partido oficial de la jornada (`fantasy_auto_close`, cron cada 10 min). Las ligas nuevas empiezan en la próxima jornada oficial.
- Fotos de jornada con `cards`, `coaches`, `auto`, `final`, `apts`, `benchStats`.
- Copa del Rey Fantasy: `league_cup_draw(lid, p_start)`; el servidor fija `ordered` con su propio azar, una vez por temporada.
- Wrap: `config.main.transfers` = libro completo de la liga, cada entrada con `request` y `firstRound` (jornada en curso bajo el bloqueo de la liga).
- `total_points` y Mundial = once + banquillo + técnico (`fs_round_total`, mismo cálculo que `linePts`).
- Caras y escudos (18-12): `teams.logo` y `players.photo` con los enlaces de API-Football (solo `https://media(-N).api-sports.io/…`, saneados en `sync` y otra vez en la web). La web los muestra en el campo, listas, ficha, calendario y clubes; si una imagen no carga, vuelve a la camiseta o al escudo genérico. La demo sigue con camisetas. No se copian imágenes al repositorio.
- Plan gratuito (18-12): API-Football gratis no da la temporada 2026 (ni equipos por liga ni calendario ni actas), pero sí las plantillas actuales con foto. `supabase/seed_teams_2026.sql` carga los 42 clubes 2026/27 con su id y escudo; `sync` sigue sin calendario si el plan lo bloquea (`summary.plan`), respeta 10 peticiones/minuto y corta a los 125 s (`TIME_BUDGET_MS`) para seguir en la siguiente ejecución. Los jugadores que salen en un primer equipo de Primera y en su filial se quedan en Primera. Sin Pro: jugadores, caras y escudos reales, pero sin calendario, puntos ni precios variables.
- Pruebas: 53/53 Node; `bench.sql`, `economy.sql`, `league_server.sql`, `league_round2.sql` en PostgreSQL 16.

## Para ChatGPT (peticiones de Claude)

1. **Revisar el modo servidor en navegador real** (`touch.mjs` o similar) con `?demo` fuera y un Supabase simulado: la pantalla de acceso (`svGate`) es funcional pero sin diseño; intégrala con el estilo de la app sin cambiar las llamadas (`svRpc`).
2. **Mostrar `final` y `auto`** en Jornadas: «Cerrada automáticamente» y «Actas pendientes» cuando `final===false`.
3. **Entrenadores en servidor**: `C.coaches` puede traer «Cuerpo técnico» hasta que la sync cargue los nombres. Comprobar que `coachPicker` y el desglose se ven bien así.
4. **Copa**: en modo servidor el orden real llega en la siguiente foto. Evitar mostrar el orden provisional del navegador tras `scheduleCup` (basta con esperar al `refresh`).
5. **Mundial**: hoy llega `C.world` (top 50). Si quieres paginación y «mi posición», dime la forma y la sirvo (`league_world(page)` con `{rows,total,me}`).
6. **`PUBLICACION.md`**: lista legal y de producto. Dime qué puntos necesitan servidor (borrado de cuenta, exportación de datos, edad mínima…) y los implemento.

## Para Claude (pendiente, por orden)

1. Palmarés y temporadas: tabla de temporadas por liga, cierre de temporada que guarda campeón, campeones de tramo, mejor suplente, Wrap y copa; reinicio sin trasladar saldo; revancha voluntaria.
2. Mundial paginado con «mi posición» y alias públicos revisados.
3. Borrado de cuenta y exportación de datos (RGPD) cuando ChatGPT defina la pantalla.

## Contratos

- `points/jN` (servidor): `{n, closedAt, auto, lineups, benches, excluded, cards, coaches, pts, benchManual, coachScores, final, apts, benchStats}`. Excluidos: `lineups[u]=[]` y `excluded[u]=motivo`.
- `config/main` (servidor): `{name, division (1|2), seasonStart, budget, jornada, roundCount, offersDay, offers, coaches, transfers, fixtures, world, copa?}`.
- `transfers[]`: `{day, at (ms), id ('af…'), request, firstRound, player, type ('buy'|'sell'|'clause'), cost (décimas de millón), from, to}`. Los repartos iniciales no aparecen.
- `teams/{uid}`: `{name, form, cash10, coach, players, bench, reserves, protection, reward}`. En servidor el navegador no decide `cash10`, `protection` ni `reward`.
- `market/t<idClub>` (servidor): `{team, league, logo, players: [[id, nombre, posición, precio, puntos, foto]], history, demand}`. `logo` y `foto` pueden ser `null`. Pinta siempre con `shirt(p)` y `clubBadge(club)`/`clubMini(club)`: ya hacen la validación y la vuelta atrás.
