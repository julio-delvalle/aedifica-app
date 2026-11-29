# Control manual de un SG90 desde el ESP32-CAM (2026-10-25)

Checkpoint previo (recuperable): `evidence/checkpoints/2026-10-25_qvga_pre_servo/` (fuentes, binarios
y SHA-256). Cámara sin cambios: QVGA 320×240, RGB565, XCLK 20 MHz, `fb_count = 1`, frescura,
calentamiento y `/diag` temporal. Sin inferencias ni movimiento automático por clase.

## Firmware

- `servo.h` / `servo.cpp`: control de SG90 en GPIO14, 50 Hz, resolución de 16 bits. Ángulos permitidos:
  solo 60°, 90° y 120°. Escala nominal 500–2500 µs para 0–180°, con lo que los pulsos son
  60° = 1166 µs, 90° = 1500 µs y 120° = 1833 µs (división entera).
- El PWM se configura **solo con el primer comando explícito**: al arrancar, GPIO14 queda sin
  pulsos y el estado es `requested_angle = -1`. No hay barridos.
- HTTP (puerto 80): `/servo?angle=60|90|120` mueve, `/servo?off=1` corta los pulsos y libera el pin,
  y `/servo` informa del estado. Respuesta: `{"requested_angle":N,"pulse_us":P,"measured":false}`.
  Es el ángulo **solicitado**, no una posición medida. Otros valores devuelven 400 sin configurar el PWM.

## Recursos PWM (LEDC)

| Uso | Modo | Timer | Canal | GPIO | Origen verificado |
|---|---|---|---|---|---|
| XCLK de la cámara | low speed | 0 | 0 | 0 | `config.ledc_*` + desensamblado de `xclk_timer_conf` / `camera_enable_out_clock` (`speed_mode = 1`) |
| Flash | high speed | 0 | 0 | 4 | `ledcAttach(4, 5000, 8)`; en el core 3.3.12, `ledcAttach` toma el primer canal libre de su registro (canal 0 → grupo 0 = HS) y un timer libre o compatible |
| Servo | high speed | 3 | 7 | 14 | ESP-IDF `ledc_timer_config` / `ledc_channel_config` con recursos explícitos |

El registro del core no conoce los recursos que la cámara configura directamente en el modo LS.
Por eso el servo no usa la asignación automática. GPIO14: el sketch no lo usa (el
`pinMode(14, …)` es solo para ESP_EYE), no hay microSD y la cámara AI Thinker no lo ocupa.
Riesgo no verificado: algunas fuentes indican actividad en GPIO14 durante el arranque del ESP32,
y por eso se enciende la fuente del servo después del arranque.

## Cableado (con ambas alimentaciones desconectadas durante el montaje)

- Fuente HWD-0525 (medida a +5,29 V): pigtail rojo → conector de palanca positivo; pigtail blanco → conector de palanca negativo.
- Servo rojo → palanca positiva. Servo café → palanca negativa. Servo naranja → IO14 de la ESP32-CAM.
- Palanca negativa → GND de la ESP32-CAM (referencia común).
- El positivo de la fuente externa no se conecta a ninguna alimentación del ESP32.
- La ESP32-CAM se alimenta desde la base MB por USB, pero **la MB ya no está montada**: solo le da
  5V y GND mediante cables. Su puerto serie y sus botones no controlan la cámara con este cableado.
  Para reprogramar: desconectar ambas alimentaciones y volver a montar la ESP32-CAM en la base.
  *(Actualización 2026-10-28: la MB vuelve a dar alimentación, UART, IO0 y reset mediante seis jumpers;
  ya no hace falta apilar las placas. Ver `2026-10-28_mb_por_jumpers.md`.)*
- Orden de encendido: primero USB; unos 10 s después, la fuente del servo. Probador fuera del circuito.
- Con el cambio de red, la IP pasó a ser 10.30.210.163.

## Resultado (servo sin mecanismo ni carga)

Tres secuencias 90 → 60 → 90 → 120 → 90 (`evidence/2026-10-25_servo/secuencia*.tsv`):
- 15 de 15 comandos con HTTP 200 (0,04–0,28 s), con los pulsos esperados.
- Sin reinicios: `X-Timestamp` continuo (359,7→389,5 s; 535,0→560,8 s; 644,3→670,3 s), y el estado
  del servo se conserva.
- Antes y después: capturas de 320×240 limpias (`*_servo_conectado.jpg` y `*_servo_post.jpg`);
  `/status` responde.
- Observación de la usuaria (tercera secuencia): unos ±30° hacia cada lado, simétrico; vuelve
  siempre al mismo centro, que a simple vista parece estar en unos 85°. Sin vibración, zumbido ni apagones.
  En la primera secuencia el movimiento pareció pequeño, pero luego se aclaró que 60° y 120° son
  ±30° relativos al centro.
- El lado que corresponde a "60°" o "120°" y el desfase del centro dependen de cómo esté montado
  el brazo del servo. Se definirán al calibrar la guía.

Todos los ángulos son solicitados, no medidos.

## Siguiente paso

Montar la guía para los contenedores y calibrar los pulsos de cada posición, incluido el centro real,
sin mover el servo según la clase predicha.
