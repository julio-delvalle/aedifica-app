# Handoff: placa HN (GC2145) montada → prueba de la placa GT fuera del montaje (2026-11-19)

Para la siguiente sesión de Claude Code en esta carpeta. Se basa en la conversación anterior y en comprobaciones puntuales del estado local hechas el 2026-11-19, sin auditoría general.

Marcas:
- **[verificado hoy]:** comprobado en disco o en el sistema el 2026-11-19.
- **[registrado]:** consta en documentos o evidencia de su fecha; no se volvió a comprobar en el hardware.
- **[sin confirmar]:** dato que no pude confirmar.

## 1. Entorno local

- **Directorio:** `/Users/juliodelvalle/Desktop/TESIS/aedifica-hardware` [verificado hoy].
- **Git:** esta carpeta **no es un repositorio Git**. No hay rama, HEAD, worktrees ni estado de cambios sin commit que informar. El `.gitignore` existe, pero no hay `.git` [verificado hoy].
- **Instrucciones locales:** no hay `CLAUDE.md`, `AGENTS.md` ni `.claude/` en el proyecto [verificado hoy]. La memoria de Claude Code tiene dos notas [verificado hoy]:
  - tirones del servo con el cargador en el hub;
  - la evaluación de 50 capturas pendiente.
- **Cambios desde el 2026-11-04:** ningún archivo modificado en la carpeta [verificado hoy].
- **Servicios activos:** ninguno. No corren `assist_server.py`, `led_loop.py`, `roboflow_capture.py` ni monitores serie [verificado hoy].
- **Puerto serie:** no hay ningún `/dev/cu.usbserial*`, así que la MB no está conectada por USB ahora mismo [verificado hoy].
- **Python:** `python3` en el PATH apunta hoy a un virtualenv de labelImg (Python 3.13.13). Los scripts solo usan la biblioteca estándar, pero el respaldo registró Python 3.12.9 [verificado hoy]:
  - ese `python3` no tiene `pyserial`;
  - `pyserial-miniterm` está en `~/miniconda3/bin/`.
- **Herramientas** [verificado hoy]:
  - `arduino-cli` 1.5.1 con el core `esp32:esp32` 3.3.12;
  - esptool 5.3.1 en `~/Library/Arduino15/packages/esp32/tools/esptool_py/5.3.1/esptool`, no está en el PATH.

## 2. Hardware de la placa HN (montada)

En los registros, la placa no tiene la etiqueta «Honduras/HN». **[sin confirmar]** Por tu mensaje, asumo que la placa HN es la ESP32-CAM montada con sensor GC2145 y MAC `20:50:0d:18:72:9c`.

### Confirmado en su fecha [registrado]

- **Placa:** ESP32-CAM AI Thinker, chip ESP32-D0WD-V3 rev 3.1, cristal de 40 MHz, flash 4 MB, PSRAM 4 MB y MAC `20:50:0d:18:72:9c` (2026-10-24 y 2026-10-28).
- **Sensor:** GC2145 (PID `0x2145`, SCCB `0x3C`). No es OV2640: no tiene JPEG por hardware.
- **Base MB:** está separada de la cámara y conectada por **6 jumpers** que prolongan cada hueco del zócalo: 5V, GND, U0T, U0R, IO0 y GND/R. U0T y U0R **no** van cruzados (`docs/2026-10-28_mb_por_jumpers.md`).
  - La MB alimenta la placa, la programa y la reinicia por DTR/RTS.
  - **Abrir el puerto serie reinicia la placa.**
- **Servo:** SG90 con la señal en GPIO14 y fuente externa HWD-0525 (+5,29 V medidos).
  - Su positivo no toca la alimentación de la ESP32.
  - La tierra es común con la ESP32-CAM, a través del conector de palanca negativo.
  - Orden de encendido: primero el USB y, unos 10 s después, la fuente del servo (`docs/2026-10-25_servo_manual.md`).
- **Alimentación de la MB:** por USB desde un hub USB-C.
  - El 2026-11-01, con el cargador PD de la MacBook conectado a ese hub, el servo daba tirones. Pararon al desconectar el cargador. La causa es probable, no probada.
- **Red:** la última IP fue `10.222.71.163`, guardada en `evidence/assist/settings.json`. La IP cambia con la red o el DHCP [verificado hoy en el archivo, no en la placa].

### Antecedentes, ya no vigentes

- **IPs anteriores:** 10.29.120.163 y 10.30.210.163.
- **Puertos serie anteriores:** `-120`, `-1130` y `-2130`.
- **Montaje apilado:** la placa iba sobre la MB antes del 2026-10-28.
- **Ángulos antiguos del servo:** 60, 90 y 120°.

**[sin confirmar]** «Cintas» no aparece en los registros del montaje con ese sentido. No sé si te refieres a la cinta de la cámara o a la cinta adhesiva que sujeta la placa; las dos deben quedar intactas.

## 3. Firmware vigente en HN

- **Binario de la app:** SHA-256 `db2e49af677e88c2700ef6bc34e842bb1fe153894c97322966109478833188bc`, cargado el 2026-10-29 [registrado]. Ningún documento posterior registra otra carga.
- **Fuentes:** `firmware/CameraWebServer/` es **idéntico byte a byte** al checkpoint `evidence/checkpoints/2026-10-29_destinos_45_90_130/` en los 9 archivos de fuente comparados [verificado hoy].
- **Binarios compilados:** `build/CameraWebServer.ino.bin` y `firmware/CameraWebServer/build/esp32.esp32.esp32cam/CameraWebServer.ino.bin` tienen el mismo hash `db2e49af…` [verificado hoy].
- **Configuración de la cámara** [verificado hoy en la fuente]:
  - `CAMERA_MODEL_AI_THINKER`, `PIXFORMAT_RGB565`, `FRAMESIZE_QVGA` y XCLK de 20 MHz;
  - JPEG por software con calidad 80 [registrado];
  - `fb_location` en PSRAM, `CAMERA_GRAB_WHEN_EMPTY`;
  - `/capture` descarta el frame pendiente y se calienta 7,5 s al arrancar.
- **Pines de la cámara AI Thinker** (`camera_pins.h`, sección `CAMERA_MODEL_AI_THINKER`) [verificado hoy]: PWDN 32, XCLK 0, SIOD 26, SIOC 27, Y9–Y2 = 35, 34, 39, 36, 21, 19, 18, 5, VSYNC 25, HREF 23, PCLK 22 y LED 4.
- **Endpoints:**
  - `/capture`, `/stream` (puerto 81);
  - `/servo?angle=45|90|130`, `/servo?off=1` y `/servo` para leer el estado; `measured` siempre es `false` y tras un reinicio da `requested_angle: -1`;
  - `/led?duty=0..64` (GPIO4);
  - `/diag`, que es temporal.
- **Destinos:** 3003 = 45° (izquierda), 3040 = 90° (centro) y 3001 = 130° (derecha). El servo no se mueve al arrancar.
- **Problemas abiertos:**
  - corrupción de color intermitente en algunos arranques, que se arregla con un reset;
  - `camera_config_t config;` sin inicializar, sin efecto observado.

## 4. Comandos exactos

Antes de cargar firmware, **apaga la fuente del servo**. Los binarios llevan el Wi-Fi compilado: no se comparten ni se suben a ningún sitio. `secrets.h` no se lee ni se imprime.

```sh
cd /Users/juliodelvalle/Desktop/TESIS/aedifica-hardware
ESPTOOL=~/Library/Arduino15/packages/esp32/tools/esptool_py/5.3.1/esptool
ls /dev/cu.usbserial*                                   # el puerto ha cambiado varias veces

# Identificación, solo lectura
$ESPTOOL --port /dev/cu.usbserial-XXXX read-mac          # HN: 20:50:0d:18:72:9c

# Compilar (usa secrets.h local)
arduino-cli compile -b esp32:esp32:esp32cam --output-dir build firmware/CameraWebServer

# Cargar solo la app en HN (método usado desde el 2026-10-28; sin borrado ni bootloader, particiones o NVS)
$ESPTOOL --chip esp32 --port /dev/cu.usbserial-XXXX --baud 460800 write-flash \
  --flash-mode keep --flash-freq keep --flash-size keep 0x10000 build/CameraWebServer.ino.bin
# Debe terminar con «Hash of data verified».
# Una placa nueva necesita carga completa:
#   arduino-cli upload -b esp32:esp32:esp32cam -p <puerto> --input-dir build firmware/CameraWebServer

# Monitor serie a 115200; abrirlo reinicia la placa
~/miniconda3/bin/pyserial-miniterm /dev/cu.usbserial-XXXX 115200
# Alternativa: arduino-cli monitor -p /dev/cu.usbserial-XXXX -c baudrate=115200

# Sonda del sensor (firmware/SensorProbe, compilado en build-probe/): imprime PID, VER y SCCB
arduino-cli compile -b esp32:esp32:esp32cam --output-dir build-probe firmware/SensorProbe

# Servidor del modo asistido: http://127.0.0.1:8765 (solo 127.0.0.1; arrancarlo no mueve el servo)
python3 tools/assist_server.py              # crea evidence/assist/<fecha>_assist
python3 tools/assist_server.py --simulate   # puerto 8766, sin hardware ni inferencias

# Captura e inferencia sueltas (contrato aedifica/13; la clave sale de ../aedifica-app/config/flutter_env.local.json)
python3 tools/roboflow_capture.py capture --ip <ip> --label 3001
python3 tools/roboflow_capture.py infer --image <jpg> --expected 3001

# Pruebas offline
cd tools && python3 -m unittest test_eval_protocol test_assist_server     # 46 pruebas, OK el 2026-11-01
```

La captura directa también funciona con `http://<ip>/capture`. Si no entra en modo de programación, revisa los jumpers IO0 y U0T. Si eso no basta, mantén IO0, pulsa y suelta RST y suelta IO0.

## 5. Respaldo de HN/GC2145 y recuperación

### Respaldo [verificado hoy]

- **Checkpoints con binarios, en `evidence/checkpoints/`:**

  | Checkpoint | Contenido |
  |---|---|
  | `2026-10-29_destinos_45_90_130/` | Vigente. Fuentes, `.bin` `db2e49af…`, `merged.bin` `c4c98aa6…` y `SHA256SUMS` |
  | `2026-10-29_led_indicator/` | App `2738a4d5…` |
  | `2026-10-25_servo_ok/` | App `acc2fd66…` |
  | `2026-10-25_qvga_pre_servo/` | Antes del servo |

- **ZIP sin binarios ni credenciales:** `entregas/aedifica_clasificador_20261101.zip`, SHA-256 `de4ddcf6…7dd7b768`.
  - Su `respaldo/VERSIONES_Y_CARGA.md` incluye versiones, hashes completos y el procedimiento.
- **ZIP anterior:** `entregas/aedifica_clasificador_20261029.zip`. Se conservan ambos.
- **Tabla de particiones:** `evidence/2026-10-28_mb_jumpers/partition_table_read_0x8000.bin`.
  - nvs 0x9000, otadata 0xe000, app0 0x10000 (0x3c0000), fr 0x3d0000 y coredump 0x3f0000.

### Recuperación de HN

1. Desconecta todo: USB de la MB, fuente del servo y cargador del hub.
2. Vuelve a colocar los 6 jumpers según la foto o etiqueta tomada antes de moverlos (ver §7).
3. Conecta solo el USB y ejecuta `read-mac`: debe dar `20:50:0d:18:72:9c`.
4. Si el firmware sigue intacto (no se escribió nada en HN), no cargues nada. Comprueba:
   - `/servo` → `requested_angle: -1`;
   - `/led` → `indicator_duty: 0`;
   - una `/capture` sin puntos de color; si los tiene, reinicia una vez.
5. Si hay que restaurarlo, carga solo la app `build/CameraWebServer.ino.bin` (`db2e49af…`) en 0x10000 con el comando de §4.
   - Comprueba antes su hash con `shasum -a 256` frente a `evidence/checkpoints/2026-10-29_destinos_45_90_130/SHA256SUMS`.
   - **[sin confirmar]** Como último recurso existe la imagen completa `CameraWebServer.ino.merged.bin` (`c4c98aa6…`) de ese checkpoint. Nunca se ha escrito en 0x0 en esta placa.
6. Si la IP cambió, actualízala en **Configuración** de la página.
7. Enciende la fuente del servo al final.

## 6. Qué se implementó y probó

### Modo asistido web

- **Implementación:** `tools/assist_server.py` y `tools/assist_ui/`, en 127.0.0.1:8765. La clave de Roboflow solo vive en el backend.
- **Flujo por ciclo:** Escanear → revisar → Confirmar, Corregir o Rechazar → Pieza retirada / siguiente.
- **Modo evaluación:** pieza real, color, orientación, iluminación A/B, identificador y revisión tras la captura.
- **Protocolo guiado de 50 capturas:** `tools/eval_protocol.py`.
- **Informe:** `tools/eval_report.py`, con grupos separados y sin precisión global.
- **Documentación:** `docs/2026-11-01_modo_asistido_web.md` y `docs/2026-11-01_protocolo_evaluacion_50.md`.

### Pruebas

1. **Pruebas automáticas:** 46 OK, más 39 puntos de recorrido de la interfaz en simulación. Están en `evidence/assist/2026-11-01_simulacion_evaluacion/` y `2026-11-01_simulacion_ui/`.
2. **Prueba funcional real de 16 ciclos (2026-11-01):** `evidence/assist/20261101_181353_assist/`.
   - Los ciclos 15 y 16 están rectificados; ver `RECTIFICACIONES.md` y `rectificaciones.json`.
   - Hay un informe en esa carpeta.
3. **Prueba funcional de la interfaz, 6 ciclos (2026-11-01):** `evidence/assist/20261101_193345_assist/`.
   - Confirmar y Corregir enviaron una sola orden; Rechazar no envió ninguna.
   - Los registros de etiqueta, predicción y decisión quedaron separados.
   - El ciclo 4 tiene una rectificación de metadatos (P06, roja, boca arriba).
   - Ver `PRUEBA_FUNCIONAL.md`.
4. **Prueba preliminar de luz, 14 ciclos (2026-11-04), servo desconectado:** `evidence/assist/20261104_003710_assist/PRUEBA_PRELIMINAR_LUZ.md`.
   - Con una lámpara tipo trípode en blanca fuerte, media o suave, la P01 bajó de 0,95 a 0,76, 0,65 o sin detección.
   - La pieza se veía plana, sin brillos en los tachones. La visera sobre el lente no lo corrigió.
   - Es una sola captura por configuración: solo indica una tendencia.

### Pendiente

- **Evaluación de 50 capturas:** todavía no se ha iniciado.
- **Condición B:** prevista como techo + 2 lámparas laterales; solo había 1 instalada el 2026-11-04.
- **Pendientes del clasificador:** ver `docs/2026-11-01_pendientes_clasificador.md`.
  - sin detección, el servo se queda en el destino anterior;
  - varias cajas;
  - LED apagado ≠ servo en posición;
  - 90° compartido con la 3040;
  - sin destino Unknown;
  - corrupción de color en algunos arranques;
  - `/diag` temporal.

## 7. Próximo objetivo: placa GT fuera del montaje

**[sin confirmar]** No hay ningún dato registrado de la placa GT: ni MAC, ni sensor, ni firmware cargado, ni la serigrafía de sus pines. Que tenga OV2640 es solo una posibilidad.

### Procedimiento propuesto

1. **Desconecta todo:** USB de la MB, fuente del servo y cargador. Comprueba que el LED de la MB esté apagado.
2. **Documenta antes de mover:** fotografía o etiqueta los 6 jumpers de HN (hueco de la MB → pin de la ESP32).
   - No toques el cableado del servo (GPIO14, GND común) ni las cintas de HN.
   - La placa HN se queda montada.
3. **Revisa la serigrafía de GT:** debe tener 5V, GND, U0T (GPIO1), U0R (GPIO3), IO0 y GND, igual que una AI Thinker. Si es un clon con otra distribución, para.
   - Llevar 5V a 3V3 o cruzar U0T y U0R puede dañarla.
   - Si tienes multímetro, comprueba la continuidad de GND.
4. **Traslada temporalmente solo los 6 jumpers de la MB.** GT no lleva servo.
5. **Conecta solo el USB y lee sin escribir nada:**
   - `ls /dev/cu.usbserial*` y luego `read-mac` → anota la MAC de GT;
   - opcional: `flash-id` para el tamaño de flash.
6. **Respalda antes de escribir nada:**
   ```sh
   $ESPTOOL --port <puerto> read-flash 0 ALL evidence/<fecha>_placa_GT/flash_original.bin
   ```
   Si tu versión de esptool no acepta `ALL`, usa el tamaño que dé `flash-id`, por ejemplo `0x400000` para 4 MB. Puede contener credenciales de su firmware anterior: no se comparte.
7. **Identifica el sensor** de una de estas dos formas:
   - Mira lo que imprime por serie su firmware actual. Recuerda que abrir el monitor la reinicia.
   - Carga `SensorProbe`, que imprime `Sensor PID=…`. En esp32-camera el PID del OV2640 es `0x26` [verificado hoy en `esp32-libs/3.3.12/include/espressif__esp32-camera/driver/include/sensor.h`]; el GC2145 da `0x2145`.
8. **No cargues el firmware de HN en GT sin decidirlo antes.**
   - Funcionaría con el mismo Wi-Fi, pero tendría otra IP.
   - Con OV2640 sería razonable usar JPEG por hardware, pero eso es un cambio de firmware que hay que decidir aparte.
   - Si lo usas con `assist_server.py`, la IP de Configuración cambiaría `evidence/assist/settings.json`.
9. **Restaura HN** con el procedimiento de §5. La comprobación clave es que `read-mac` dé `20:50:0d:18:72:9c`.

## 8. Decisiones que hay que conservar

- **Credenciales:** nunca se lee ni se imprime `secrets.h`, ni la clave de Roboflow, ni cabeceras de autorización. Los binarios (`*.bin`) no se comparten.
- **Repositorios de la app:** no se modifican `aedifica-app`, `aedifica-app-m4` ni Supabase. Los `.dart` solo se leen.
- **Modelo:** no se cambian umbrales (confidence 0.5, overlap 0.30) para conseguir aciertos. Las imágenes de prueba **no están autorizadas para entrenar**.
- **Cargas de firmware:**
  - siempre con la fuente del servo apagada;
  - solo la app en 0x10000, sin borrado completo.
- **Hardware:** sin reintentos automáticos, y los cambios físicos se coordinan con la persona operadora.
- **Destinos:** 3003 = 45°, 3040 = 90° y 3001 = 130°. La revisión es retirada manual.
  - Con cero o varias cajas no se elige un destino automáticamente.
- **Evidencia:**
  - los originales no se modifican; las correcciones van en `rectificaciones.json` y su `.md`;
  - las fotos corruptas cuentan como fallo técnico;
  - no hay una precisión global mezclando grupos.
- **Separación de tandas:** las pruebas funcionales y preliminares van aparte de la evaluación de 50 capturas.
  - Cada captura del protocolo la inicia la persona; un reintento lleva otro identificador.
- **Iluminación:** no se cambia el protocolo de iluminación hasta que la persona lo decida.
  - B debe ser fija y reproducible, no la que haga acertar al modelo.
  - Mantener luz blanca y lámparas que no apunten al lente.
- **Alimentación:** no conectar el cargador al hub que alimenta la MB.
- **Respaldos:** se conservan los ZIP anteriores.
