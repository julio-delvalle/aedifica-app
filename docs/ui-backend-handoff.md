# Aedifica — Traspaso UI → backend (Guardados, colecciones y temáticas)

Rama: `feat/ui-graphite` (worktree `aedifica-app-ui`), basada en `feat/m4-vision-prep` @ `c49fa07`.
Fecha: 3 de noviembre de 2026.

Este documento describe lo que la UI Grafito **espera** del backend para Guardados,
colecciones y temáticas. En esta rama **no existe persistencia** para ninguna de las tres:
no hay tablas, RLS, migraciones ni funciones remotas. Los nombres de tablas propuestos más
abajo son orientativos y no sustituyen la inspección del esquema real.

## 1. Estado actual

| Área | UI | Datos |
|---|---|---|
| Guardar / Guardado en el detalle | Terminada | **Sin backend.** El repositorio por defecto falla siempre con `SavedModelsUnavailableException`; la UI muestra «Guardados todavía no está conectado a tu cuenta. No se guardó nada.» y nunca presenta el modelo como guardado. |
| «Guardar en colección» (selector, nueva colección, quitar) | Terminada | Sin backend (mismo repositorio). |
| Construir → Guardados (Todos los guardados + colecciones) | Terminada | Sin backend: muestra el estado «Guardados todavía no está conectado». |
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
6. **`unsaveModel` quita también sus pertenencias**, de forma atómica.
7. **`deleteCollection` conserva los modelos en Todos los guardados** (solo borra la colección y sus
   pertenencias).
8. **Nombre de colección:** recortado, no vacío, máximo 60 caracteres (límite de la UI);
   se recomienda unicidad por usuario sin distinguir mayúsculas. La UI ya valida vacío y
   duplicado local, pero el servidor decide.
9. **Privadas.** No hay colecciones públicas, publicación, seguidores ni funciones sociales.
10. **Operaciones diferenciadas.** Guardar y organizar son llamadas separadas: un fallo al
    organizar no debe revertir un guardado previo.

### Errores

- Lanzar `SavedModelsException(mensaje)` con texto para el usuario en español para errores
  esperables (nombre duplicado, colección inexistente, modelo no guardado).
- Cualquier otra excepción se muestra como «No se pudo completar la operación. Inténtalo de
  nuevo.» No se deben mostrar mensajes crudos de PostgREST ni datos de otros usuarios.
- `SavedModelsUnavailableException` queda reservada para «no conectado»; la implementación
  real no debe usarla.

### Conexión

Sustituir el cuerpo de `SavedModelsRepository.fromEnvironment()` para devolver la
implementación Supabase (manteniendo el modo demo explícito). No hace falta tocar widgets.

### Esquema orientativo (a validar en la sesión de backend)

- `saved_builds(user_id uuid → auth.users, build_id uuid → builds, created_at, unique(user_id, build_id))`
- `collections(id uuid, user_id uuid, name text check (length(trim(name)) between 1 and 60), created_at)`
- `collection_builds(collection_id uuid → collections on delete cascade, build_id uuid, user_id uuid, created_at, unique(collection_id, build_id))`, con FK compuesta o trigger que exija que `(user_id, build_id)` exista en `saved_builds` y borrado en cascada al quitar de guardados.
- RLS en las tres tablas: `select/insert/update/delete` solo cuando `user_id = auth.uid()`.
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

1. Implementación Supabase de `SavedModelsRepository` + migraciones + RLS + pruebas SQL de
   aislamiento entre usuarios y de borrado consistente.
2. Implementación Supabase de `BuildThemeRepository` y carga de asignaciones reales.
3. Pruebas de integración contra el backend local (las actuales usan fakes en memoria).
4. Revisión manual en Android e iOS de guardar, organizar, quitar y borrar colecciones.
