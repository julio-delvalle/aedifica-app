# Detector de GT: cambio de aedifica/13 a aedifica/14 (2026-11-26)

## Decisión

Las herramientas de GT (`tools/`) pasan a usar **aedifica/14**: la candidata v14, `best.pt` con SHA-256 `dafc4a98f336ef942b9c809c2b9ea8af8462dbd63a0d5709849f295824309c3a`, época 98.

**Qué no se tocó:**
- el firmware, el cableado, el servo y el inventario;
- los datasets;
- `aedifica-app` y Supabase. La app sigue usando /13.

/13 sigue publicado en Roboflow sin cambios.

## Configuración

| | Antes | Ahora |
|---|---|---|
| Endpoint | `https://serverless.roboflow.com/aedifica/13` | `https://serverless.roboflow.com/aedifica/14` |
| Modelo servido (`resolved_model.model_id`) | `jdelvallegalileo/aedifica-13-yolo26l-t1` | `jdelvallegalileo/aedifica-14-yolo26l-t1` |
| Parámetros | `confidence=0.5`, `overlap=0.30`, `format=json`, `disable_active_learning=true` | Sin cambios |
| Taxonomía | 0 = 3003, 1 = 3001, 2 = 3040 | Sin cambios |
| `model_package_id` | `b52f1abc…`, se registra pero no se exige | El mismo valor también en /14, así que no identifica los pesos |

La confianza 0.5 sigue siendo provisional.

## Resultado de la verificación remota: se conserva tal cual

La prueba de equivalencia se hizo el 26-11, con los criterios registrados antes de ejecutarla. Comparó el servicio con las 70 imágenes guardadas contra la evaluación en Colab.

**v14 remoto NO es equivalente a v14 local.**
- Cumple: identidad y contrato (70/70), cajas con pareja (329 de 333) e IoU mediana 0.984.
- Falla:
  - **criterio 4:** la mediana de |Δconfianza| es 0.037, por encima del límite de 0.03;
  - **criterio 5:** hay cajas sin pareja que no son de frontera;
  - **criterio 6:** en móvil el diagnóstico a 0.5 difiere en 3 piezas.
- Diagnóstico a 0.5:
  - en móvil, remoto da 288 correctas, 3 confusiones y 9 omisiones; local, 291, 3 y 6;
  - en GT son idénticos, 35 correctas y 1 omisión;
  - falsos positivos en imágenes sin piezas soportadas: 1 caja en ambos.

**Control con /13:** /13 remoto tampoco es equivalente a /13 local, y se aleja más (13 piezas distintas en móvil y 3 en GT).

**Para la app, /14 remoto mejora frente a /13 remoto:**
- móvil: 288 correctas contra 251, y 3 confusiones contra 32;
- GT: 35 correctas contra 27.

**Cómo se reporta:** las cifras de Colab (AP con pycocotools) y las del servicio (diagnóstico a confianza 0.5) van por separado y no se presentan como equivalentes. No se relajó ningún criterio.

**Hipótesis compatibles con los datos (no demostradas):**
1. **El servicio suprime cajas superpuestas sin distinguir clase.**
   - En las 683 cajas remotas no hay ningún par de clases distintas con IoU > 0.30. En local sí los hay.
   - Pero aplicar esa supresión a la referencia local explica poco: las cajas solo locales bajan de 4 a 3 en v14, y de 30 a 23 en /13.
2. **El servicio preprocesa la imagen o ejecuta el modelo de otra manera** (redimensionado, runtime ONNX fp32 o decodificación del JPEG).
   - Es compatible con el desfase de confianza, de magnitud parecida en los dos modelos (mediana de |Δ| ≈ 0.035).
   - No se puede comprobar sin acceso al pipeline de Roboflow.

**Dónde están los datos:**
- Notebook: `Colab Modelos/Aedifica_M4_publicar_v14_roboflow.ipynb`.
- Resultados: `Datasets/Aedifica_M4_YOLO26/candidato_final_v14/publicacion_20261126_022745/` (`equivalencia.json` y `diagnostico_nms_5b.json`).

## Archivos cambiados

Todos en `tools/`.

| Archivo | Cambio | SHA-256 antes (/13) | SHA-256 ahora (/14) |
|---|---|---|---|
| `roboflow_capture.py` | `ENDPOINT`, `SERVED_MODEL_ID` y docstring (contrato, paquete, nota de equivalencia, enlace a este documento) | `2c7c343d…` | `077bebdd…` |
| `assist_server.py` | Docstring: "POST to aedifica/14" | `1a9c679b…` | `32e4b61f…` |
| `led_loop.py` | Docstring, 2 menciones | `c152ace3…` | `0506caab…` |
| `test_assist_server.py` | URL escrita a mano en el falso servicio y en la comprobación del orden de peticiones | `796e2334…` | `45d43c07…` |
| `test_detector_config.py` (nuevo) | Fija endpoint, modelo servido, parámetros y taxonomía. Comprueba que se rechacen /13 y nombres parecidos | — | `42fe5801…` |

**Consumidores revisados que no necesitan cambios:** importan las constantes de `roboflow_capture.py`.
- `gt_eval_v2.py`: guarda la configuración en `plan.json` y valida cada respuesta.
- `assist_server.py` y `led_loop.py`: hacen la petición y la validan.
- `test_gt_eval_v2.py`: usa `SERVED_MODEL_ID`.
- `assist_ui/` y `gt/`: no tienen referencias al modelo.

**Evidencia anterior:** las sesiones guardadas en `evidence/` (piloto serie 2 y validación v2.1) están cerradas y registran /13 en su `plan.json`. No se reescriben. Una sesión creada con /13 no se debe reabrir para capturar con /14; hay que empezar una sesión nueva.

## Pruebas

```
cd tools && python3 -m unittest test_assist_server test_gt_eval_v2 test_eval_protocol test_detector_config
Ran 72 tests ... OK      (antes del cambio: 67 tests OK; +5 de test_detector_config)
```

**Más comprobaciones:**
- `py_compile` de los cuatro módulos.
- `--help` de `roboflow_capture.py`, `led_loop.py` y `assist_server.py`.
- **Las pruebas detectan el error:** con el `roboflow_capture.py` de /13 en una copia, fallan 7 pruebas, entre ellas las de contrato de `test_assist_server`.

No se hizo ninguna petición nueva a Roboflow, ni se repitieron las 70.

## Cómo restaurar /13

El respaldo exacto de los archivos anteriores está en `respaldos/detector_v13_20261126/tools/`, con su `SHA256SUMS`.

```
cd aedifica-hardware
(cd respaldos/detector_v13_20261126/tools && shasum -a 256 -c SHA256SUMS)
cp -p respaldos/detector_v13_20261126/tools/*.py tools/
rm tools/test_detector_config.py          # fija /14; o adaptá sus valores a /13
cd tools && python3 -m unittest test_assist_server test_gt_eval_v2 test_eval_protocol
```

Ensayado el 26-11 en una copia: los hashes coinciden, quedan 3 menciones de `aedifica/13` en `roboflow_capture.py` y las pruebas pasan.

Requisito: /13 tiene que seguir publicado. La celda 4 del notebook confirmó el 26-11 que sigue sirviendo `jdelvallegalileo/aedifica-13-yolo26l-t1`.

**Antes de reportar resultados de GT, conviene confirmar en vivo el alias de /14:**
- El alias ya se observó en la celda 4 del notebook, con 3 imágenes guardadas.
- Una primera captura real con GT lo confirma otra vez. Si una respuesta trae otro alias, la herramienta la rechaza con un error de contrato.
