# Respuestas reales de Roboflow aedifica/14

Son tres peticiones nuevas a `https://serverless.roboflow.com/aedifica/14`, hechas el 26-11-2026 entre las 04:39:17 y las 04:39:34 UTC. Las autorizó el usuario porque las respuestas que guardó el notebook de publicación (`candidato_final_v14/publicacion_*`) no estaban accesibles en el equipo de desarrollo.

**Cómo se hicieron.** Con el mismo contrato que la app (`lib/data/detector_client.dart`):
- `POST` con `Authorization: Bearer`;
- cuerpo `multipart/form-data` con una sola parte `file` que lleva el JPEG sin modificar;
- `confidence=0.5`, `overlap=0.30`, `format=json`, `disable_active_learning=true`.

**Qué se guardó.** Cada cuerpo HTTP 200 tal cual llegó, sin reformatear. Las tres respuestas traen `resolved_model.model_id = jdelvallegalileo/aedifica-14-yolo26l-t1`.
- El `model_package_id` (`b52f1abc…`) es el mismo que en /13, así que no identifica los pesos.
- No contienen credenciales: la clave viajó en la cabecera y la respuesta no la repite. Se revisó que no aparezcan la clave, URLs, rutas ni correos. Los `inference_id` y `detection_id` son UUID aleatorios.

**Advertencia.** Son evidencia del contrato y del formato de /14, no de su precisión. Las cifras de evaluación están en otro lugar, y /14 remoto no pasó la equivalencia con Colab.

| Fixture | Imagen enviada | SHA-256 de la imagen | Contenido real | Respuesta | SHA-256 de la respuesta |
|---|---|---|---|---|---|
| `IMG_0906_empty.json` | `m4-evaluacion-30/jpeg/IMG_0906.jpg` | `b15ec958…20f34d3` | placa no soportada | 0 cajas | `ec903421ffa93ef46c874e60afaaedcb76d61e17b7de896d830c7bee4f736847` |
| `IMG_0885_3003.json` | `m4-evaluacion-30/jpeg/IMG_0885.jpg` | `2a84332e…300fad2b0f97` | 3003 amarilla | 1 caja 0/3003 (0.885) | `0f08ced5dcda9d8d28644d5f7a4db2511a26c9a895cff0fe902d11acd8285948` |
| `val_3040_61_three_classes.json` | `Revision_dataset_3clases/val/images/3040_61.jpg` (val; etiquetas: 6 × 3003, 6 × 3001, 6 × 3040) | `43a6c98a…6fa2c4` | 18 piezas, tres clases | 18 cajas: 6 × 0/3003, 6 × 1/3001, 6 × 2/3040 | `d493201e48c8fc1cfc496d8647972a1720efe1d2286d63dad3529cc7648d8abe` |

**SHA-256 completos de las imágenes.** Los dos primeros coinciden con `m4-evaluacion-30/MANIFEST.csv`.
- IMG_0906: `b15ec958049bb75beeaf71ce188a167a37043880caaa2cdbfab478ca920f34d3`
- IMG_0885: `2a84332e9d5f669fefdb19313edd2801312912b915e6dcfcc6a5300fad2b0f97`
- 3040_61: `43a6c98a5a2a4e477510096dda07b7a810e6ef58b820e22062ba4afd6c5fa2c4`
