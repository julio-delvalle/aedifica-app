# Aedifica — Bitácora del proyecto

Registro compartido consolidado el 17 de noviembre de 2026, America/Guatemala.

## 18/11/2026 — Guardados: QA completo y merge del PR #3

- **iPhone**, con la build de `675b944`: pasos 3, 7 y 10 correctos. En modo avión, el error aparece de inmediato.
- **Android**, pasos 1–10: correctos.
- El PR #3 se integra en `main`. Julio aprobó cerrar la tarea M2 (6hw2F93mcj4JphQf) en Todoist.
- **Pendiente aparte, tarea de UI:** colores de toast por tipo: rojo para error, amarillo para advertencia y negro para información. Hoy todos salen del mismo `snackBarTheme` de Grafito.

## 18/11/2026 — Guardados: QA en iPhone y dos arreglos

- QA en iPhone 17 Pro con la build release normal contra el remoto: los 9 pasos dieron el resultado esperado. Con eso queda probada también la escritura autenticada real en el remoto.
- Arreglos:
  - «Nueva colección» conservaba el nombre escrito tras «Volver» o «Cancelar». Ahora se limpia. Prueba de widget nueva, que falla sin el arreglo.
  - En modo avión, guardar giraba alrededor de 1 minuto. Ahora cada petición tiene un límite de 15 s, y una escritura que lo agota se informa como no confirmada. 3 pruebas unitarias nuevas.
- Decisiones de Julio:
  - los nombres de colección distinguen tildes («Cása» ≠ «Casa»); se corrigió la documentación, que decía que se plegaban;
  - los colores de toast por tipo quedan como tarea de UI aparte.
- Resultados: Flutter 376 en verde y 4 omitidas; `flutter analyze` con los mismos 9 avisos *info*.
- Pendiente: repetir en iPhone los pasos 3, 7 y 10; QA en Android; merge del PR #3.

## 18/11/2026 — Guardados: migración 11 desplegada en remoto; QA físico pendiente

- La CLI conectó al proyecto remoto. El HTTP 544 anterior en `cli/login-role` fue transitorio del lado de Supabase; esta vez el endpoint respondió. Para usar la rama con la migración 11, el worktree `aedifica-app-saved` se vinculó al mismo proyecto que `aedifica-app` (`supabase/.temp`, ignorado por git).
- `migration list --linked`: 01–10 en local y remoto, la 11 solo en local. `db push --dry-run`: solo la 11, sin seeds ni roles.
- **Se aplicó `20261117120000_11_saved_builds_and_collections.sql`** el 18/11 a las 21:17 (2026-11-19 03:17:10 UTC), desde `caaed44`. Detalle de la verificación en [ui-backend-handoff.md](ui-backend-handoff.md) §2 «Despliegue»:
  - historial de 01 a 11;
  - las 3 tablas con RLS y 0 filas;
  - permisos sin UPDATE y `anon` sin acceso, comprobado también por REST (401/42501);
  - la función invoker con `search_path` vacío.
- Se compiló una build release de iOS en modo normal y firmada. **No se instaló:** el iPhone aparecía `unavailable`. El comando de instalación y los pasos de QA están en el handoff.
- Pendiente:
  - QA físico en iOS y Android;
  - escritura real autenticada contra el remoto (se cubre con el QA);
  - merge del PR #3.
  La tarea de Todoist sigue abierta.

## 18/11/2026 — Guardados: correcciones de revisión G1–G3 (local, en revisión)

Misma rama local `feat/saved-collections-backend`, sin push, PR, merge ni despliegue.

- G1: la lectura de confirmación tras un guardado o una pertenencia que ya existían vuelve a comprobar la sesión antes de enviarse. Se agregaron 4 pruebas deterministas (A→B y cierre de sesión, para guardar y para organizar).
- G2: el corte y la restauración de acceso ahora son bloques que solo tocan privilegios (`supabase/ops/`), sin recrear la función. Se probaron con fixture y rollback (31 comprobaciones).
- G3: el stack aislado `aedifica-saved` tiene una receta durable con `--workdir` fijo y verificación de identidad (`supabase/tests/saved_local_stack.sh`). El `config.toml` versionado no cambió.
- Resultados: Flutter 372 en verde y 4 omitidas, pgTAP 237, carreras 20/20, acceso 31/31 e integración 4/4 en el stack propio.
- La comparación de migraciones con el remoto volvió a ser denegada por los permisos de la sesión. Queda pendiente para Julio: `supabase migration list --linked` desde `aedifica-app`.
- Comparación remota verificada por Julio en el SQL Editor: el remoto tiene aplicadas las migraciones 01–10 (de `20260906064438` a `20261022120000`) y falta solo la `20261117120000` (migración 11). `supabase migration list --linked` falló con HTTP 544 en *login-role*, mientras que el SQL Editor respondió correctamente. La migración 11 sigue sin desplegar.
- La rama se publicó en GitHub y se abrió un PR hacia `main`, sin merge. Siguen pendientes el despliegue de la migración 11 y el QA físico en Android e iOS. La tarea de Todoist sigue abierta.

## 17/11/2026 — Guardados y colecciones con backend Supabase (local, en revisión)

Tarea 6hw2F93mcj4JphQf (M2). Implementado en el worktree `aedifica-app-saved`, rama local `feat/saved-collections-backend` sobre `origin/main` @ 9a77411. Sin push, PR, merge ni despliegue remoto.

- Migración aditiva 11: `saved_builds`, `collections`, `collection_builds`, FK compuestas de propietario, nombres únicos sin distinguir mayúsculas, grants sin UPDATE y la función de lectura `saved_models_snapshot()`. Detalle, despliegue, reversión sin borrar datos y QA manual en [ui-backend-handoff.md](ui-backend-handoff.md) §2.
- La app usa `SupabaseSavedModelsRepository` en modo normal; el modo demo con `AEDIFICA_SAVED_DEMO=true` se conserva.
- Verificado en una instancia Supabase local propia (`project_id` y puertos distintos, para no interferir con el stack compartido `aedifica-app`): pgTAP 237/237 (84 nuevas), 20 comprobaciones de carreras de dos sesiones, Flutter 368 en verde y 4 omitidas (la integración sin variables; 4/4 en verde al ejecutarla contra Supabase local con dos cuentas reales). Builds debug de Android e iOS (sin firma) compiladas.
- Pendiente: comparar y desplegar la migración en remoto, QA en Android e iOS físicos y temáticas (6hw2F92WH5jxq9V7, sin cambios). No se probó en dispositivo.

## 17/11/2026 — Traspaso del clasificador físico a otro chat

Julio pidió registrar las compras y el diseño del mecanismo con banda y dos V, y generar un handoff para continuar esa construcción en otro chat. Se documenta como experimental y pendiente de pruebas. El Scope v2 conserva el clasificador asistido individual como mínimo y la prioridad del 17/11 es diagnosticar y mejorar CV.

El [handoff del clasificador](handoffs/clasificador-fisico-banda-dos-v-2026-11-17.md) contiene inventario por compra, estado real de componentes, materiales pendientes, alimentación, GPIO, secuencia, pruebas, esfuerzo y mensaje para retomar.

### Compras registradas

- Steren Escala, 15/11 — un MOT-122 para banda, un ARD-400, un ARD-377 reflectivo, un portapilas de dos AA y su broche.
- Materiales, 15/11 — tríptico de cartón corrugado blanco interior, cartulina blanca, tubos plásticos de juguete, pistola de silicona y tijera. Dimensiones reales y cantidad de tubos por medir.
- C&D San Pedro Sula, 16/11 — dos vibradores con contrapeso de fábrica y dos módulos TB6612FNG. Julio leyó 6612FNG en el chip y confirmó la referencia SPSE3L3C1. Los componentes permanecían sellados y no se pudieron probar en tienda.
- Equipo previo — ESP32-CAM de 2024/OV2640, kit nuevo con base USB cuya cámara se identificó después como GC2145, dos SG90, servo antiguo de tipo pendiente, fuente HWD-0525 5 V/2.5 A, probador, PCT, cables USB/Dupont/cobre, capacitores, multímetro, protoboard y AA. Inventario detallado y procedencia en el handoff.
- No consta compra de resortes, rodamientos, ejes adicionales, barrera IR, cautín, regulador de motores o cámara nueva.

### Diseño acordado y comprobaciones pendientes

La V1 y V2 irán sobre resortes y entregarán tandas cortas a una banda blanca. La banda avanzará por etapas y se detendrá para capturar con cámara fija. El servo orientará la canaleta antes de descargar. La compuerta con servo de alimentación se retiró de la primera prueba. Una V por sí sola no garantiza separación individual ni permite asumir que se puede volcar una bolsa completa.

Dos TB6612FNG ofrecen cuatro canales y se asignarán banda, V1 y V2, quedando uno libre. La primera prueba se hará a 3 V por motor. La alimentación integrada, el arranque simultáneo, el mapa de GPIO y el circuito del sensor requieren validación. El anuncio del vibrador mezcla 6 V con rango 1.5–3 V. Se adoptó 3 V como inicio conservador de prueba.

El ARD-400 no se abrió en la tienda y el encaje con MOT-122 se estimó de palabra. No hay mediciones de eje, acople o relación de transmisión. El ARD-377 requiere calibración con banda vacía y piezas de distintos colores. El sensor KY-032 ofrecido es reflectivo y su compra no se confirmó.

No se registraron aquí montajes, pruebas eléctricas, capturas nuevas ni validación end-to-end. La foto del motor confirma forma y contrapeso, sin demostrar fuerza suficiente para la V.

### Software, prioridades y coordinación

- Remoto de la app verificado con GitHub antes de este cambio documental — main 54a6a2e4de964fdac4ebe2ecd3513f73472c6154. Incluye UI Grafito y la integración histórica /13. El estado del firmware y los cambios locales de la Mac no se inspeccionaron.
- Guardados y colecciones siguen pendientes en modo normal. Contrato actual en [ui-backend-handoff.md](ui-backend-handoff.md). Temáticas siguen provisionales. Ambas tareas permanecen abiertas P3.
- La decisión del 17/11 prioriza evaluación CV después de la reunión con Luis Leal. La auditoría, dataset fijo, curvas train/val y evaluación COCO tienen tareas separadas. No concluir overfitting ni entrenar sin evidencia.
- Las 50 capturas siguen pendientes de un reporte final. QA Grafito Android también está abierto. Las pruebas históricas de cámara/inferencia Android no equivalen al QA completo de la UI rediseñada.
- La revisión de exposición de clave Roboflow está abierta P1. Requiere panel/permisos y prueba coordinada de app/herramientas después de cualquier rotación. No almacenar valores de claves.
- El chat actual queda disponible para retomar Guardados u otro pendiente acordado con Julio, coordinando el bloque CV y la construcción física. No se inició implementación backend en esta actualización.

### Tareas de referencia

| Tarea | ID | Estado consultado |
| --- | --- | --- |
| Banda por etapas | 6hvV7hm4QGGX9MXf | Abierta P3 |
| 50 capturas | 6hvV7hfvJfrJ4CC7 | Abierta P1 |
| Unknown | 6hM59fwj2f7Vr3xf | Abierta P1 |
| Guardados y colecciones | 6hw2F93mcj4JphQf | Abierta P3 |
| Temáticas | 6hw2F92WH5jxq9V7 | Abierta P3 |
| QA Grafito Android físico | 6hw3FhhR6PmFRP37 | Abierta P2 |
| Exposición clave Roboflow | 6hx8RV9vwppqc727 | Abierta P1 |
| Auditoría CV | 6j3F78GMjPcGHpv7 | Abierta P1 |
| Comparar ESP32/móvil | 6j3F78JHcJVgXcG7 | Abierta P2 |

## Historial relacionado

La bitácora previa del proyecto es Aedifica_M4_Status_2026-10-22.md, actualizada históricamente hasta el 24/10 y ampliada con este registro. Conserva pruebas móviles y compras de octubre como antecedentes fechados. Los handoffs de cada bloque complementan este índice. La evaluación CV del 17/11 está en Aedifica_M4_Handoff_CV_Evaluacion_2026-11-17.md.

La documentación refleja reportes de Julio, fotografías y lecturas remotas. Las pruebas y builds históricas reportadas por Claude se mantienen como tales, sin afirmar que se ejecutaron nuevamente en esta sesión.
