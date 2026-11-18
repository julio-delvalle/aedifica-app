# Aedifica — Handoff del clasificador físico con banda y dos alimentadores en V

Registro consolidado el 17 de noviembre de 2026, America/Guatemala. Compras realizadas el 15 de noviembre en Guatemala y el 16 de noviembre en San Pedro Sula. Este documento recoge la preparación del mecanismo, el inventario reportado por Julio y las comprobaciones necesarias para construirlo en otro chat.

Estado global — materiales adquiridos, diseño experimental pendiente de montaje y validación. Las fotografías de compra identifican componentes, pero no demuestran su funcionamiento.

## 1. Alcance y prioridad

El Scope v2 conserva como mínimo un clasificador asistido que recibe una pieza individual, la fotografía, consulta Roboflow y la dirige a 3001, 3003 o Unknown. Agregar 3040 depende de validación real. La incorporación al inventario requiere confirmación humana e idempotencia.

Julio aprobó explorar una banda por etapas y preparar materiales para dos V. Se documenta como ampliación experimental y desmontable. La alimentación inicial será de 3–5 piezas separadas físicamente, con asistencia para desatascar. Volcar una bolsa entera exige resolver amontonamiento y dosificación y queda fuera de esta primera prueba.

La decisión registrada tras la reunión con Luis Leal el 17/11 prioriza la confiabilidad de CV. Este handoff permite retomar la mecánica en otro chat cuando haya tiempo, preservando las pruebas del clasificador asistido.

Referencia mecánica elegida — video de Robotic Engineering, https://www.youtube.com/watch?v=r78rIRVYsgY . Se verificó su explicación mediante transcripción, aunque la reproducción en movimiento falló en el navegador de esta sesión. En 0:25–0:40 describe contrachapado de 3 mm, bandeja en V sobre resortes y vibrador de masaje de 12 V. En 0:53 explica dos módulos en cascada con intervalos distintos. En 1:26 detiene la alimentación al llegar una pieza y un brazo la posiciona ante la cámara.

La adaptación Aedifica fotografía sobre una banda blanca detenida y conserva la canaleta/distribuidor del prototipo. El servo que se propuso inicialmente como compuerta de alimentación se retiró de la primera prueba. El servo del distribuidor sigue siendo necesario.

## 2. Inventario en poder de Julio

### Compra de Steren Escala, Guatemala, 15/11

Compra reportada en conversación, sin pruebas de banco nuevas.

| Cantidad | Componente | Uso y estado |
| --- | --- | --- |
| 1 | Motorreductor MOT-122, 3–6 V | Motor de la banda. La ficha indica 36 rpm a 3 V y 155 rpm a 6 V. Empezar a 3 V. Acople y par bajo carga pendientes. |
| 1 kit | Juego de engranes ARD-400 | Incluye cuatro ejes metálicos y distintos engranes. La tienda estimó compatibilidad con MOT-122, sin abrir los empaques. Diámetro, longitud, montaje y relación de transmisión pendientes. |
| 1 | Sensor seguidor de línea ARD-377 | IR reflectivo, alimentación 3.3–5 V. Candidato para detectar presencia al lado de la banda. Prueba con piezas claras/oscuras y banda vacía pendiente. |
| 1 | Portapilas para dos AA | Prueba independiente del motor a unos 3 V con dos alcalinas. No asumir que sostendrá tres motores arrancando a la vez. |
| 1 | Broche con cables para el portapilas | Se acopla al conector tipo broche del portapilas. Ese formato de conector no determina la tensión de alimentación. |

MOT-050 y MOT-135 se descartaron durante la compra. ARD-315 PIR y ARD-340/L293D también se descartaron. No contarlos como adquiridos.

### Materiales comprados en Guatemala, 15/11

| Cantidad | Material | Estado |
| --- | --- | --- |
| 1 reportado | Tríptico de cartón corrugado con interior blanco | Para V, bastidor y base del prototipo. Julio eligió este material después de comparar fotos con foam board de borrado en seco. La pizarra de espuma no consta como comprada. |
| Cantidad no registrada | Cartulina blanca mate | Para la banda flexible inicial. Espesor y longitud útiles pendientes de medir. |
| Varios, cantidad no registrada | Tubos plásticos de juguete | Posibles rodillos. Verificar diámetro uniforme, rectitud, rigidez y superficie. |
| 1 | Pistola de silicona caliente | Compra confirmada. Disponibilidad de barras adicionales pendiente de inventario. |
| 1 | Tijera | Compra confirmada. |

Masking tape, resortes, tornillería, rodamientos y abrazaderas fueron recomendados, pero su compra no se confirmó. No asumir que se llevaron de Cemaco.

### Compra C&D San Pedro Sula, 16/11

Julio decidió llevar exclusivamente dos motores y dos controladores. Se fotografiaron los motores y un módulo. Componentes sellados, por probar en casa.

| Cantidad | Componente | Identificación y estado |
| --- | --- | --- |
| 2 | Motores DC vibradores con masa excéntrica de fábrica | C&D ref. ES11L1F5 / SPSE4L2C4. Cuerpo aproximado 15 × 10 × 8 mm y largo total 21.3 mm. Las fotos muestran los contrapesos dorados. La tienda titula el producto 6 V, pero la ficha declara trabajo a 1.5–3 V. Comenzar la prueba a 3 V y verificar especificación del ejemplar antes de aumentar. |
| 2 | Módulos duales TB6612FNG | C&D ref. ES7L1F2 / SPSE3L3C1. Julio leyó 6612FNG en el chip y confirmó la referencia. Placa roja con VM, VCC, GND, AO1/AO2, BO1/BO2, PWMA/PWMB, AIN1/AIN2, BIN1/BIN2 y STBY. Las tiras de pines están sueltas, soldadura pendiente de confirmar. |

El título comercial mezcla DRV8833 y TB6612FNG. Para estas unidades se usa la identificación TB6612FNG confirmada en el chip y el pinout, y se consultará su propia documentación.

Precios de catálogo consultados, sin recibo final — L70 por vibrador y L160 por módulo. Subtotal orientativo de esas cuatro piezas L460. No registrarlo como total efectivamente pagado.

El sensor negro de dos potenciómetros ofrecido en C&D parece KY-032 o equivalente reflectivo. Se recomendó dejarlo y Julio había indicado que llevaría únicamente motores y controladores. Su compra no está confirmada.

### Equipo previo adquirido en Honduras, 24/10, y piezas de 2024

Fuente histórica — bitácora Aedifica_M4_Status_2026-10-22.md y confirmaciones de fotos recuperadas del chat M4.

| Cantidad | Componente | Qué sabemos |
| --- | --- | --- |
| 1 | Kit ESP32-CAM nuevo con base USB ESP32-CAM-MB | La base se confirmó Micro-USB. En pruebas posteriores se identificó la cámara nueva como GC2145. No tratarla automáticamente como OV2640 por el nombre del anuncio. |
| 2 | Servos posicionales adquiridos como SG90, con brazos y tornillos | Se reportaron Tower Pro SG90. Son de posición. No asumir que alguno sea de rotación continua. |
| 1 | Fuente HWD-0525 | Etiqueta reportada 5 V / 2.5 A, centro positivo. Revisar polaridad y tensión con el multímetro antes de cablear. |
| 1 | Conector hembra DC/pigtail para la fuente | Disponible según compra histórica. Verificar formato físico. |
| 1 de cada tipo | Cables USB-A a Micro-USB y USB-A a Mini-USB de datos | Para la base nueva y el adaptador USB-UART antiguo. |
| 1 | Probador de servos | Identificado como CCPM Servo Consistency Master o equivalente. |
| 1 set | Dupont H-H, M-H y M-M | Julio confirma que ya los tiene. |
| 1 | Protoboard | Compra Steren Honduras confirmada. |
| 1 paquete | Conectores de palanca PCT | Variante y cantidad por revisar. |
| Cantidad por revisar | Cobre flexible rojo/negro | Se solicitó 22 AWG y aproximadamente 1 m de cada color. Julio confirma posesión de cable de cobre. |
| Cantidad por revisar | Capacitores electrolíticos | Se pidieron 470 µF / 16 V, paquete de cinco. Leer valores reales antes de usarlos. |
| 1 | Multímetro | Modelo reportado BAKU A830L, aproximadamente L350. |
| 1 paquete | Pilas AA alcalinas | Compra histórica confirmada. Comprobar carga. |
| 1 | ESP32-CAM original de 2024 con OV2640 | Estado por diagnosticar. No se ha demostrado que esté quemado. |
| 1 | Servo antiguo | Existe, tipo y estado por comprobar. No hay confirmación suficiente para asignarlo como servo continuo de la banda. |
| 1 | Adaptador USB-UART YP-05 rojo con Mini-USB | Existente. Verificar niveles y conexiones antes de programar. |
| 1 | Portapilas de tres AA | Existente. |
| Varios | Jumpers, cinta aislante, destornilladores y adaptador USB-C a USB-A | Existentes según historial. |

Total histórico reportado de la compra C&D de octubre — aproximadamente L1,900, incluido multímetro. Importe de Steren Honduras y desglose definitivo no registrados. No sumar los precios de catálogo de noviembre como recibos.

Cautín, estaño, resortes, rodamientos, ejes de longitud suficiente, barrera IR, convertidor regulado para motores y lámparas concretas requieren inventario. La tarea menciona luces nuevas, pero esta conversación no identifica su modelo/cantidad. No asumir compras adicionales.

## 3. Diseño mecánico a construir

Flujo propuesto — tanda corta en V1, transferencia con poca caída a V2, entrega a banda, parada de captura, inferencia y revisión, orientación de canaleta y descarga.

- V1 inicial de 25 cm y V2 de 20 cm, cada una formada por dos caras de unos 5 cm. Son dimensiones propuestas, ajustables con piezas reales.
- Usar pliegues longitudinales, cara blanca lisa interior y pocos refuerzos en la parte móvil. La V guía las piezas, pero no garantiza que pasen de una en una.
- Montar cada V sobre apoyos elásticos, inicialmente cuatro resortes suaves. Fijar cada vibrador por el cuerpo al soporte móvil, dejando espacio libre para la masa excéntrica. Aislar vibraciones del soporte de cámara.
- Inclinar y orientar cada bandeja de manera ajustable. El motor excéntrico por sí solo no garantiza avance dirigido. Evaluar pendiente, orientación, rigidez, apoyos y pulsos con una pieza, luego 2–3 y finalmente tandas de 3–5.
- Los vibradores son pequeños. Su capacidad para mover las V previstas no está comprobada. Primero reducir masa y ajustar apoyos. Evitar aumentar voltaje o tamaño del contrapeso para compensar sin especificación.
- La segunda V puede mejorar el espaciado. Debe probarse contra la primera. Dos piezas unidas físicamente o amontonadas se separan con ayuda del operador en esta primera etapa.
- Para la banda, ancho inicial de 7 cm y rodillos de 8–9 cm. Probar los tubos de juguete o tubos de cartón rígidos y redondos. Hacer discos centradores y soportes.
- Para cartulina, elegir una tira flexible sin pliegues y unir borde con borde con cinta por la cara interna. Medir la vuelta con los rodillos montados. La longitud depende del diámetro real, la separación y el margen del tensor.
- Duplicar cartón en base, puntos de motor y apoyos de eje. Mantener ranuras o ajuste de distancia para tensar lo mínimo que evite patinar. Girar manualmente antes de conectar el motor.
- Abrir y medir ARD-400 antes de elegir ejes, bujes o rodamientos. No comprar 608 de 8 mm por inercia. El kit puede usar ejes de otro diámetro y longitud insuficiente.
- El MOT-122 ya incorpora reducción. Evaluar acople directo al rodillo o transmisión del kit según encaje, par y velocidad real. El kit no asegura un acople listo para instalar.
- Cámara y luz difusa en estructura fija separada de las V. Fondo blanco mate, pieza quieta y tiempo de asentamiento antes de la foto.

## 4. Alimentación y control eléctrico

Asignación acordada de canales:

| Placa | Canal | Motor |
| --- | --- | --- |
| TB6612FNG 1 | A | MOT-122 de banda |
| TB6612FNG 1 | B | Vibrador de V1 |
| TB6612FNG 2 | A | Vibrador de V2 |
| TB6612FNG 2 | B | Libre |

El SG90 del distribuidor usa señal de servo desde el control existente y alimentación adecuada. Las salidas AO/BO del TB6612FNG se reservan para los motores DC.

Primera prueba de banco con dos AA alcalinas y un motor a la vez. Para TB6612FNG, VCC lógico a 3.3 V y VM a la alimentación de motores inicialmente 3 V, con masa común. El chip admite alimentación de motor desde 2.5 V y lógica de 2.7–5.5 V según documentación. Verificar placa real antes de conectar.

La fuente de 5 V existente puede atender electrónica/servo conforme a consumo medido. Preparar una rama regulada de 3 V para los motores si se usará la fuente de pared. Dimensionar el regulador por arranque y carga de los tres motores, y comprobar caída de tensión y temperatura. Dos AA pueden limitarse a pruebas individuales. No alimentar motores desde un GPIO ni desde la salida 3.3 V de la ESP32-CAM.

Conservar desacoplo y cableado con terminales firmes. Soldar pines y cables de motor si hace falta, sin bloquear eje ni contrapeso. Usar los capacitores existentes tras leer tensión nominal y polaridad. Revisar STBY y estados al arrancar para evitar movimiento inesperado.

Antes de programar, auditar GPIO libres y temporizadores del hardware real. ESP32-CAM comparte pines con cámara, microSD, UART y arranque. Dos placas TB6612FNG, servo y sensores no tienen una asignación de pines aprobada todavía. En unidireccional pueden reducirse señales fijando direcciones, pero debe diseñarse y comprobarse el circuito. Si hace falta otro controlador o expansor, justificarlo después del inventario de GPIO. No asumir que se pueden conectar todas las señales con el firmware actual.

## 5. Sensores y secuencia de operación

ARD-377 es un sensor reflectivo. Empezar alimentándolo a 3.3 V y comprobar su salida antes del ESP32. Ajustar distancia/orientación y probar colores claros/oscuros, banda blanca vacía, luz real y varias caras. No está validado como detector universal de presencia.

La barrera de emisor/receptor separados para la caída de V2 está pendiente. El KY-032 ofrecido es otro reflectivo y no sustituye automáticamente ese principio. Las primeras pruebas de motor y flujo pueden hacerse con pulsadores/comandos manuales y observación.

Secuencia objetivo, todavía sin firmware implementado:

1. Comprobar zona de captura libre y distribuidor en estado conocido.
2. Activar V1/V2 con pulsos y pausas ajustados empíricamente.
3. Ante entrega de una pieza, detener ambos alimentadores. Medir la inercia y comprobar si cae otra después de apagarlos.
4. Avanzar banda hasta la zona de captura, detener y esperar asentamiento.
5. Capturar, validar que la imagen es usable y consultar el endpoint/modelo vigentes.
6. Conservar revisión humana. Cero predicciones, varias piezas, clase/resultado ambiguo, fallo de red o captura corrupta requieren pausa, rechazo asistido o corrección. No declarar Unknown fiable por usar un umbral.
7. Con resultado revisado, orientar canaleta y avanzar para descargar. Retomar solo cuando el recorrido quede despejado.
8. Cualquier atascamiento o timeout deja motores detenidos y requiere intervención.

La incorporación al inventario va en una etapa posterior mediante el flujo existente de revisión y confirmación idempotente. La banda no confirma scans ni suma existencias por sí sola.

## 6. Cámara y CV

No se compró una cámara mejor en esta ronda.

El estado recuperado del chat M4 distingue ESP32-CAM nueva GC2145 con capturas intermitentemente corruptas entre arranques, frente a ESP32-CAM original OV2640 pendiente de diagnóstico. Se reportaron diez capturas limpias en una sesión con la nueva a 240×240 RGB565, lo que no demuestra estabilidad entre arranques. Verificar firmware, sensor detectado, formato, resolución, frescura de imagen y alimentación reales al retomar.

La app móvil y la cámara física son clientes distintos. El detector /13 mostró 24/24 imágenes soportadas correctas en una evaluación exploratoria y falsos positivos en 5/6 imágenes desconocidas. Son resultados acotados. Unknown automático permanece sin validar.

Antes de comprar cámara, comparar imágenes limpias de ESP32 y móvil con pieza quieta, luz, encuadre y poses controlados. Seguir el handoff CV del 17/11 para dataset, métricas, validación y causas del fallo. Cambiar sensor requiere revisar bus/conector, driver, memoria, resolución y foco. Una cámara para Raspberry Pi CSI no es un reemplazo directo de la ESP32-CAM.

El remoto de aedifica-app al consultar este registro sigue en main 54a6a2e4de964fdac4ebe2ecd3513f73472c6154, antes de la actualización documental de este handoff. Esa verificación corresponde a la app. El directorio, rama y cambios del firmware/herramientas físicas requieren inspección en la Mac. El legado de 2024 tenía endpoints/credenciales antiguos. No ejecutarlo sin inspeccionar su configuración. No guardar claves o contraseñas en bitácora.

## 7. Pendientes concretos

| Pendiente | Motivo |
| --- | --- |
| Abrir, inventariar y probar las compras | Motores/controladores adquiridos sellados, sin validación nueva |
| Ocho resortes suaves y anclajes | Compra no confirmada |
| Cinta para empalme, barras de silicona y refuerzos | Disponibilidad por comprobar |
| Ejes, apoyos, discos y acople motriz | Dependen de medir kit y tubos reales |
| Soldadura de headers/cables | Pines sueltos en fotos, servicio/cautín no confirmados |
| Alimentación regulada de motores | Validar 3 V, arranque y margen con carga |
| Sensor de barrera y prueba ARD-377 | Presencia y parada repetible sin validar |
| Mapa de GPIO y coordinación firmware | ESP32-CAM puede carecer de señales libres suficientes |
| Iluminación, foco y cámara estable | Evidencia controlada pendiente |
| Cotejar con el estado actual CV | Mantener separado el diagnóstico de detector de la mecánica |

No hay prueba end-to-end de esta ampliación. Hardware, captura, inferencia, movimiento e inventario deben validarse por separado y después juntos.

## 8. Plan de pruebas y esfuerzo

Estimaciones nuevas para organizar el trabajo, sin compromiso de fecha ni garantía de funcionamiento:

| Etapa | Estimación activa | Riesgo / dependencia |
| --- | --- | --- |
| Inventario, soldadura y banco eléctrico | 1–3 h | Medio, alimentación y herramientas |
| Construir banda y comprobar avance/parada | 3–6 h | Medio, ejes y acoples reales |
| Montar y ajustar una V | 3–6 h | Alto, masa, apoyos y fuerza del vibrador |
| Agregar segunda V y coordinar alimentación | 3–6 h | Alto, salidas dobles e inercia |
| Integración cámara, distribución y fallos | 6–10 h | Alto, GPIO, firmware y CV |
| QA, correcciones y evidencia | 3–6 h | Hardware completo y datos de prueba |

En conjunto puede superar 10 h ampliamente. Las estimaciones parciales incluyen trabajo manual y no deben confundirse con unas pocas horas garantizadas.

Pruebas mínimas de banco propuestas:

- Cada motor arranca y para sin atascarse. Medir tensión/corriente bajo carga, calentamiento y efecto de arranque en Wi-Fi/captura.
- Banda sola, al menos 20 ciclos con 3001 y 3003, comprobando tracción, centrado, parada y entrega.
- Una V, al menos 30 entregas con piezas individuales y tandas cortas. Registrar dobles, omisiones y atascos.
- Repetir con dos V y comparar con una. Conservar la segunda solo si mejora el resultado observado.
- Cámara estable entre varios arranques, pruebas conocidas/desconocidas/vacías, imagen y resultado físico registrados por separado.
- Parada segura ante fallo API, captura corrupta, dos piezas, sensor bloqueado, timeout y atasco. Reanudar de forma explícita.
- Probar destinos 3001/3003/Unknown con decisión manual. Habilitar 3040 solo tras validación y mantener confirmación idempotente para inventario.

Estas cantidades son propuestas de banco. El protocolo existente de 50 capturas sigue en su propia tarea, sin reporte final verificado.

## 9. Tareas y continuación

- Banda por etapas, abierta — https://app.todoist.com/app/task/6hvV7hm4QGGX9MXf .
- Estabilizar hardware M4.1, abierta — https://app.todoist.com/app/task/6hM59frFM55cPfj7 .
- Evaluación de 50 capturas, abierta — https://app.todoist.com/app/task/6hvV7hfvJfrJ4CC7 .
- Unknown, abierta — https://app.todoist.com/app/task/6hM59fwj2f7Vr3xf .
- Comparación ESP32/móvil — https://app.todoist.com/app/task/6j3F78JHcJVgXcG7 .
- Seguridad de la clave Roboflow, pendiente — https://app.todoist.com/app/task/6hx8RV9vwppqc727 .

Antes de cerrar tareas, registrar trabajo realizado, pruebas y resultados, limitaciones y commit o evidencia física. Este documento no cierra tareas de implementación.

Mensaje para abrir el nuevo chat:

> Retomemos Aedifica, clasificador físico con banda y dos V. Leé este handoff, Scope v2 y tareas actuales. Tengo MOT-122, kit ARD-400, ARD-377, portapilas de dos AA con broche, dos vibradores y dos TB6612FNG, además del equipo anterior y los materiales registrados. Todavía no probé estas compras. Primero inventariemos el hardware, midamos kit/tubos, comprobemos soldadura y alimentación, y probemos un motor a la vez a 3 V. Después armamos la banda y una sola V. Conservá el montaje asistido y la revisión humana, auditá firmware y GPIO antes de cablear todo y coordiná cualquier cambio con el chat CV. No compres más cámaras por el momento.

## 10. Referencias técnicas y trazabilidad

- MOT-122 — https://www.steren.com.gt/motor-reductor-de-doble-eje-tipo-i-3-vcc-1-120.html .
- ARD-400 — https://www.steren.com.gt/juego-de-engranes.html .
- ARD-377 — https://www.steren.com.gt/sensor-seguidor-de-linea.html .
- Vibrador C&D — https://sps.cdtechnologia.net/5922-micro-motor-de-vibracion-dc.html .
- TB6612FNG C&D — https://sps.cdtechnologia.net/5564-modulo-controlador-de-motor-paso-a-paso-drv8833-tb6612fng.html .
- Datasheet Toshiba TB6612FNG — https://www.pololu.com/file/0J86/TB6612FNG.pdf .
- Construcción de rodillos de cartón — https://www.donskytech.com/diy-cardboard-conveyor-belt/ .
- Driver de cámara Espressif — https://github.com/espressif/esp32-camera .
- Fotos de noviembre en el proyecto — materiales IMG_E628A06F, IMG_B870AD53, IMG_D6A6395E e IMG_5F66E2A1, controladores/sensor IMG_3DECE712, IMG_A6CFCC38 e IMG_CEDD6CE8, motores IMG_A75468A2.
- Animación comparativa conceptual — Aedifica_alimentadores_en_V.mp4. Es un esquema propuesto, sin validación física ni representación de tiempos reales.
