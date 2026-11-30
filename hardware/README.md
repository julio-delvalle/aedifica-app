# Aedifica: hardware del clasificador (ESP32-CAM GT + servo)

Componente separado de la app Flutter. Contiene el firmware de la placa GT y las herramientas de la demo:

**V de alimentación → banda → foto → aedifica/14 → servo → vaso**

No forma parte de la compilación de Flutter.

> **La demo se sigue ejecutando desde el origen**, `~/Desktop/TESIS/aedifica-hardware`. Esta carpeta es una copia versionada de las fuentes del 2026-11-29: los archivos son idénticos byte a byte a los del origen en el momento de la copia.

## Qué hay aquí

| Ruta | Contenido |
|---|---|
| `firmware/CameraWebServer_GT/` | Firmware de la placa GT (OV2640, JPEG nativo, servo en GPIO14, LED indicador). Sin `secrets.h` |
| `tools/led_loop.py` | Bucle de la demo: captura → aedifica/14 → servo |
| `tools/roboflow_capture.py` | Contrato con Roboflow (endpoint, parámetros, validación). Lo importa `led_loop.py` |
| `tools/test_detector_config.py` | Prueba sin red que fija el contrato del detector |
| `docs/` | Decisiones vigentes y procedimientos (ver abajo) |

**Qué queda solo en el origen y no se copia:**
- binarios compilados (`build*/`, que llevan el Wi-Fi compilado);
- `secrets.h`;
- la evidencia de las corridas (`evidence/`, unos 165 MB de fotos y respuestas);
- los respaldos (`respaldos/`);
- las capturas;
- el firmware de la placa HN y los diagnósticos;
- el modo asistido web (`assist_server.py`), la evaluación GT (`gt_eval_v2.py`) y sus pruebas.

Los pesos del modelo y los datasets están en Google Drive (`TESIS_Galileo/ML/Datasets/…`). Se sirven desde Roboflow `aedifica/14` y nunca estuvieron en esta carpeta.

## Configuración vigente (2026-11-28)

- **Placa:**
  - ESP32-CAM AI Thinker "GT": MAC `08:b6:1f:29:09:d8`, ESP32-D0WD-V3, flash 4 MB y PSRAM 4 MB;
  - sensor OV2640 (PID `0x26`);
  - base ESP32-CAM-MB por USB.
- **Firmware instalado:**
  - compilado desde estas fuentes;
  - binario de la app `6c5ee582…`, flasheado el 28-11 con "Hash of data verified".
  - `/servo` acepta **60, 90, 120 y 160**; cualquier otro ángulo da error 400.
  - Al arrancar no mueve el servo.
  - `/servo` sin parámetros informa el estado y no mueve nada. `/servo?off=1` corta los pulsos.
- **Detector:**
  - Roboflow `aedifica/14`, modelo servido `jdelvallegalileo/aedifica-14-yolo26l-t1`;
  - `confidence=0.5` (provisional), `overlap=0.30` y active learning desactivado.
  - El servicio remoto **no** pasó la equivalencia con la evaluación en Colab; ver `docs/2026-11-26_detector_aedifica14_en_GT.md`.

### Clase → ángulo → vaso

| Clase | Pieza | Ángulo pedido | Vaso |
|---|---|---|---|
| 0 | 3003 (2×2) | 60° | izquierda |
| 2 | 3040 (1×2 inclinada) | 90° | centro |
| 1 | 3001 (2×4) | 120° | derecha |
| — | (servicio) | 160° | ninguno: levanta el tubo para colocar los vasos |

- **Origen de los ángulos:** son simétricos (±30°) porque el tubo distribuidor es más largo. Los anteriores eran 45/90/130; el historial está en `docs/2026-11-28_servo_60_90_120.md`.
- **Lados:** izquierda y derecha siguen la orientación del montaje del usuario.
- **Posición real:** los ángulos son pedidos; la placa no mide la posición del eje (`"measured": false`).

## Montaje y alimentación

- **ESP32-CAM y MB:** reciben 5 V por el USB de la MB, conectado a un hub USB-C del Mac.
  - **No conectes el cargador del Mac a ese mismo hub.** Con el cargador o con un puerto del hub con poca corriente, el 28-11 la placa entró en un ciclo de reinicios por caída de tensión ("Brownout detector was triggered" 36 veces en 45 s) y no llegó a conectarse al Wi-Fi.
  - Cambiar de puerto en el hub lo resolvió. Es una observación, sin medición de voltaje.
- **Servo SG90:**
  - se alimenta con una fuente externa;
  - el cable naranja (señal) va a GPIO14;
  - el cable blanco une la tierra de la placa con el negativo de la fuente (tierra común).
- **Banda:** driver TB6612FNG con dos pilas AA. **Se enciende y se apaga a mano.** No está conectada a la ESP32 y ningún programa la controla.
- **V de alimentación (desde el 2026-11-29):**
  - una V suspendida de cuatro postes con cordón de algodón;
  - la altura y la inclinación se ajustan con tornillos;
  - un vibrador que funciona de forma continua, sin temporización automática;
  - el vibrador se alimenta del mismo circuito que la banda;
  - igual que la banda, no está conectada a la ESP32 y ningún programa la controla.
- **Iluminación y fondo:** los del arco, sin control por software. El LED blanco de la placa (`/led`) lo prende `led_loop.py` durante cada captura (duty 8).
- **Red:** la placa se conecta al hotspot del teléfono, que tiene que estar en 2.4 GHz. La IP la asigna el hotspot (DHCP); el 26 y el 28-11 fue `10.205.142.231`.

## Arranque

1. **Fuente del servo apagada.** Mientras la placa arranca, el servo puede recibir pulsos sueltos. El 28-11, con la fuente encendida, vibró y se fue al tope.
2. Conectá la MB por USB (sin el cargador en ese hub) y esperá a que la placa aparezca en el hotspot.
3. `curl -sS -m 5 -o /dev/null -w '%{http_code}\n' http://<ip>/` debe dar `200`.
4. **Revisá el encuadre** con `curl -sS -m 20 -o encuadre.jpg http://<ip>/capture` (no mueve el servo):
   - se tienen que ver los dos rieles de la banda;
   - no tiene que haber manos ni cables en la toma.
5. Encendé la fuente del servo y mandá `curl -sS -m 5 "http://<ip>/servo?angle=90"`.
6. Colocá los vasos. Para levantar el tubo, usá `servo?angle=160` y volvé a 90.
7. Encendé a mano la banda y el vibrador de la V, que van en el mismo circuito.

## Comando de la demo

Desde el origen operativo, que es como se ejecuta hoy:

```sh
cd ~/Desktop/TESIS/aedifica-hardware/tools
python3 led_loop.py run --ip 10.205.142.231 --swap 1
```

Desde esta copia del repositorio:

```sh
cd hardware/tools
python3 led_loop.py run --ip <ip> --swap 1 --flutter-env ../../config/flutter_env.local.json
```

**Clave de Roboflow:**
- La toma de `ROBOFLOW_API_KEY` en el entorno o, si no está, de `--flutter-env`. No se imprime.
- En esta copia hace falta pasar `--flutter-env`. La ruta por defecto (`../aedifica-app/config/…` respecto de la carpeta de arriba) solo es válida en el origen.
- `config/flutter_env.local.json` está en el `.gitignore` de la app y solo existe en la copia de trabajo que lo tenga.

**Cada ciclo:**
1. Prende el LED.
2. Toma una foto nueva con `/capture`.
3. Hace un POST a aedifica/14, una sola petición y sin reintentos.
4. Apaga el LED.
5. Imprime `PIEZA <clase> al <n> %` o `SIN DETECCIONES`.
6. Mueve el servo a la clase de mayor confianza.
7. Espera `--swap` segundos.

Con `--swap 1`, un ciclo dura unos 2.7 s; con `--swap 5`, unos 6.9 s.

**Evidencia:** queda en `evidence/led_loop/<fecha>_run/`, con `cycles.tsv`, las fotos y las respuestas. Esa carpeta está excluida de Git.

**Medir aciertos:** con `--sequence <archivo>`, una línea por pieza en el formato `<clase> <color>` (por ejemplo `3040 roja`). Al final imprime aciertos por clase. Hasta ahora no se usó.

## Detención

- **Ctrl+C:** apaga el LED y no manda ninguna orden al servo, que queda donde estaba.
- **Errores:** ante cualquier error de red, HTTP, contrato del detector o timeout, el programa se detiene solo sin reintentar, intenta apagar el LED e informa el motivo.
- **Después:** apagá a mano la banda y el vibrador, y luego la fuente del servo.

## Recuperación

| Síntoma | Qué hacer |
|---|---|
| La placa no aparece en el hotspot | Fuente del servo apagada. Escuchá el monitor serie a 115200 baudios, solo lectura: `(stty 115200 raw -echo; cat) < /dev/cu.usbserial-XXXX`. Si aparece "Brownout", cambiá de puerto en el hub o de alimentación y sacá el cargador del hub. Reiniciá con **RST** (sin IO0) |
| `No route to host` o timeout en `led_loop` | Comprobá `http://<ip>/` y volvé a lanzar el comando. El 26-11 pasó dos veces |
| El servo vibra o se va al tope al conectar la placa | Apagá la fuente del servo, reconectá la placa, esperá a que responda y recién entonces encendé la fuente |
| El servo queda forzado | `curl -sS -m 5 "http://<ip>/servo?off=1"` corta los pulsos |
| El puerto USB cambia de nombre | Es normal al reconectar (`-120`, `-1130`, `-11410`…): `ls /dev/cu.usbserial*` |

## Compilar y flashear (solo si cambia el firmware)

- **Herramientas:**
  - `arduino-cli` 1.5.1 con el core `esp32:esp32` 3.3.12 y la placa `esp32:esp32:esp32cam`;
  - esptool 5.3.1 del core: `~/Library/Arduino15/packages/esp32/tools/esptool_py/5.3.1/esptool`.

```sh
cp firmware/CameraWebServer_GT/secrets.example.h firmware/CameraWebServer_GT/secrets.h   # completar la red de 2.4 GHz
arduino-cli compile -b esp32:esp32:esp32cam --output-dir /tmp/build_gt firmware/CameraWebServer_GT
# Fuente del servo apagada. Modo descarga manual: mantener IO0, presionar y soltar RST, soltar IO0
$ESPTOOL --chip esp32 --port /dev/cu.usbserial-XXXX --baud 115200 --before no-reset --after no-reset \
  write-flash --flash-mode keep --flash-freq keep --flash-size keep 0x10000 /tmp/build_gt/CameraWebServer_GT.ino.bin
# Debe terminar con «Hash of data verified». Después, RST (sin IO0) para arrancar.
```

**Detalles de la placa GT:**
- El reinicio automático por DTR/RTS no entra en el bootloader, y 460800 baudios falló.
- No cargues `firmware/CameraWebServer` de la placa HN: con el OV2640 de la GT da "camera not supported".
- **Los binarios llevan el Wi-Fi compilado:** no se suben al repositorio.

## Limitaciones declaradas

- **Alimentación por V, sin control:**
  - el vibrador se enciende a mano y vibra sin parar; ningún programa decide cuándo la V suelta una pieza;
  - la separación de las piezas depende de la inclinación de la V y de cuántas piezas tiene cargadas;
  - **no garantiza una pieza por vez:** pueden caer dos juntas o muy seguidas.
- **Flujo completo probado, sin aciertos medidos:** el 29-11 Julio probó la V con la banda, la captura y clasificación, el servo y los vasos. Después de ajustar la inclinación observó cerca de un 90 % de éxito. **No hubo conteo formal y no es una exactitud medida.**
- **Sin integración con el inventario (pendiente):**
  - el clasificador no escribe en Supabase y no identifica usuario ni ciclo;
  - una pieza clasificada no queda registrada en ninguna parte, fuera de la evidencia local;
  - en la app, el inventario solo se alimenta con escaneos de cámara o galería (`create_scan` acepta `camera` y `gallery`).
- **No existe la clase Unknown (rechazo pendiente):**
  - una pieza no soportada da "sin detección" o se fuerza a una de las tres clases;
  - si la respuesta trae una clase que no es una de las tres, el ciclo se detiene por error de contrato.
- **Sin detección, el servo no se mueve** y la pieza cae en el último vaso usado. El 28-11, varias fotos sin detección estaban vacías: la pieza cruzó la toma entre dos fotos.
- **Sin seguimiento de piezas:** si la misma pieza sale en varias fotos, cuenta como varios ciclos, y los ciclos no equivalen a piezas.
  - Con varias detecciones en la foto, gana la de mayor confianza.
  - El servo puede moverse mientras la pieza anterior todavía está en el tubo.
- **Aciertos no medidos:** ninguna corrida usó `--sequence`. Ver `docs/2026-11-29_resumen_pruebas_demo.md`.
- **Estabilidad de la placa no garantizada:** el 26-11 hubo desconexiones y el 28-11 hubo reinicios por caída de tensión.

## Documentos

| Documento | Para qué |
|---|---|
| `docs/2026-11-29_resumen_pruebas_demo.md` | Corridas de la demo (ciclos, no piezas) y prueba del flujo completo con la V |
| `docs/2026-11-28_servo_60_90_120.md` | Cambio de ángulos, archivos y cómo volver a 45/90/130 |
| `docs/2026-11-26_detector_aedifica14_en_GT.md` | Paso de /13 a /14 y resultado de equivalencia |
| `docs/2026-11-19_handoff_placa_HN_a_prueba_GT.md` | Handoff de la placa GT: hardware, comandos y reglas de credenciales |
| `docs/2026-10-28_mb_por_jumpers.md` | Conexión MB ↔ ESP32-CAM por jumpers |
| `docs/2026-10-25_servo_manual.md` | Primeras pruebas del servo (ángulos de entonces) |

Los documentos copiados conservan sus rutas originales, que remiten al origen: `tools/assist_server.py`, `respaldos/`, `evidence/`. Esas rutas existen en `~/Desktop/TESIS/aedifica-hardware`, no en este repositorio.
