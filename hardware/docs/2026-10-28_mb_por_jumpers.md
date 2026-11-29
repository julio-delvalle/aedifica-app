# MB conectada por jumpers y recarga del firmware validado (2026-10-28)

## Conexión

La ESP32-CAM sigue fuera de la base ESP32-CAM-MB, pero ahora la MB le da **alimentación, UART y
señales de programación y reset** mediante seis jumpers. Cada jumper prolonga el hueco correspondiente
del zócalo original: 5V, GND, U0T, U0R, IO0 y GND/R. U0T y U0R **no** están cruzados entre placas: van
de hueco a pin, igual que en el zócalo. Ya no hace falta volver a apilar las placas para programar.

El servo, su fuente externa y la tierra común conservan el cableado de `2026-10-25_servo_manual.md`.
Durante esta prueba, la fuente del servo estuvo apagada.

## Verificación

1. **Puerto vigente:** `/dev/cu.usbserial-1130`, el único adaptador USB-serie.
2. **Identificación** (esptool 5.3.1 `read-mac`, solo lectura):
   - Primer intento: `No serial data received`, y la placa tampoco respondía en la red.
   - La usuaria encontró un cable flojo y lo ajustó. Sin más cambios, el segundo intento entró
     automáticamente en modo de programación (DTR/RTS de la MB): ESP32-D0WD-V3 rev 3.1, cristal de
     40 MHz, MAC `20:50:0d:18:72:9c`.
3. **Tabla de particiones:** se leyó la de 0x8000 (0xC00 bytes) y es idéntica byte a byte a la del
   checkpoint `evidence/checkpoints/2026-10-25_servo_ok/`. La copia leída está en
   `evidence/2026-10-28_mb_jumpers/partition_table_read_0x8000.bin`.
4. **Carga:** solo `CameraWebServer.ino.bin` del checkpoint (SHA-256 `acc2fd66…6dbc`, comprobado
   con `SHA256SUMS`) en `app0` 0x10000, con `--flash-mode/freq/size keep`. Sin borrado completo y sin
   tocar el bootloader, las particiones ni la NVS. Resultado: `Hash of data verified`. Al terminar,
   esptool reinició la placa por RTS.
5. **Arranque**, comprobado sin abrir el monitor serie:
   - Responde en 10.30.210.163.
   - `/servo` devuelve `{"requested_angle":-1,"pulse_us":0,"measured":false}`: no hay pulsos al arrancar.
   - `/capture` entrega un JPEG de 320×240 con `X-Timestamp` 14,78 s, es decir, desde el reinicio
     posterior a la carga.

   La captura (`evidence/2026-10-28_mb_jumpers/post_flash_capture.jpg`) solo demuestra que el JPEG
   es válido y tiene el tamaño QVGA. La cámara no estaba encuadrada y no se evaluó la imagen.

## Uso desde ahora

- **Programar:** con la MB por USB, `esptool`/`arduino-cli upload` entran solos en modo de programación.
  Si alguna vez no lo hacen: mantener IO0, pulsar y soltar RST de la MB, soltar IO0.
- **Abrir el puerto serie reinicia la placa** (DTR/RTS), igual que cuando estaba apilada.
- Si esptool no recibe datos, revisar primero los jumpers: esta vez la causa fue uno flojo.
