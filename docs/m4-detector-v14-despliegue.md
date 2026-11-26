# Despliegue de aedifica/14 (M4)

Rama `feat/detector-v14`, PR #4. Builds instaladas desde `7c0f991`. Detector:
- endpoint: `https://serverless.roboflow.com/aedifica/14`;
- modelo servido: `jdelvallegalileo/aedifica-14-yolo26l-t1`.

/14 remoto mejora frente a /13 remoto, pero **no** pasó la equivalencia con Colab. Las cifras de Colab y las del servicio no se presentan como equivalentes.

## Fixtures reales de /14

- [x] **Agregados** en `test/fixtures/roboflow_aedifica14/`. Las respuestas que guardó el notebook (`candidato_final_v14/publicacion_*`) no estaban accesibles, así que se usaron 3 peticiones nuevas a /14, autorizadas por el usuario, con imágenes locales:
  - **IMG_0906:** 0 cajas.
  - **IMG_0885:** 1 × 0/3003.
  - **val 3040_61:** 18 cajas, 6 de cada clase.
- Las tres devolvieron `jdelvallegalileo/aedifica-14-yolo26l-t1`. Se guardaron sin modificar, con su SHA-256 y procedencia en el README, y se revisaron en busca de secretos.
- Ya no se usan respuestas de /13 con el alias sustituido.

## A. Comprobaciones automatizadas

### Antes de migrar (2026-11-26, CLI 2.116.0)

- **Proyecto vinculado:** `vtpwtwdesevdvmhvryzp` («aedifica», ACTIVE_HEALTHY). Es el mismo de `SUPABASE_URL` en las builds.
- **`migration list --linked`:** 01–11 aplicadas en local y remoto; `20261125120000` solo en local.
- **`db push --linked --dry-run`:** solo `20261125120000_12_register_aedifica_14_detector.sql`, sin seeds ni roles.
- **Instantánea con `SELECT`:**
  - /11, /12 inactivos; /13 activo (`cc924e29…`);
  - 215 detecciones y 47 movimientos de inventario;
  - 26 escaneos pendientes: 3 de /11, 17 de /12, 6 de /13.

### Migración

- **`supabase db push --linked`:** ejecutado de 04:18:51 a 04:18:57 UTC.
  - Aplicó solo la 12 (`seeds: []`, `roles: []`).
  - Sin `db reset`, sin seeds y sin otras migraciones.

### Después de migrar (`SELECT`, comparado con la instantánea)

| Comprobación | Resultado |
|---|---|
| Modelos activos | 1: /14 (`88c3e708…`) |
| Clases de /14 | 0/3003, 1/3001, 2/3040 |
| /11, /12, /13 | Mismos uuid y clases; /13 pasó a inactivo |
| Escaneos por modelo y estado | Iguales; 26 pendientes |
| Hash de `scans` y `detections` | Iguales (`8cbdb943…`, `7f1e8690…`); 215 detecciones |
| Hash de `user_inventory`; movimientos de inventario | Iguales (`2298439a…`); 47 |
| `migration list` | `20261125120000` en local y remoto |

### Builds e instalación

- **iPhone 17 Pro (iOS 27.2.1):**
  - `Runner.app` release, firmada con el equipo `43K29PL2JR`;
  - instalada con `devicectl device install app` sobre la app existente (`com.juliodelvalle.aedifica`), sin desinstalar.
- **Samsung SM-G780G** (`RF8R711SZAV`): APK `app-release.apk`, SHA-256 `00dc081d…1996`.
  - Instalada con `adb install -r` sobre `com.example.camera_test_app` existente: «Success».
  - `firstInstallTime` sigue en 2026-08-29, así que no se desinstaló y se conservan los datos; `lastUpdateTime` 2026-11-25 22:30:17.

### Servidor después de la QA en iPhone (`SELECT`)

- Un escaneo /13 creado el 2026-10-23 pasó a `confirmed` después de la migración.
- Un escaneo /14 nuevo se creó y confirmó a las 04:27:51 UTC.
- Pendientes: de 26 a 25; ningún otro cambio de estado.

### Servidor después de la QA en Samsung (`SELECT`)

- Desde la migración se confirmaron 2 escaneos /13 anteriores; el último a las 04:32:21 UTC.
- Se crearon y confirmaron 2 escaneos /14 nuevos, uno por teléfono; el último a las 04:34:28 UTC.
- Pendientes: 24. Un solo modelo activo: /14.

### Fixtures y pruebas (2026-11-26)

- **Peticiones a /14:** 3 de las 3 autorizadas, de 04:39:17 a 04:39:34 UTC, todas HTTP 200; unos 8.5 s cada una.
- **Pruebas:**
  - `flutter analyze`: los mismos 9 infos de antes;
  - `flutter test`: 397 pasan, 4 omitidas;
  - las pruebas de detector, cliente y revisión se ejecutaron con salida de red bloqueada (`sandbox-exec`, solo localhost): 65 pasan. En el mismo sandbox, curl a Roboflow falla.
- No se repitió la migración ni se reinstalaron las apps: solo cambian fixtures, pruebas y documentación.

## B. Comprobaciones manuales (las hace el usuario)

### iPhone

El usuario informó las seis pruebas como completadas, sin observaciones: «Listo las 6 pruebas en iphone».

| # | Prueba | Resultado |
|---|---|---|
| 1 | La sesión se conserva al abrir la app | Correcta (informada por el usuario) |
| 2 | Escaneo /13 pendiente: se revisa y se confirma una vez | Correcta (informada por el usuario) |
| 3 | Escaneo nuevo con /14: analizar, revisar, agregar al inventario | Correcta (informada por el usuario) |
| 4 | El inventario refleja solo lo confirmado | Correcta (informada por el usuario) |
| 5 | Escaneo rápido: cuenta piezas | Correcta (informada por el usuario) |
| 6 | Sin red: error claro, nada aplicado | Correcta (informada por el usuario) |

### Samsung

El usuario informó las seis pruebas como completadas, sin observaciones: «Listo las 6 pruebas en el samsung».

| # | Prueba | Resultado |
|---|---|---|
| 1 | La sesión se conserva al abrir la app | Correcta (informada por el usuario) |
| 2 | Escaneo /13 pendiente: se revisa y se confirma una vez | Correcta (informada por el usuario) |
| 3 | Escaneo nuevo con /14: analizar, revisar, agregar al inventario | Correcta (informada por el usuario) |
| 4 | El inventario refleja solo lo confirmado | Correcta (informada por el usuario) |
| 5 | Escaneo rápido: cuenta piezas | Correcta (informada por el usuario) |
| 6 | Sin red: error claro, nada aplicado | Correcta (informada por el usuario) |
