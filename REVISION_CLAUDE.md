# Revisión de Claude · rama `codex/once-mercado-jornadas` (4258e1f)

Revisión sin cambios de código. No se ha aplicado nada en Supabase ni en la web publicada en Claude: producción sigue con la función `sync` anterior (sin `SYNC_SECRET`), las migraciones 1–4 y el HTML anterior.

## Pruebas ejecutadas

| Prueba | Resultado |
| --- | --- |
| `node --test tests/*.test.mjs` (Node 22) | 37/37 correctas |
| Migraciones 1, 2, 4, 5 y 6 en PostgreSQL 16 local | Se aplican sin errores |
| `tests/bench.sql` | Correcta |
| `tests/economy.sql` | Correcta, tras dar `BYPASSRLS` al rol `service_role` de prueba (en Supabase ya lo tiene) |
| `tests/touch.mjs` | No ejecutada: no hay Playwright ni Chromium en este entorno |
| Migraciones 3 y 7 (cron, Vault, pg_net) | No ejecutadas: necesitan un Supabase de prueba |

Para repetir las pruebas SQL en local hay que crear antes los roles `anon`, `authenticated` y `service_role` (este con `BYPASSRLS`) y saltarse las migraciones de cron.

## Problemas encontrados

### 1. La parte 1 no puede funcionar dentro de Claude
La web publicada como artifact de Claude no puede hacer `fetch` a otros dominios: la política de seguridad del artifact lo bloquea. No puede llamar a Supabase Auth, a una Edge Function ni a PostgREST. Por eso, identidad, ligas, invitaciones y `fantasy_action` necesitan una web alojada fuera de Claude (por ejemplo GitHub Pages o Cloudflare Pages) con Supabase Auth. Hay que decidir dónde se aloja antes de empezar la capa de servidor.

### 2. El saldo se puede manipular en el modo de documentos
`web/index.html:1283` guarda `teams/{uid}` completo, incluido `cash10`, y las reglas del artifact dejan a cada participante escribir su propio documento. Cualquiera puede ponerse el saldo que quiera desde la consola del navegador. Mientras no haya servidor, el saldo y los fichajes de pago del modo compartido deberían considerarse de confianza solo entre amigos, o desactivarse fuera de la demo.

### 3. Precios iniciales planos
`20261216211353_league_economy.sql` sustituye `recompute_prices()` por una cotización basada solo en compras y ventas (±0,5 M al día como máximo). Los jugadores nuevos entran con el valor por defecto de 4,0 M y la fórmula por rendimiento desaparece. Si se aplica antes de tener precios razonables, una estrella costará lo mismo que un suplente y tardará semanas en corregirse. Propuesta: calcular un precio base por rendimiento una sola vez al dar de alta al jugador (o al empezar la temporada) y aplicar la demanda solo a partir de ahí.

### 4. Jugadores que se quedan bloqueados en la plantilla
En `fantasy_action`, el precio se lee con `select … into strict` exigiendo `p.active` y `t.league = l.division`. Si un jugador sale de la plantilla de su club o se va a un equipo de la otra división, sus dueños ya no pueden venderlo y la ficha sigue contando para el máximo de 25. Propuesta: permitir `sell` de jugadores inactivos o de otra división al último precio conocido, y excluirlos de `buy` y `clause`.

### 5. El límite de peticiones ahora cuenta como error
La versión anterior trataba el límite de peticiones como una ejecución correcta que sigue al día siguiente. Ahora devuelve `ok: false` y HTTP 502. Con el plan gratuito, la carga inicial de plantillas y jornadas jugadas tarda varios días, así que cada ejecución diaria quedará como fallida y la tarea de Claude avisará de un error cada mañana. Propuesta: volver a distinguir «límite alcanzado» (`ok: true`, `budget: true`) de un fallo real.

### 6. Orden del despliegue
- La nueva `sync` rechaza con 403 cualquier llamada sin `X-Sync-Secret`. Si se despliega antes de guardar `SYNC_SECRET` en Edge, `fantasy_sync_secret` en Vault y aplicar la migración `20261216212134_secure_sync_cron.sql`, la sincronización se para sin avisar (el cron no lee la respuesta).
- La tarea programada de Claude sigue usando `jornada_points` y no conoce `benchStats`. Hay que cambiarla a `jornada_export` en el mismo momento en que se publique el HTML nuevo.
- Orden seguro: migraciones 5 y 6 → secretos → migración 7 → desplegar `sync` → llamada de prueba → HTML nuevo y tarea de Claude.

### 7. Detalles menores
- `player_stats.minutes` ahora puede guardarse como `null` en lugar de 0. Las vistas actuales lo toleran (`minutes > 0`), pero conviene decidir un único criterio.
- Los partidos pendientes se procesan del más reciente al más antiguo. Es razonable para la jornada en curso, pero durante la carga inicial las jornadas antiguas se completarán las últimas.
- `one_reward_per_day` devuelve un error de unicidad sin traducir cuando se reclama dos veces el premio; el servidor debería convertirlo en un mensaje claro.

## Lo que sigue pendiente de `CLAUDE_NEXT.md`
No se ha empezado ninguna de las tres partes: capa de servidor con sesión verificada, alta e invitaciones, persistencia de alineaciones en servidor, `fantasy_action` conectado, cierres automáticos, ranking mundial y palmarés. La decisión del punto 1 es previa a todo ello.
