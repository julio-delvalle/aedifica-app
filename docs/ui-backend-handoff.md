# Aedifica — Traspaso UI → backend (Guardados, colecciones y temáticas)

Creado el 3 de noviembre de 2026 en `feat/ui-graphite`. Actualizado el 17 de noviembre de 2026 en
`feat/saved-collections-backend` (worktree `aedifica-app-saved`, base `origin/main` @ `9a77411`):
**Guardados y colecciones tienen backend** (migración 11, §2). Temáticas siguen provisionales (§3).

Este documento describe lo que la UI Grafito espera del backend para Guardados,
colecciones y temáticas, y el estado de cada una.

## 1. Estado actual

| Área | UI | Datos |
|---|---|---|
| Guardar / Guardado en el detalle | Terminada | **Supabase** (`SupabaseSavedModelsRepository`, migración 11). Probado con pgTAP, carreras de dos sesiones e integración contra Supabase local autenticado. **Migración 11 desplegada en el proyecto remoto** el 18/11/2026 a las 21:17 (America/Guatemala), es decir, 2026-11-19 03:17:10 UTC. Se verificó por catálogo y como `anon` (§2 «Despliegue»). QA en iPhone el 18/11/2026: 9/9 pasos correctos, con dos arreglos posteriores pendientes de repetir en el teléfono (§2 «QA manual»). Falta Android. El código de la app todavía no está en `main` (PR #3 sin merge). |
| «Guardar en colección» (selector, nueva colección, quitar) | Terminada | Supabase (mismo repositorio). |
| Construir → Guardados (Todos los guardados + colecciones) | Terminada | Supabase (mismo repositorio). `UnconnectedSavedModelsRepository` ya no se usa en la app; queda para probar el estado «no conectado». |
| Construir → Explorar → Temáticas | Terminada | **Provisional**: Naturaleza y Animales salen del mapeo por nombre que ya existía en la app (`ProvisionalBuildThemeRepository`). Objetos y Letras y números existen sin modelos y no se muestran. |
| Modo demostración | Disponible | `--dart-define=AEDIFICA_SAVED_DEMO=true` activa `InMemorySavedModelsRepository(demo: true)`. Se marca en pantalla con «Demo» / «Modo demostración: no se guarda en tu cuenta». Se pierde al cerrar la app. Solo para revisar la UI. |

## 2. Contrato de guardados y colecciones

Interfaz: `lib/data/saved_models_repository.dart` → `SavedModelsRepository`.
Consumidor: `lib/ui/saved/saved_models_controller.dart` (`SavedModelsController`, una instancia
por app creada en `PersistentBottomBarScaffold` y expuesta con `SavedModelsScope`).

```dart
abstract class SavedModelsRepository {
  bool get isPersistent;   // true solo para la implementación Supabase
  bool get isDemo;
  Future<SavedModelsSnapshot> load(String userId);
  Future<void> saveModel(String userId, String buildId);
  Future<void> unsaveModel(String userId, String buildId);
  Future<SavedCollection> createCollection(String userId, String name);
  Future<void> deleteCollection(String userId, String collectionId);
  Future<void> setMembership(String userId,
      {required String buildId, required String collectionId, required bool member});
}
```

`SavedModelsSnapshot`: `savedBuildIds` (orden: más reciente primero) y `collections`
(`id`, `name`, `buildIds`). `userId` es `auth.users.id`; `buildId` es `builds.id` (uuid).

### Semántica obligatoria

1. **Propietario.** Todo se filtra por el usuario autenticado. El `userId` del cliente es
   informativo: RLS debe imponer `user_id = auth.uid()` en lectura y escritura.
2. **«Todos los guardados» no es una colección.** Es el conjunto de modelos guardados. No se puede borrar ni
   renombrar. No debe existir como fila de colección.
3. **Unicidad usuario/modelo.** `saveModel` es idempotente: guardar un modelo ya guardado
   termina con éxito y no duplica (clave única `(user_id, build_id)`).
4. **Varias colecciones por modelo.** Pertenencia con clave única
   `(collection_id, build_id)`. Marcar colecciones no duplica el modelo en Todos los guardados.
5. **Pertenencia requiere guardado.** `setMembership(member: true)` sobre un modelo no
   guardado debe fallar con un error comprensible (la UI solo lo permite tras guardar).
   **Y mismo propietario:** una pertenencia solo puede unir una colección y un modelo
   guardado del mismo usuario. Debe imponerlo la base de datos (claves foráneas compuestas
   o un mecanismo equivalente), no el cliente ni solo RLS: en PostgreSQL las comprobaciones
   de clave foránea se hacen fuera de la visibilidad de RLS, así que un `user_id` propio con
   el `collection_id` de otro usuario pasaría una FK simple aunque la fila quede oculta.
6. **`unsaveModel` quita también sus pertenencias**, de forma atómica.
7. **`deleteCollection` conserva los modelos en Todos los guardados** (solo borra la colección y sus
   pertenencias).
8. **Nombre de colección:** recortado, no vacío, máximo 60 caracteres (límite de la UI);
   se recomienda unicidad por usuario sin distinguir mayúsculas. La UI ya valida vacío y
   duplicado local, pero el servidor decide.
9. **Privadas.** No hay colecciones públicas, publicación, seguidores ni funciones sociales.
10. **Operaciones diferenciadas.** Guardar y organizar son llamadas separadas: un fallo al
    organizar no debe revertir un guardado previo.

### Comportamiento del cliente ante sesión y relectura

- Cada escritura confirmada se aplica al estado local y después se relee `load`. Si la
  relectura falla, la UI conserva lo confirmado y lo marca como «puede no estar al día» con
  «Reintentar»; nunca lo presenta como eliminado.
- Si la sesión cambia mientras una escritura está en vuelo, el cliente la termina con
  `StaleSessionException`: no la anuncia como éxito de la sesión nueva ni encadena otra
  escritura (p. ej. crear colección → pertenencia). El diálogo «Guardar en colección» se
  cierra si cambia la sesión que lo abrió. Es posible que la escritura llegara al servidor
  para la sesión anterior; el cliente no afirma lo contrario.

### Errores

- Lanzar `SavedModelsException(mensaje)` con texto para el usuario en español para errores
  esperables (nombre duplicado, colección inexistente, modelo no guardado).
- Cualquier otra excepción se muestra como «No se pudo completar la operación. Inténtalo de
  nuevo.» No se deben mostrar mensajes crudos de PostgREST ni datos de otros usuarios.
- `SavedModelsUnavailableException` queda reservada para «no conectado»; la implementación
  real no debe usarla.

### Conexión

`SavedModelsRepository.fromEnvironment()` devuelve `SupabaseSavedModelsRepository`
(`lib/data/supabase_saved_models_repository.dart`) en modo normal e
`InMemorySavedModelsRepository(demo: true)` con `AEDIFICA_SAVED_DEMO=true`. No se tocaron widgets
ni el controlador.

### Implementación (migración `20261117120000_11_saved_builds_and_collections.sql`)

Tablas (todas con RLS, `on delete cascade` desde `auth.users` y `builds`):

| Tabla | Clave | Notas |
|---|---|---|
| `saved_builds(user_id, build_id, created_at)` | PK `(user_id, build_id)` | «Todos los guardados». Guardar = `insert … on conflict do nothing`: no duplica ni cambia `created_at`. |
| `collections(id, user_id, name, created_at)` | PK `id`; `unique (id, user_id)`; índice único `(user_id, lower(name))` | Nombre sin espacios al inicio/fin (`[[:space:]]`), 1–60 caracteres (`char_length`). La unicidad sin mayúsculas es un índice único: vale también con inserciones concurrentes. |
| `collection_builds(user_id, collection_id, build_id, created_at)` | PK `(user_id, collection_id, build_id)` | FK `(collection_id, user_id) → collections(id, user_id)` y FK `(user_id, build_id) → saved_builds(user_id, build_id)`, ambas `on delete cascade`. |

- **Propietario fuera de RLS.** Las FK compuestas impiden unir una colección o un guardado de otro
  usuario aunque se conozca su UUID. `user_id` forma parte de la PK de `collection_builds` para que un
  `on conflict` solo pueda chocar con filas propias (sin oráculo sobre datos ajenos).
- **Grants mínimos.** `revoke all` a `public`, `anon` y `authenticated`; después `authenticated`
  recibe `select`, `delete` e `insert` **solo en las columnas que envía el cliente** (no puede elegir
  `id` ni `created_at`). **Sin `UPDATE`** (ni grant ni política): nada en la app renombra ni mueve
  filas. `anon` no tiene ningún privilegio.
- **RLS.** Políticas `select`/`insert`/`delete` `to authenticated` con `user_id = auth.uid()`
  (`using` o `with check` según la operación).
- **`saved_models_snapshot()`**: `security invoker`, `stable`, `search_path = ''`; `execute` solo para
  `authenticated`. Devuelve un único `jsonb` `{user_id, saved, collections:[{id, name, build_ids}]}`
  leído en una sola sentencia (instantánea coherente) y que `max_rows` (1000) de PostgREST no puede
  truncar. Orden: guardados del más reciente al más antiguo; colecciones de la más antigua a la más
  reciente (la UI agrega las nuevas al final); modelos de cada colección del más reciente al más
  antiguo. Desempates por id. Sin `auth.uid()` lanza `42501`.

Cliente (`SupabaseSavedModelsRepository`):

- Antes de cada petición exige una sesión cuyo usuario sea el `userId` recibido; si no, no envía nada.
  La instantánea se rechaza si su `user_id` no es el pedido. RLS sigue siendo la autoridad.
- `saveModel` / `setMembership(member: true)`: insert con `ignoreDuplicates`; si la respuesta llega
  vacía (ya existía) solo es éxito tras releer la fila propia. Una respuesta con otra fila, vacía sin
  confirmación, malformada o sin respuesta **nunca** es éxito.
- `unsaveModel`, `deleteCollection`, `setMembership(member: false)`: `delete` filtrado por `user_id`;
  son idempotentes (si ya no existía, el resultado buscado se cumple).
- Errores: `SavedModelsException` en español — nombre duplicado, vacío o largo (se cuentan puntos de
  código, como `char_length`), «Guarda el modelo primero.», «La colección ya no existe.» (también para
  una colección ajena), «Este modelo ya no está disponible.», sesión cambiada/expirada (401/403,
  `42501`, `PGRST3xx`) y «No se pudo confirmar el cambio…» cuando no hubo respuesta utilizable
  (red, tiempo agotado, estado de pasarela): la escritura pudo o no aplicarse. Nunca se reenvía sola
  ni se muestra texto del servidor.
- Tiempo límite: cada petición espera como máximo 15 s (`requestTimeout`). Sin él, una petición
  sin red esperaba el plazo de la plataforma (alrededor de un minuto en iOS, visto en el QA). Al
  agotarse, una lectura da «No se pudieron leer tus guardados.» y una escritura «No se pudo
  confirmar el cambio…», porque pudo llegar al servidor.
- Nombres únicos sin distinguir mayúsculas («casa» = «Casa» = «CASA», también «ñandú» = «ÑANDÚ»),
  pero **sí distinguen tildes**: «Cása» y «Casa» son nombres distintos. Es una decisión (Julio,
  18/11/2026): en español la tilde cambia la palabra («papa» y «papá»).

### Pruebas

Todo lo que necesita Supabase corre en un stack local **propio**: `project_id = aedifica-saved`,
API en 55321, base en 55322, resto en 553xx e inspector en 8183. El stack compartido
`aedifica-app` (543xx, el del `supabase/config.toml` versionado, que no se cambia) puede estar en
uso por otras sesiones. El helper `supabase/tests/saved_local_stack.sh` guarda un workdir durable
en `../aedifica-local/supabase-saved` (se puede cambiar con `AEDIFICA_SAVED_WORKDIR`). Su
`config.toml` se genera desde el versionado cambiando solo `project_id` y los puertos, y
`migrations/`, `tests/` y `seed.sql` son enlaces a este worktree. El helper usa el mismo
`--workdir` en `start`, `status`, `migration`, `test` y `stop`. Antes de cada uso comprueba que
los contenedores sean de ese proyecto (etiqueta `com.supabase.cli.project`), que estén en esos
puertos y que el API y la base de `supabase status` sean la misma instancia. La clave
publishable se carga solo en el entorno del proceso de prueba y nunca se imprime. Nunca para,
resetea ni consulta otros stacks.

```sh
bash supabase/tests/saved_local_stack.sh start        # prepara el workdir, exige puertos libres, arranca
bash supabase/tests/saved_local_stack.sh all          # verify, migrate, test-db, race, access, integration
bash supabase/tests/saved_local_stack.sh stop         # solo aedifica-saved; conserva el volumen
```

| Qué | Comando del helper |
|---|---|
| pgTAP (84 de este bloque, en `saved_collections_test.sql`): grants, RLS, A/B/anon con JWT reales, `user_id` falsificado, colección ajena por INSERT y UPDATE, modelo no guardado, duplicados, nombres límite/mayúsculas/acentos/espacios, cascadas, instantánea de 1501 modelos | `test-db` (toda la suite) |
| Carreras de dos sesiones (20 comprobaciones): nombres que difieren en mayúsculas, guardar dos veces, unsave ↔ pertenencia, borrar colección ↔ pertenencia | `race` |
| Corte y restauración de acceso (31), con fixture y rollback | `access` |
| Integración contra Supabase local con dos cuentas reales (4): persistencia desde un cliente y sesión nuevos, aislamiento, varias colecciones, errores de organización, controlador ante cambio de cuenta, instantánea de más de 1100 modelos | `integration`; sin el helper se omite, y se niega a usar un host que no sea local |
| Unitarias con HTTP falso (35): forma de las peticiones, respuestas vacías/ajenas/malformadas, errores, tiempo límite de lectura y de cada escritura, cambio de cuenta con escritura en vuelo y antes de la lectura de confirmación (A→B y cierre de sesión), relectura fallida, doble pulsación | `flutter test test/supabase_saved_models_repository_test.dart` (sin Supabase) |

Los scripts `race` y `access` exigen `AEDIFICA_DB_CONTAINER` y no tienen valor por defecto; el
helper les pasa `supabase_db_aedifica-saved`.

### Despliegue (migración 11 aplicada el 18/11/2026)

1. **Comparación previa.** Julio la verificó el 18/11/2026 en el SQL Editor: el remoto tenía aplicadas
   las migraciones 01–10 (`20260906064438`, `20260906064439`, `20260906064440`, `20260906064441`,
   `20260928033836`, `20261005014815`, `20261005042809`, `20261016040724`, `20261017120000` y
   `20261022120000`). Faltaba solo `20261117120000_11_saved_builds_and_collections.sql`.
2. **Conexión de la CLI.** Antes, `supabase migration list --linked` fallaba con HTTP 544 en
   `POST /v1/projects/<ref>/cli/login-role`, el endpoint de la API de gestión que crea un rol
   temporal de conexión, mientras el SQL Editor respondía bien. El 18/11 a las 21:16 el mismo
   endpoint respondió y la CLI conectó: el 544 fue transitorio del lado de Supabase, no de las
   credenciales ni de la configuración local. Para tener la migración 11 en local, el worktree
   `aedifica-app-saved` se vinculó con `supabase link` al mismo proyecto que `aedifica-app`
   (`supabase/.temp`, ignorado por git).
3. **Historial y dry-run** (CLI 2.116.0, desde `feat/saved-collections-backend` @ `caaed44`):
   `migration list --linked` mostró 01–10 en local y remoto, y la 11 solo en local.
   `db push --linked --dry-run` respondió «Would push: 20261117120000_11_saved_builds_and_collections.sql»,
   sin seeds ni roles. El archivo coincidía con HEAD y con PR #3 (sin cambios desde `4036d40`).
4. **Aplicado.** `supabase db push --linked` terminó el 2026-11-19 03:17:10 UTC con exit 0 y aplicó
   únicamente esa migración.
5. **Verificado en remoto** con `supabase db query --linked`, solo `SELECT` de catálogo:
   - El historial va de 01 a 11.
   - `saved_builds`, `collections` y `collection_builds` existen con RLS activa (sin *force*) y 0 filas.
   - `authenticated` tiene `SELECT` y `DELETE` de tabla, e `INSERT` solo en `saved_builds(user_id, build_id)`,
     `collections(user_id, name)` y `collection_builds(user_id, collection_id, build_id)`. No tiene `UPDATE`.
   - `anon` y `PUBLIC` no tienen ningún privilegio.
   - Hay 9 políticas `select`/`insert`/`delete` `to authenticated`.
   - Existen las FK compuestas `collection_builds_collection_fkey` y `collection_builds_saved_build_fkey`,
     los checks `collections_name_trimmed` y `collections_name_length`, `collections_id_user_id_key`
     y el índice único `(user_id, lower(name))`. La colación es ICU en_US.UTF-8: `lower` pasa «ÑANDÚ» a «ñandú» (no quita tildes).
   - `saved_models_snapshot()` es invoker y stable, con `search_path=""`; la ejecuta solo `authenticated`.
   - Por la API REST con la clave publishable como `anon`: lectura de las tablas, insert en
     `collections` y RPC de la instantánea devuelven 401/`42501`. `builds` sigue siendo público.
6. **Falta:**
   - integrar la app (PR #3);
   - el QA físico;
   - probar la escritura real como usuario autenticado en el remoto. Solo se probó en local; se
     cubre con el QA manual.

### Reversión sin borrar datos

- **App:** volver a `UnconnectedSavedModelsRepository` en `fromEnvironment()` (o revertir el commit
  del cliente). Los datos quedan en la base.
- **Acceso:** para cortar el acceso de los clientes sin perder filas, y para restablecerlo, hay dos
  bloques que solo cambian privilegios: no crean ni recrean tablas, índices, políticas ni la función.
  Se ejecutan como propietario y en una sola transacción:

  ```sh
  psql "$DB_URL" --single-transaction -v ON_ERROR_STOP=1 -f supabase/ops/saved_collections_revoke_access.sql
  psql "$DB_URL" --single-transaction -v ON_ERROR_STOP=1 -f supabase/ops/saved_collections_restore_access.sql
  ```

  El corte quita todo privilegio de tabla, columna y función a `public`, `anon` y `authenticated`.
  La restauración vuelve a otorgar exactamente lo de la migración: `select`/`delete` de tabla,
  `insert` solo en las columnas del cliente, sin `update`, y `execute` solo para `authenticated`.
  Se puede repetir. **No** se deben volver a ejecutar secciones de la migración: la sección 6 usa
  `create function` sin `or replace` y falla porque la función ya existe.
  `supabase/tests/saved_collections_access.sh` ejecuta esos mismos dos archivos dentro de una
  transacción con rollback (31 comprobaciones). Verifica que el corte deniega, que las filas se
  conservan y que tras la restauración las ACL de tabla, columna y función son idénticas a las
  de la migración.
- **No** hacer `drop table`: borraría los guardados de los usuarios. Si alguna vez se decide
  retirar el esquema, antes exportar las tres tablas (`pg_dump --data-only -t …`).

### QA manual en Android e iOS (iOS hecho; Android pendiente)

La migración ya está aplicada en el proyecto remoto. Hay una build release de iOS de esta rama, en
modo normal y firmada con el equipo `43K29PL2JR`: `build/ios/iphoneos/Runner.app` en
`aedifica-app-saved`, compilada el 18/11/2026 desde `caaed44` con
`--dart-define-from-file=../aedifica-app/config/flutter_env.local.json` (por referencia, sin copiar).
**No se instaló:** el iPhone 17 Pro aparecía emparejado pero `unavailable`, sin cable ni red.
Para instalarla con el teléfono desbloqueado y conectado por cable:

```sh
cd /Users/juliodelvalle/Desktop/TESIS/aedifica-app-saved
xcrun devicectl device install app --device 533FDF0E-569C-5A15-860F-9821B48F1410 build/ios/iphoneos/Runner.app
# o reconstruir e instalar en un paso:
flutter run --release --dart-define-from-file=/Users/juliodelvalle/Desktop/TESIS/aedifica-app/config/flutter_env.local.json
```

Es la versión normal: no se debe pasar `AEDIFICA_SAVED_DEMO`, y no debe aparecer la etiqueta «Demo».
En Android: `flutter run --release --dart-define-from-file=…` con el teléfono conectado.

Con una build que apunte al proyecto donde se aplicó la migración:

1. Cuenta A: guardar dos modelos desde el detalle → aparecen en Construir → Guardados, el más
   reciente primero; pulsar dos veces rápido «Guardar» no duplica.
2. Cerrar la app por completo y reabrir → siguen guardados.
3. Crear «Casa» y «Jardín» desde «Guardar en colección»; poner un modelo en ambas; intentar «casa»
   → «Ya tienes una colección con ese nombre.»; nombre de solo espacios → error.
4. Quitar un modelo que está en colecciones → confirma «También se quitará de N colecciones»; tras
   quitarlo desaparece de las dos y las colecciones siguen.
5. Borrar una colección → sus modelos siguen en «Todos los guardados».
6. Cerrar sesión e iniciar con la cuenta B → no ve nada de A; con el selector abierto, cambiar de
   cuenta lo cierra.
7. Modo avión: guardar → error, el modelo no aparece como guardado; reactivar red y «Reintentar».
   Con red, cortar la red justo tras guardar: lo confirmado se mantiene y se marca
   «puede no estar al día».
8. Volver a A → todo lo de A sigue igual.
9. Durante todo el recorrido no aparecen «Demo» ni «Guardados todavía no está conectado».
10. En «Nueva colección», provocar un error (solo espacios), pulsar «Volver» o «Cancelar» y volver
    a entrar → el campo está vacío y sin error.

**Resultado en iPhone 17 Pro (iOS 27.2), 18/11/2026**, build release normal de `aae31a2` contra el
proyecto remoto, con `flutter run --release`:

| Paso | Resultado |
|---|---|
| 1, 2, 4, 5, 6, 8, 9 | Correctos |
| 3 | Correcto. «Cása» se acepta junto a «Casa»: es lo esperado (las tildes distinguen nombres). **Fallo:** tras un error, «Volver» y entrar otra vez a «Nueva colección» conservaba el texto anterior. Corregido; se agregó el paso 10. |
| 7 | Correcto en el resultado, pero la app giraba alrededor de 1 minuto antes del error. Corregido con el tiempo límite de 15 s. Los toasts usan el color negro del tema para todo; los colores por tipo (error, advertencia, información) quedan para una tarea de UI aparte, porque el tema es compartido por toda la app. |

Repetir en iPhone los pasos 3, 7 y 10 con la build nueva. Android sigue pendiente (pasos 1–10).

### Esquema orientativo original (conservado como referencia; ver «Implementación»)

- `saved_builds(user_id uuid → auth.users, build_id uuid → builds, created_at, unique(user_id, build_id))`
- `collections(id uuid, user_id uuid, name text check (length(trim(name)) between 1 and 60), created_at)`
- `collections` además con `unique (id, user_id)`, para poder referenciar la pareja.
- `collection_builds(collection_id uuid not null, build_id uuid not null, user_id uuid not null, created_at, unique(collection_id, build_id))` con:
  - FK `(collection_id, user_id) → collections(id, user_id) on delete cascade`: la colección
    debe ser del mismo propietario que la pertenencia;
  - FK `(user_id, build_id) → saved_builds(user_id, build_id) on delete cascade`: el modelo
    debe estar guardado por ese mismo usuario; quitarlo de guardados borra sus pertenencias;
  - borrar una colección borra sus pertenencias y conserva `saved_builds`.
  Una alternativa equivalente (p. ej. triggers) solo es válida si garantiza estas mismas
  invariantes en la base de datos, también bajo concurrencia.
- RLS en las tres tablas: `select`/`delete` con `using (user_id = auth.uid())`;
  `insert` con `with check (user_id = auth.uid())`; `update` con `using` **y** `with check`
  sobre `user_id = auth.uid()` (las FK compuestas mantienen el vínculo de propietario
  también en los `UPDATE`).
- Pruebas SQL esperadas: A no puede insertar ni actualizar una pertenencia que apunte a una
  colección de B aunque conozca su UUID; no se puede asociar un modelo no guardado; quitar
  de guardados borra sus pertenencias; borrar una colección conserva `saved_builds`.
  Referencia: PostgreSQL 17, *Row Security Policies* (las comprobaciones de integridad
  referencial no están sujetas a RLS).
- `load` puede resolverse con dos consultas (guardados + colecciones con pertenencias embebidas)
  o con una RPC de solo lectura.

## 3. Contrato de temáticas

Interfaz: `lib/data/build_theme_repository.dart` → `BuildThemeRepository`.

```dart
abstract class BuildThemeRepository {
  bool get isProvisional;
  Future<List<BuildTheme>> listThemes(); // BuildTheme(id, name, buildIds)
}
```

- Un modelo puede pertenecer a varias temáticas.
- Lectura pública (el catálogo no requiere sesión).
- Orden de temáticas y de modelos dentro de cada una: el que devuelva el backend.
- La UI oculta temáticas sin modelos; no hay que crear filas vacías.
- Temáticas iniciales previstas: Naturaleza, Animales, Objetos, Letras y números.
- Imagen de la tarjeta: hoy se usa la portada del primer modelo; si el backend añade una
  portada propia, ampliar `BuildTheme` con `coverImagePath`.

Esquema orientativo: `themes(id, slug, name, sort_order)` y
`theme_builds(theme_id, build_id, sort_order, unique(theme_id, build_id))`, lectura pública,
escritura solo por administración.

Conexión: pasar la implementación Supabase en `BuildPage` en lugar de
`ProvisionalBuildThemeRepository` (o crear un `fromEnvironment` análogo).

## 4. Pendiente para declarar el flujo terminado

1. ~~Implementación Supabase de `SavedModelsRepository` + migraciones + RLS + pruebas SQL de
   aislamiento entre usuarios y de borrado consistente.~~ Hecho el 17/11/2026 (§2), en revisión.
2. Implementación Supabase de `BuildThemeRepository` y carga de asignaciones reales.
3. ~~Pruebas de integración de Guardados contra el backend local.~~ Hecho (§2 «Pruebas»).
4. ~~Despliegue de la migración 11 en el proyecto remoto (§2 «Despliegue»).~~ Hecho el 18/11/2026.
5. Revisión manual en Android e iOS de guardar, organizar, quitar y borrar colecciones (§2 «QA manual»). iOS hecho el 18/11/2026 (repetir 3, 7 y 10 tras los arreglos); Android pendiente.
