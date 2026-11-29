# Aedifica

App móvil (Flutter, Android e iOS) que lleva el inventario de piezas LEGO de cada usuario. Detecta piezas en una foto, las agrega al inventario después de una revisión humana e indica qué construcciones del catálogo se pueden armar con ellas.

## Funcionalidades

- **Cuenta:** registro e inicio de sesión con Supabase Auth. Cada usuario ve solo sus datos (RLS).
- **Escaneo con revisión:** se toma o elige una foto, el detector propone una caja por pieza y el usuario acepta, corrige o rechaza cada una.
  - Solo al confirmar se suman las piezas al inventario, una única vez aunque se reintente.
  - Los escaneos sin terminar quedan en «Escaneos pendientes».
- **Escaneo rápido:** cuenta las piezas de una foto y muestra qué construcciones alcanzan, sin tocar el inventario.
- **Inventario:** cantidades por pieza, ajuste manual y deshacer el último movimiento. Cada cambio queda registrado en el historial de movimientos.
- **Construir:** catálogo de construcciones con instrucciones en PDF, cobertura con el inventario actual, y «Guardados» con colecciones privadas.
- **Apariencia:** tema «Grafito» claro y oscuro.

## Arquitectura

```
lib/
  config/   AppConfig: valores de compilación (--dart-define)
  data/     repositorios y clientes: Supabase (catálogo, inventario, escaneos,
            guardados) y el detector de Roboflow
  ui/       pantallas por área: home, scan, inventory, build, saved, profile, theme
supabase/
  migrations/  esquema, RLS, RPCs y registro de detectores (01–12)
  seed.sql     catálogo inicial y detectores para instalaciones locales
  tests/       pgTAP (`*.sql`) y scripts de transición en stacks aislados (`*.sh`)
test/          pruebas de Flutter, sin red; fixtures reales en test/fixtures
docs/          arquitectura, bitácora y registros de despliegue
hardware/      clasificador físico (ESP32-CAM + servo), separado de Flutter; ver hardware/README.md
```

- **Backend:** Supabase con PostgreSQL, Auth y Storage.
  - Las escrituras sensibles pasan por RPC transaccionales: `create_scan`, `confirm_scan` y `reverse_inventory_transaction`.
  - Ver `docs/Aedifica_M2.1b_Backend_Architecture.md`.
- **Detector:** Roboflow serverless `aedifica/14` (YOLO26l), con tres clases: 0 = 3003, 1 = 3001, 2 = 3040.
  - La app solo guarda respuestas del modelo servido esperado y valida cada caja.
  - El mapeo de clases a piezas vive en `public.detector_classes`.
  - Los escaneos hechos con detectores anteriores conservan su modelo.
  - Ver `docs/m4-detector-v14-despliegue.md`.

## Configuración

Copiar `config/flutter_env.example.json` a `config/flutter_env.local.json` y completar los valores. Ese archivo está en `.gitignore` y nunca se versiona.

| Clave | Uso |
|---|---|
| `SUPABASE_URL` | URL del proyecto Supabase |
| `SUPABASE_PUBLISHABLE_KEY` | Clave publicable (no la `service_role`) |
| `ROBOFLOW_API_KEY` | Clave de inferencia de Roboflow |

Requisitos: Flutter con Dart ≥ 3.5.3, Xcode para iOS, Android SDK para Android y, para el backend local, Docker con la CLI de Supabase.

## Ejecución

```sh
flutter pub get
flutter run --release --dart-define-from-file=config/flutter_env.local.json
flutter build apk --release --dart-define-from-file=config/flutter_env.local.json   # Android
flutter build ios --release --dart-define-from-file=config/flutter_env.local.json   # iOS
```

Para actualizar una app instalada sin perder datos:
- **Android:** `adb install -r build/app/outputs/flutter-apk/app-release.apk`
- **iOS:** `xcrun devicectl device install app --device <id> build/ios/iphoneos/Runner.app`

## Pruebas

```sh
flutter analyze
flutter test                         # sin red: el detector y Supabase se simulan
supabase test db --local             # pgTAP, contra un stack local
bash supabase/tests/m4_detector_v14_transition.sh   # stack desechable con puertos propios
```

Las migraciones remotas se aplican con `supabase db push --linked`, después de revisar `supabase migration list --linked` y `--dry-run`. Nunca se usa `db reset` contra el proyecto remoto.

## Limitaciones

- **Tres piezas:** el detector reconoce solo 3001, 3003 y 3040. No rechaza piezas desconocidas: una pieza fuera de clase puede aparecer como una de las tres, y por eso existe la revisión humana.
- **Confianza:** el umbral de 0.5 es provisional, no está calibrado.
- **/14 remoto y Colab:** /14 remoto mejora frente a /13, pero no es equivalente a la evaluación en Colab. Las cifras de uno y otro no son intercambiables.
- **Red:** se necesita conexión para detectar, guardar y confirmar.
- **Clave de Roboflow:** va dentro del binario (`--dart-define`), así que cualquiera con acceso a la app puede extraerla. Para un uso público debería pasar por un backend.
- **Android:** la build release se firma con la clave de depuración y conserva el identificador `com.example.camera_test_app`. Sirve para instalar en equipos propios, no para publicar en una tienda.
- **Plataformas:** la web y el escritorio no están soportados ni probados.
