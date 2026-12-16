# Once Fantasy

Liga privada de fútbol con jugadores de Primera y Segunda para la temporada 2026/27. El nombre de cada liga y su presupuesto se configuran en Administración.

## Probar la aplicación

Abre [web/index.html](web/index.html) en un navegador o ejecuta desde la raíz del proyecto lo siguiente.

```sh
python3 -m http.server 8080 --directory web
```

En [localhost](http://localhost:8080/) aparece **Demo local** con datos de ejemplo. Se puede probar la alineación, el mercado, la clasificación y la administración. La demo conserva los cambios en el navegador cuando está disponible el almacenamiento local. Para empezar de nuevo, abre **Demo local → Restablecer demo**. Ninguna acción de la demo escribe en una liga compartida.

En el artifact de Claude, el mismo HTML lee las colecciones compartidas con `claude.use("db")` y la identidad con `claude.use("user")`. Si la conexión con Claude falla, se muestra el error. Publicar el HTML como sitio estático por sí solo sirve la demo.

## Jugar

- **Mi equipo.** Elige formación y toca un hueco. También puedes pulsar **Completar once** para recibir una propuesta que respeta tus elecciones. Es una sugerencia basada en precio y puntos de temporada. Puede no encontrar una combinación en un mercado reducido.
- **Mercado.** Ambas divisiones comparten mercado. Busca sin tildes, ordena por puntos, coste o rendimiento por millón, filtra las opciones viables y marca favoritos. La variación de precio compara el valor actual con el último día distinto observado en este dispositivo, según la fecha de Madrid. Si no hay dos días de datos, la variación queda vacía.
- **Cambios.** En la ficha de un titular, pulsa **Sustituir**. Puedes revisar el saldo y cancelar sin perder al jugador. La diferencia de puntos de temporada es informativa. Los fichajes no dan puntos retroactivos.
- **Guardar once.** Solo el último once confirmado participa en el cierre. Los borradores y favoritos son locales, dependen del almacenamiento disponible y no se sincronizan entre dispositivos. Si se detecta otro once guardado durante la edición, se pide elegir versión.
- **Clasificación y jornadas.** Hay clasificación general y por jornada. Abre un equipo para consultar sus jugadores al cierre. Un cero es una puntuación registrada. Una raya indica que falta el dato. Las correcciones manuales tienen prioridad sobre la importación, incluso si valen cero. Elimina la corrección para recuperar la cifra importada.

## Reglas y cierre

Se eligen 11 futbolistas, con 1 portero, 3–5 defensas, 3–5 medios, 1–3 delanteros y máximo 3 jugadores por club. Las compras son directas y un mismo jugador puede estar en varios equipos. Se mantiene el presupuesto inicial de 100 M y se admite saldo cero.

El administrador cierra cada jornada manualmente antes del primer partido que deba puntuar. La vista previa muestra los equipos excluidos. El cierre vuelve a comprobar posiciones, duplicados, bajas, límite por club y presupuesto **a los precios del cierre**. El once inválido queda vacío y se conserva la razón. Revisa el saldo si han cambiado los precios. Esta validación no modifica las jornadas históricas.

Los puntos cuentan desde el cierre, incluido, hasta el siguiente cierre, excluido. Si se interrumpe el avance de jornada después de congelar los onces, **Reanudar cierre** avanza sin volver a crear la foto. Conviene que cierre una sola persona a la vez. Las escrituras de `points` y `config` son independientes y no forman una transacción.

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

## Integración con Claude y Supabase

[La función de sincronización](supabase/functions/sync/index.ts) consulta API-Football para las ligas 140 y 141. [Las reglas de puntuación](supabase/functions/sync/football.ts) se despliegan con esa función. El cron del repositorio se ejecuta a las 04:17 UTC. La tarea de Claude prevista para las 06:35 en Madrid es externa al repositorio. La web no llama a la API de fútbol. Las estadísticas se actualizan por lotes y pueden llegar con retraso.

| Documento en Claude | Contrato |
| --- | --- |
| `market/{doc_id}` | Copiar el objeto de `market_export()` con `team`, `league` y filas `[id,nombre,pos,precio,puntos]`. La web antepone `af` al identificador de cada jugador. |
| `players/{id}` | Altas manuales con `name`, `team`, `pos` y `price`. |
| `teams/{uid}` | `name`, `players` y `form` opcional. Se admiten los onces existentes sin `form`. |
| `points/j{n}` | `n`, `closedAt`, `lineups`, `pts` manual y `apts` automático. Los nuevos cierres incluyen `cards` para el histórico y `excluded` para explicar bajas. |
| `config/main` | `name`, `budget` y `jornada`. |

**Al actualizar puntos desde Claude**, consultar `jornada_points(closedAt, siguienteClosedAt)` con el siguiente cierre a `null` si todavía no existe. Actualizar solo `apts` sobre el documento vigente. Conservar los demás campos, incluidas las correcciones y las alineaciones. Revisar también jornadas anteriores cuando aparezcan estadísticas atrasadas. Evitar coincidir con una corrección manual o un cierre. Los permisos reales de escritura deben configurarse en el entorno que aloja los documentos. Los controles de la interfaz por sí solos no autorizan escrituras.

En Supabase, `sync_log.summary.pending_stats` enumera los partidos incompletos detectados en esa ejecución. Se dejan pendientes para otro intento. El límite `MAX_REQUESTS` se aplica por ejecución, no en conjunto a todas las llamadas de un día. Los partidos que una versión anterior marcó como procesados no se reprocesan automáticamente.

## Arranque de una liga nueva

1. Aplica en orden las [migraciones](supabase/migrations/). Configura los valores de la tercera migración para el proyecto en tu entorno de despliegue. Mantén las claves fuera del repositorio.
2. Guarda el secreto `API_FOOTBALL_KEY` en Supabase. Se pueden definir `SEASON` y `MAX_REQUESTS` (por defecto 2026 y 90).
3. Despliega con `supabase functions deploy sync`. Comprueba un `POST /functions/v1/sync` autorizado y revisa `sync_log`.
4. Configura la tarea de importación en Claude y actualiza el artifact con el HTML completo. Para actualizar una instalación existente, conserva las colecciones y las migraciones aplicadas.

## Pruebas

Con Node.js 24, sin instalar dependencias ni usar credenciales, ejecuta desde la raíz del repositorio el siguiente comando.

```sh
node --test tests/*.test.mjs
```

Las pruebas ejecutan las reglas, el código del HTML y el manejador de sincronización con sustitutos en memoria de la interfaz, Claude, PostgREST y API-Football. Para revisar la integración real, comprueba los permisos con dos cuentas de prueba, publica un once, modifica un borrador, cierra una jornada de prueba e importa `apts`. Verifica que el cierre conserva el once guardado y que al borrar un cero manual reaparece el valor automático.
