# Once Fantasy

Liga privada de fútbol con jugadores de Primera y Segunda para la temporada 2026/27. Cada mánager empieza con 18 futbolistas gratis y 150 M adicionales para fichar.

**Estado** · Demo funcional en navegador y cliente anterior de documentos. La nueva economía SQL está probada en local. El acceso multiusuario, los datos de producción, el ranking público y la revisión legal siguen pendientes. Consulta [el relevo de Claude](CLAUDE_NEXT.md) y [la guía de publicación](PUBLICACION.md).

## Probar la aplicación

Abre [web/index.html](web/index.html) en un navegador o ejecuta desde la raíz del proyecto lo siguiente.

```sh
python3 -m http.server 8080 --directory web
```

En [localhost](http://localhost:8080/) aparece **Demo local** con datos de ejemplo. Se puede probar la alineación, el mercado, la clasificación y la administración. La demo conserva los cambios en el navegador cuando está disponible el almacenamiento local. Para empezar de nuevo, abre **Demo local → Restablecer demo**. Ninguna acción de la demo escribe en una liga compartida.

En el artifact de Claude, el mismo HTML lee las colecciones compartidas con `claude.use("db")` y la identidad con `claude.use("user")`. Si la conexión con Claude falla, se muestra el error. Publicar el HTML como sitio estático por sí solo sirve la demo.

## Inicio y competiciones

Abre **Inicio → Crear liga** y elige una división. Las nuevas ligas de demostración se guardan por separado. La liga de amigos trae ejemplos de ambas divisiones y rivales para probar los clausulazos. Desde Clubes puedes navegar por las 42 plantillas simuladas. El entrenador opcional solo puede pertenecer a la competición elegida. No consume una ficha y aporta 3 puntos por victoria, 1 por empate y 0 por derrota. El administrador puede registrar el resultado tras cerrar la jornada.

El inicio muestra los próximos partidos ordenados en hora de Madrid, los mejores y peores onces por jornada y las mayores variaciones de valor en siete días. El optimizador respeta los cupos de la formación y el límite de tres por club. Las fichas muestran puntos por jornada y gráficos de temporada, tres meses, un mes, catorce, cinco o tres días. Los datos generados solo existen en la demo. Las gráficas reales requieren precios diarios registrados.

La **Copa de tramos** reinicia su clasificación cada cinco jornadas y conserva la general. El último tramo se adapta a la duración de la competición. La clasificación mundial de la demo es una vista de ejemplo. La vista SQL agrupa por temporada y cuenta una sola vez a cada persona con su mejor equipo.

### Copa del Rey Fantasy

Desde **Inicio** o **Liga**, una copa propia enfrenta a los participantes a partido único. Usa los puntos de las jornadas ordinarias de liga, incluidos los suplentes que cumplan las reglas y el técnico. No modifica la clasificación general. La Copa de tramos sigue siendo independiente.

Con al menos dos participantes, el administrador fija la jornada inicial y confirma el sorteo una vez. Por defecto la final se programa en la última jornada. Cada ronda ocupa una jornada. Hay pases directos por sorteo cuando se necesitan para completar el cuadro. Los nuevos participantes no cambian unos cruces ya sorteados. El ejemplo de cinco equipos incluye una copa simulada disputada entre las jornadas 1 y 3.

Un equipo válido pasa ante un rival con once inválido. A igualdad de puntos, decide el banquillo, después la mejor aportación individual de un jugador y, por último, la posición original del sorteo. Si ambos están excluidos, se usa el orden del sorteo. Una eliminatoria con datos pendientes queda abierta. Las correcciones de actas recalculan también las rondas dependientes.

### Wrap de temporada

Abre **Inicio → Wrap de temporada** o **Liga → Wrap**. Hay diez clasificaciones con empates compartidos y una tarjeta PNG descargable con los ganadores. El resumen se actualiza con los cierres y las operaciones del curso. No se envía la tarjeta automáticamente. Antes de compartirla revisa los nombres de equipo que aparecen.

- Clausulazos pagados y recibidos, mayor gasto y fichaje más caro.
- Puntos por millón invertido en compras y cláusulas. Solo cuentan aportaciones del jugador durante su etapa con el comprador. Se incluyen sus puntos de banquillo si corresponde. Al volver a comprar al mismo jugador se empieza otra etapa. El gasto en fichajes sin puntos también cuenta.
- Beneficio acumulado de reventas cerradas y rentabilidad porcentual sobre el coste de esos jugadores. Si compras por 5 M y vendes por 8 M, sumas 3 M y obtienes un 60 %. No se cuentan ventas de jugadores de reparto, cambios de cotización sin venta ni gastos de protección.
- Mejor banquillo, récord de puntos en una jornada y jugador más decisivo por equipo.

Los ejemplos de transferencias solo afectan a rivales ficticios de la liga de muestra. En una liga sin operaciones los premios económicos quedan pendientes. Los onces ya cerrados conservan su puntuación si se retira una formación. Para guardar un equipo antiguo de dos defensas hay que elegir un sistema vigente.

## Plantilla y mercado

- **Reparto inicial.** Al abrir la liga se asignan 18 jugadores distintos y 150 M de saldo. No se descuenta el valor de los 18. El reparto intenta cubrir dos porteros, seis defensas, seis medios y cuatro delanteros. Se necesita un mercado con al menos 18 jugadores y un once válido. La selección es reproducible para un usuario y un catálogo dados. Guarda el equipo para confirmar el reparto. Si ya tenías un once válido de la versión anterior, se conserva y se completa tu plantilla.
- **Once titular.** Plantilla de hasta 25 jugadores. Un portero y máximo 3 titulares por club. Formaciones 5-4-1, 5-3-2, 5-2-3, 4-6-0, 4-5-1, 4-4-2, 4-3-3, 4-2-4, 3-6-1, 3-5-2, 3-4-3, 3-3-4, 6-4-0, 6-3-1 y 6-2-2. Completar once utiliza a tus propios jugadores.
- **Banquillo.** Puedes elegir de cero a cuatro suplentes en cualquier combinación de posiciones. Sus puntos se suman a los del once, aunque todos tus titulares hayan jugado. No sustituyen a los titulares. Las demás reservas no puntúan.
- **Mercado.** Selecciona el destino del fichaje. Los movimientos de jugadores que ya son tuyos son gratis. Un fichaje amplía la plantilla y descuenta el precio del saldo. Puedes vender una reserva a su valor actual. Los precios nuevos no cambian tu saldo y no se reparten jugadores de nuevo al vender. La demo nueva y el modelo SQL aplican propiedad exclusiva por liga. Las partidas antiguas de documentos pueden tener jugadores compartidos y necesitan migración.
- **Rotación.** 15 ofertas sin repetir las del día anterior siempre que haya jugadores libres suficientes. Se priorizan tres nuevos con al menos diez puntos la jornada anterior. Si faltan, se completa con los disponibles. Se puede consultar el catálogo completo.
- **Premio y cláusula.** 500.000 € virtuales por cuenta, liga y fecha de Madrid al reclamar. La cláusula equivale al valor de mercado más el doble del gasto acumulado en protección desde el fichaje. Invertir 1 M cuesta 1 M y aumenta la cláusula en 2 M. El clausulazo liquida el importe en el acto y coloca al jugador en reservas. Los traspasos se ven en Fichajes.
- **Valor.** [LaLiga describe la demanda y las operaciones completadas](https://laligafantasy.zendesk.com/hc/es/articles/115002401694--C%C3%B3mo-se-calcula-el-valor-de-mercado-de-los-futbolistas). Aquí se usa una fórmula propia y reproducible. Cada liga aporta +1 si hay más compras cerradas que ventas al mercado, −1 en el caso inverso y 0 en empate. Al día siguiente se aplican 0,1 M por voto neto con tope diario de ±0,5 M y valores entre 1 y 999,9 M. Un clausulazo o una protección no generan votos. En la demo cada liga funciona aislada. En SQL se agregan todas. Los puntos pueden influir en la demanda y en las ofertas.
- **Guardar equipo.** El último equipo confirmado participa en el cierre. Los borradores y favoritos son locales si el dispositivo permite guardarlos. Las variaciones de valor se comparan con el último día distinto observado en el dispositivo, según la fecha de Madrid.

## Cierre y puntos por jornada

El administrador cierra cada jornada antes del primer partido que deba puntuar. El cierre congela el once, el banquillo, el entrenador y las posiciones. La vista previa muestra los equipos excluidos. Si el once o el banquillo no cumplen las reglas, el equipo no puntúa y se registra el motivo. Las jornadas anteriores sin banquillo conservan sus totales.

Los puntos cuentan desde el cierre, incluido, hasta el siguiente cierre, excluido. Si se interrumpe el avance después de congelar las alineaciones, **Reanudar cierre** avanza sin recrearlas. Conviene que cierre una sola persona a la vez. Las escrituras de `points` y `config` son independientes.

En **Jornadas** se puede ver el desglose de cada equipo. Un cero es una puntuación confirmada y una raya indica que falta información. En el once, las correcciones manuales tienen prioridad sobre la importación, incluso si valen cero. Elimina la corrección para recuperar la cifra importada.

### Banquillo

Se puntúa cada partido por separado. El titular real y el suplente que no participa suman cero. Solo quien entra desde el banquillo real suma los siguientes puntos. No se añaden otras bonificaciones ni penalizaciones del once.

| Acción | Portero | Defensa | Medio | Delantero |
| --- | ---: | ---: | ---: | ---: |
| Entrar al campo | 2 | 2 | 2 | 2 |
| Cada gol | 10 | 8 | 7 | 6 |
| Cada asistencia | 8 | 6 | 5 | 4 |
| No encajar durante su participación y jugar más de 20 minutos | 5 | 4 | 2 | 1 |

Una entrada en el descuento acreditada por el acta suma 2 aunque la estadística redondee a cero minutos. El bonus solo se activa desde el minuto 21 jugado. Un gol anterior a la entrada o posterior a la salida o expulsión no anula el bonus. Si coinciden minuto y añadido se utiliza el orden de los eventos. Con un acta insuficiente no se concede el bonus sin confirmar. Un defensa con 25 minutos, una asistencia y sin goles en contra durante su participación suma 12 puntos.

La sincronización usa el detalle del partido de API-Football para contrastar once, suplentes, estadísticas, goles y cambios. Cada mánager puntúa según la posición guardada al cierre. Un mismo futbolista puede puntuar con reglas distintas según esté en el once o en el banquillo de cada equipo. Si no hay acta automática, Administración permite registrar la participación de un partido manualmente. El acta automática confirmada tiene prioridad.

### Once titular

| | Portero | Defensa | Medio | Delantero |
|---|---|---|---|---|
| Gol | +10 | +6 | +5 | +4 |
| Asistencia | +8 | +5 | +3 | +3 |
| Portería a cero (60+ min) | +6 | +4 | +2 | +1 |

- Minutos: 1 punto si juega menos de 60, 2 si juega 60 o más.
- Porteros y defensas: −1 por cada 2 goles encajados.
- Portero: +1 por cada 3 paradas.
- Penalti parado +5, penalti fallado −2, amarilla −1, roja −3.

## Integración con Claude y Supabase

[La función de sincronización](supabase/functions/sync/index.ts) consulta API-Football para las ligas 140 y 141. [El cálculo del once y la detección de cambios](supabase/functions/sync/football.ts) se despliegan con esa función. El cron del repositorio se ejecuta a las 04:17 UTC. La tarea de Claude prevista para las 06:35 en Madrid es externa al repositorio. La web no llama a la API de fútbol. Las estadísticas se actualizan por lotes y pueden llegar con retraso.

| Documento en Claude | Contrato |
| --- | --- |
| `market/{doc_id}` | Copiar el objeto de `market_export()` con `team`, `league` y filas `[id,nombre,pos,precio,puntos]`. La web antepone `af` al identificador de cada jugador. |
| `players/{id}` | Altas manuales con `name`, `team`, `pos` y `price`. |
| `teams/{uid}` | `name`, `players` (once), `bench`, `reserves`, `form` y `cash10` (saldo en décimas de millón, inicialmente 1500). El saldo identifica que ya se repartió la plantilla. |
| `points/j{n}` | `n`, `closedAt`, `lineups`, `benches`, `cards`, `excluded`, `pts` y `benchManual` manuales, `apts` y `benchStats` automáticos. |
| `config/main` | `name`, `budget` (150 para nuevos repartos) y `jornada`. Los saldos individuales están en los equipos. |

### Actualización de una instalación existente

Antes de actualizar configura el mismo secreto aleatorio de al menos 32 bytes en Vault como `fantasy_sync_secret` y en Edge como `SYNC_SECRET`. El cron protegido lo envía en `X-Sync-Secret` junto a la autorización del gateway. Si falta, la sincronización quedará parada. Verifica los valores de Vault `project_url` y `anon_key`. Conserva los marcadores de la migración histórica en Git y establece los valores reales en el entorno de despliegue. Aplica las nuevas migraciones en orden en una instalación de desarrollo, incluyendo economía y cron. El cambio en precios requiere un libro de operaciones conectado para registrar demanda. Evita activar el cambio sobre una liga que todavía use solo documentos.

1. Aplicar [la migración de participación](supabase/migrations/20261216203310_bench_appearances.sql) antes de desplegar la carpeta completa de `sync`. Se añaden los campos opcionales `appearance` y `bench_clean`. No se deduce el rol de partidos antiguos a partir de sus minutos.
2. Actualizar el artifact con el HTML completo. Mantener las cinco colecciones. El reparto de los mánager existentes se completa al abrir y confirmar su plantilla. No reiniciar sus documentos al importar estadísticas.
3. En la tarea externa de Claude, sustituir la llamada anterior por `public.jornada_export(closedAt, siguienteClosedAt)`. Usar `null` como segundo argumento para el último cierre. El resultado contiene el mismo mapa `apts` que `jornada_points`, más `benchStats` con un array por jugador. Cada entrada tiene `fixture`, `role` (`starter`, `sub`, `unused` o nulo), `minutes`, `goals`, `assists` y `clean` (booleano o nulo).
4. Actualizar **solo** `apts` y `benchStats` en la versión vigente de `points/j{n}`. Conservar los dos mapas manuales y las alineaciones congeladas. Se puede reducir `benchStats` a los identificadores de `benches` de esa jornada. No sumar puntos de suplente al mapa `apts`. La interfaz calcula el resultado con ambos mapas en función de cada alineación.
5. Revisar también jornadas anteriores al llegar estadísticas atrasadas y evitar coincidencias con una corrección manual o un cierre. Configurar los permisos efectivos de escritura en el entorno de los documentos.

En Supabase, `sync_log.summary.pending_stats` enumera los partidos incompletos detectados en esa ejecución. Se dejan pendientes para otro intento. El límite `MAX_REQUESTS` se aplica por ejecución, no en conjunto a todas las llamadas de un día. Los partidos que una versión anterior marcó como procesados no se reprocesan automáticamente.

## Modo servidor (Supabase Auth)

Si `web/index.html` se abre fuera de Claude y fuera de `localhost` (por ejemplo en GitHub Pages), la web entra en **modo servidor**: pide el email, inicia sesión con un enlace de Supabase Auth y trabaja con las funciones de [`20261216230100_league_server.sql`](supabase/migrations/20261216230100_league_server.sql). Con `?demo` en la dirección se abre la demo local.

- La identidad sale siempre de `auth.uid()`. Las tablas siguen cerradas a `anon` y `authenticated`; solo se puede llamar a las funciones `league_*`.
- `league_create` y `league_join` dan de alta, reparten 18 jugadores libres de la división con un once 4-4-2 válido y 1500 de saldo, todo en una transacción.
- `league_invite` crea un código aleatorio que caduca en 7 días (30 usos como máximo). El enlace es `…/web/?invite=CÓDIGO`.
- `league_save` recibe el once, el banquillo y las reservas, compra las ofertas nuevas y vende lo que desaparece en la misma transacción. Valida formación, portero único, 3 por club, 4 suplentes y 25 fichas. Ignora el saldo, los precios y las cláusulas que envíe el navegador. Pide la versión del equipo y un identificador de operación para los reintentos.
- `league_play` cubre premio diario, protección y clausulazo sobre `fantasy_action`.
- `league_close_round` (solo el creador) congela onces, banquillos, fichas (`cards`) y entrenador. Además, `fantasy_auto_close()` (cron cada 10 min) cierra cada liga al empezar el primer partido oficial de su jornada; las ligas nuevas empiezan en la próxima jornada oficial que no haya comenzado.
- `league_snapshot` devuelve la liga con la misma forma de colecciones que usa la web: `apts` y `benchStats` con `jornada_export`, `coachScores` automáticos (victoria 3, empate 1, derrota 0; las correcciones manuales mandan), `final=false` mientras falten actas, el libro completo de traspasos con `request` y `firstRound`, la lista `coaches` de la división, `roundCount` y `copa`.
- `total_points` (y el Mundial) se recalcula desde las fotos cerradas con la misma regla que `linePts`: once + banquillo + técnico (`fs_round_total`).
- `league_cup_draw` (solo el creador, una vez por temporada) sortea la Copa del Rey Fantasy en servidor; del navegador solo se toma la jornada de inicio.
- Límite de frecuencia: 40 operaciones por minuto y persona.
- Plan gratuito de API-Football: no da la temporada en curso, pero sí las plantillas actuales con foto. Ejecuta [`supabase/seed_teams_2026.sql`](supabase/seed_teams_2026.sql) para cargar los 42 clubes con escudo; `sync` cargará plantillas y caras a 10 peticiones por minuto (unas 20 por ejecución) y dejará el calendario y los puntos para cuando haya plan de pago.
- Caras y escudos: `sync` guarda en `teams.logo` y `players.photo` los enlaces que da API-Football (solo `media.api-sports.io`) y `league_snapshot` los envía en `market` ([`20261218190000_media.sql`](supabase/migrations/20261218190000_media.sql)). La web los enlaza sin copiarlos; si fallan, muestra la camiseta o el escudo genérico. API-Football entrega esas imágenes para identificar equipos y jugadores; un uso público o comercial puede necesitar permiso de los clubes, de LaLiga y de los propios jugadores.
- La clave publicable de Supabase va en el HTML a propósito: es pública y solo permite llamar a esas funciones con sesión.

Puesta en marcha: GitHub Pages sirviendo la rama, y en Supabase → Authentication → URL Configuration, la URL de la web como *Site URL* y en *Redirect URLs*. El correo integrado de Supabase envía pocos emails por hora; para más de un puñado de amigos conviene configurar un SMTP propio.

Pruebas: `node --test tests/*.test.mjs` incluye `tests/server.test.mjs` (adaptador con Supabase simulado). [`tests/league_server.sql`](tests/league_server.sql) y [`tests/league_round2.sql`](tests/league_round2.sql) prueban el servidor con dos cuentas y una externa en una base desechable con los roles de Supabase y `auth.uid()` simulado (formaciones, entrenador, cierre automático, banquillo, copa y `firstRound`).

## Arranque de una liga nueva

1. Aplica en orden las [migraciones](supabase/migrations/). Configura los valores de la tercera migración para el proyecto en tu entorno de despliegue. Mantén las claves fuera del repositorio.
2. Configura `API_FOOTBALL_KEY`, `SYNC_SECRET` y Vault como se explica arriba. Se pueden definir `SEASON` y `MAX_REQUESTS` (por defecto 2026 y 90).
3. Despliega con `supabase functions deploy sync`. Comprueba un `POST /functions/v1/sync` autorizado y revisa `sync_log`.
4. Configura la tarea de importación en Claude y actualiza el artifact con el HTML completo. Para actualizar una instalación existente, conserva las colecciones y las migraciones aplicadas.

## Pruebas

Con Node.js 24, sin instalar dependencias ni usar credenciales, ejecuta desde la raíz del repositorio el siguiente comando.

```sh
node --test tests/*.test.mjs
```

Las pruebas ejecutan las reglas, el código del HTML y el manejador de sincronización con sustitutos en memoria de la interfaz, Claude, PostgREST y API-Football. Para revisar la integración real, comprueba los permisos con dos cuentas de prueba, publica un once, modifica un borrador, cierra una jornada de prueba e importa `apts` y `benchStats`. Verifica que el cierre conserva los suplentes y que un titular real colocado en el banquillo suma cero.

[La prueba SQL](tests/bench.sql) se ejecuta en una base de pruebas con las migraciones aplicadas. Comprueba los límites de la jornada, los partidos dobles y los permisos del exportador dentro de una transacción que revierte los datos de prueba.


La prueba [economy.sql](tests/economy.sql) comprueba el mercado, el saldo, la propiedad, la demanda, los permisos y el ranking usando una base desechable. Para el [recorrido táctil](tests/touch.mjs), con Playwright y Chromium instalados ejecuta `node tests/touch.mjs`. Las pruebas locales no ejecutan Vault, el cron de Supabase ni la API deportiva de producción.
