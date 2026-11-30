# Resumen de pruebas de la demo del clasificador (26, 28 y 29 de noviembre de 2026)

**Fuentes:**
- `cycles.tsv` y respuestas `*.result.json` en `~/Desktop/TESIS/aedifica-hardware/evidence/led_loop/`. Quedan solo en el origen.
- Lo que el usuario informó durante las sesiones, marcado como tal.

**Advertencia:** un **ciclo** es una foto con su inferencia, **no una pieza**. La misma pieza puede salir en varios ciclos, y una pieza puede cruzar la toma sin salir en ninguno. Ninguna corrida registró qué pieza se puso en cada momento (no se usó `--sequence`), así que **no hay aciertos medidos** y esta tabla no los estima.

## Corridas de `led_loop.py run`

Todas las respuestas guardadas las sirvió `jdelvallegalileo/aedifica-14-yolo26l-t1`.

| Corrida | `--swap` | Ciclos | Con detección (3003 / 3001 / 3040) | Con más de una caja | Confianza de la clase elegida | Período medio | Final |
|---|---|---|---|---|---|---|---|
| 26-11 23:32:08 | 5 | 0 | — | — | — | — | Se detuvo al arrancar: `No route to host` |
| 26-11 23:32:12 | 5 | 27 | 15 (6 / 6 / 3) | 0 | 0.82–0.97 | 6.9 s | Ctrl+C |
| 26-11 23:35:27 | 5 | 24 | 5 (2 / 1 / 2) | 0 | 0.83–0.91 | 6.6 s | Se detuvo: timeout en `/led` (la placa dejó de responder) |
| 28-11 17:55:30 | 5 | 29 | 14 (5 / 9 / 0) | 3 | 0.86–0.96 | 6.9 s | — |
| 28-11 21:03:12 | 5 | 37 | 19 (7 / 5 / 7) | 2 | 0.59–0.96 | 6.9 s | — |
| 28-11 21:10:50 | 1 | 4 | 0 | 0 | — | 3.0 s | Corrida corta |
| 28-11 21:14:49 | 1 | 96 | 51 (14 / 17 / 20) | 2 | 0.52–0.96 | 2.7 s | — |
| 28-11 23:20:58 | 1 | 115 | 45 (17 / 18 / 10) | 5 | 0.54–0.96 | 2.7 s | — |

- **Destinos:** las corridas del 26-11 usaron los destinos 45/90/130. Las del 28-11 usaron 60/90/120.
- **Mensajes con pieza y porcentaje:** existen desde la corrida de las 21:14:49.
- **Inferencia:** la mediana por ciclo fue de 0.4 a 0.56 s. La primera petición de una corrida llegó a tardar 7.7 s.

## Lo que se observó (sin medir)

- **Fotos sin detección:** en la corrida de las 21:03 revisé 6 fotos sin detección. 5 mostraban la banda vacía; en la sexta (ciclo 19) había dos piezas cortadas en los bordes que no se detectaron. Con `--swap 5`, una pieza puede cruzar la toma entre dos fotos. Por eso las corridas siguientes usaron `--swap 1`.
- **Piezas en el vaso equivocado:** el usuario informó que algunas piezas cayeron en el vaso equivocado. Coincide con el comportamiento sin detección: el servo se queda en la posición anterior. También informó clasificaciones incorrectas, sin registro de cuáles fueron.
- **Encuadre:** en la corrida de las 21:03, la cámara solo mostraba un riel. Se corrigió antes de las corridas con `--swap 1`.
- **Servo:** el 28-11 el usuario probó 24 movimientos aleatorios (8 a cada ángulo: 60, 90 y 120), uno cada 5 s, e informó que todos los ángulos funcionaron. Ese script no guardó registro.
- **Estabilidad de la placa:**
  - el 26-11 se desconectó dos veces;
  - el 28-11 entró en un ciclo de reinicios por caída de tensión con la alimentación del hub, que se resolvió cambiando de puerto;
  - después se observaron 16 minutos seguidos sin reinicios (`X-Timestamp`).

## Flujo completo con la V (29-11, informado por Julio)

- **Qué se probó:** la V de alimentación junto con la banda, la captura y clasificación, el servo y los vasos.
- **La V:**
  - va suspendida de cuatro postes con cordón de algodón;
  - la altura y la inclinación se ajustan con tornillos;
  - el vibrador funciona de forma continua, sin temporización, y se alimenta del mismo circuito que la banda.
- **Resultado observado:** después de ajustar la inclinación, Julio observó **cerca de un 90 % de éxito**.
  - **No hubo conteo formal.** No es una exactitud medida y no se debe reportar como tal.
  - De esta prueba no se guardó un registro de qué pieza se puso ni en qué vaso cayó.
- **Observaciones:**
  - la separación depende de la inclinación y de cuántas piezas tiene cargadas la V;
  - no garantiza que caiga una pieza por vez.
- **Sigue pendiente:** la integración con el inventario físico y el rechazo de piezas Unknown.

## Pendiente para tener una cifra reportable

- **Medir aciertos:** una corrida con `--sequence` y piezas conocidas, por ejemplo 10 por clase. Para cada ciclo hay que anotar qué pieza se puso y en qué vaso cayó.
- **Separar dos causas de error:** que el modelo se equivoque de clase, o que la pieza no salga en la foto y caiga en el último vaso usado.
