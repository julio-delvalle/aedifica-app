import 'package:cached_network_image/cached_network_image.dart';
import 'package:camera_test_app/config/app_config.dart';
import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/detector_prediction.dart';
import 'package:camera_test_app/ui/home/scan_session_guard.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';
import 'package:camera_test_app/ui/scan/scan_review_page.dart';
import 'package:camera_test_app/ui/widgets/lego_build_card.dart';
import 'package:flutter/material.dart';
import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:image/image.dart' as img_lib;

class CameraScreen extends StatefulWidget {
  @override
  _CameraScreenState createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  File? _image;
  final ImagePicker _picker = ImagePicker();
  final CatalogRepository _catalogRepository = CatalogRepository();
  // Ties each quick-scan result to the auth session it was obtained in.
  final ScanSessionGuard _sessionGuard =
      ScanSessionGuard(authUserSource: AuthUserSource());
  bool _isLoading = false;
  Map<String, int> foundObjects = {};
  List<CatalogBuild> modelsCanBeBuilt = [];
  late Future<List<CatalogBuild>> _futureModelsCanBeBuilt;
  bool _useAdvancedModel = false;
  // 'camera' or 'gallery': where the current photo came from (scan source).
  String? _imageSource;
  // Bumped on every new photo, so a response for an older photo is ignored.
  int _imageGeneration = 0;

  static const String _sessionChangedMessage =
      'Este resultado se obtuvo con otra sesión o con otra foto. Vuelve a '
      'analizar la foto con tu sesión actual para guardarlo.';

  @override
  void initState() {
    super.initState();
    _sessionGuard.start();
  }

  @override
  void dispose() {
    _sessionGuard.dispose();
    super.dispose();
  }

  // Funciones para tomar foto y elegir de la galería

  Future<void> _takePhoto() async {
    final pickedFile = await _picker.pickImage(source: ImageSource.camera);

    if (pickedFile != null) {
      setState(() {
        _image = File(pickedFile.path);
        _imageSource = 'camera';
        _imageGeneration++;
      });
    }
  }

  Future<void> _chooseFromGallery() async {
    final pickedFile = await _picker.pickImage(source: ImageSource.gallery);

    if (pickedFile != null) {
      setState(() {
        _image = File(pickedFile.path);
        _imageSource = 'gallery';
        _imageGeneration++;
      });
    }
  }

  // Funcion para enviar la imagen a la API

  Future<void> _sendImageOriginal() async {
    if (_image == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No image selected')),
      );
      return;
    }

    if (AppConfig.roboflowApiKey.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                'Falta configurar ROBOFLOW_API_KEY para poder detectar piezas.')),
      );
      return;
    }

    // The photo this request is about; a newer photo invalidates its result.
    final generation = _imageGeneration;
    final image = _image!;
    final source = _imageSource;
    // ...and the session it runs in, fixed before any async work.
    final ticket = _sessionGuard.begin(photoGeneration: generation);

    setState(() {
      _isLoading = true;
    });

    try {
      //                DESCOMENTAR ESTO SI VAMOS A HACER REZISE DE IMAGEN
      // Read the image as bytes and resize
      // final bytes = await _image!.readAsBytes();
      // final img = img_lib.decodeImage(bytes);
      // if (img == null) throw Exception('Failed to decode image');
      // final resized = img_lib.copyResize(
      //   img,
      //   width: 1500,
      //   height: 1500,
      //   interpolation: img_lib.Interpolation.linear
      // );
      // final resizedBytes = img_lib.encodeJpg(resized);
      // // Encode the resized image to Base64
      // String base64Image = base64Encode(resizedBytes);

      //                DESCOMENTAR ESTO PARA MANDAR LA IMAGEN TAMAÑO ORIGINAL
      final bytes = await image.readAsBytes();
      final img = img_lib.decodeImage(bytes);
      if (img == null) throw Exception('Failed to decode image');
      // Encode the original image bytes to Base64
      String base64Image = base64Encode(bytes);

      // Optional: Print the Base64 string length to verify
      print('Base64 Image Length: ${base64Image.length}');

      // aedifica/12 with a provisional 50% cut-off (REST scale 0–100). The
      // URI carries the key: never log it.
      final uri = detectorRequestUri(AppConfig.roboflowApiKey);

      // Send the POST request with application/x-www-form-urlencoded
      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        body: base64Image, // Sending the Base64 string as the body
      );

      // Check the response status
      if (response.statusCode == 200) {
        // Parse the JSON response
        final responseData = jsonDecode(response.body);

        // A newer photo was chosen while this one was being analyzed: its
        // result must not replace (or be saved as) the new photo's.
        if (!mounted || generation != _imageGeneration) return;

        // The body is not logged: only how many boxes came back.
        final rawPredictions =
            responseData is Map ? responseData['predictions'] : null;
        final predictionCount =
            rawPredictions is List ? rawPredictions.length : 0;
        debugPrint('Detector response: $predictionCount predictions');

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Se envió la imagen correctamente')),
        );

        // Individual predictions for "Revisar y guardar". The aggregated
        // counts below are computed exactly as before and don't depend on it.
        DetectorResult? savable;
        String? notSavableReason;
        try {
          savable = parseDetectorResponse(responseData);
        } on DetectorResponseException catch (error) {
          notSavableReason = error.message;
        }
        final saveResult = savable;
        // Saving is offered only to a session that was signed in when the
        // analysis started, and only while that same session is current.
        final offerSave = ticket.userId != null;
        final sessionStillValid =
            _sessionGuard.canSave(ticket, photoGeneration: generation);

        // Only the supported class_id/label pairs count, here and in the
        // build compatibility that follows; the rest is reported, not shown.
        foundObjects = countDetectedClasses(responseData);
        final ignoredCount = predictionCount -
            foundObjects.values.fold<int>(0, (sum, n) => sum + n);
        showDialog(
          context: context,
          builder: (BuildContext context) {
            return AlertDialog(
              title: Text('Objetos detectados'),
              content: SingleChildScrollView(
                child: Column(
                  children: foundObjects.entries.map<Widget>((entry) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          CachedNetworkImage(
                            imageUrl: AppConfig.catalogAssetUrl(
                                'parts/${entry.key}.png'),
                            width: 80,
                            height: 80,
                            fit: BoxFit.contain,
                            placeholder: (context, url) => const Center(
                              child: CircularProgressIndicator(),
                            ),
                            errorWidget: (context, url, error) =>
                                CachedNetworkImage(
                              imageUrl: AppConfig.catalogAssetUrl(null),
                              fit: BoxFit.contain,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            'Pieza ${entry.key}',
                            style: const TextStyle(fontSize: 16),
                          ),
                          const Spacer(),
                          Text(
                            'x${entry.value}',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const Spacer(),
                        ],
                      ),
                    );
                  }).toList() +
                      _quickResultNotes(
                        isEmpty: foundObjects.isEmpty,
                        ignoredCount: ignoredCount,
                        notSavableReason: !offerSave
                            ? null
                            : !sessionStillValid
                                ? _sessionChangedMessage
                                : notSavableReason,
                      ),
                ),
              ),
              actions: [
                if (offerSave && source != null)
                  TextButton(
                    onPressed: sessionStillValid &&
                            saveResult != null &&
                            saveResult.predictions.isNotEmpty
                        ? () {
                            Navigator.of(context).pop(); // Close the dialog
                            _openReview(ticket, saveResult, image, source);
                          }
                        : null,
                    child: const Text('Revisar y guardar'),
                  ),
                TextButton(
                  child: Text('OK'),
                  onPressed: () {
                    Navigator.of(context).pop(); // Close the dialog
                    _showModelsToBeBuilt(foundObjects);
                  },
                ),
              ],
            );
          },
        );
      } else {
        // Status only: the body may echo request details.
        debugPrint('Detector request failed: HTTP ${response.statusCode}');

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to upload image')),
        );
      }
    } catch (e) {
      // Type only: an http ClientException's message includes the URI, and
      // with it the api_key.
      debugPrint('Detector request failed: ${e.runtimeType}');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('An error occurred')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  List<Widget> _quickResultNotes({
    required bool isEmpty,
    required int ignoredCount,
    required String? notSavableReason,
  }) {
    return [
      if (isEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(ignoredCount > 0
              ? 'No se reconocieron piezas.'
              : 'No se detectaron piezas.'),
        ),
      if (ignoredCount > 0)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            ignoredCount == 1
                ? '1 detección no corresponde a una pieza reconocida y no se '
                    'cuenta.'
                : '$ignoredCount detecciones no corresponden a una pieza '
                    'reconocida y no se cuentan.',
          ),
        ),
      if (notSavableReason != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            notSavableReason,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        ),
    ];
  }

  /// Opens the review of [result] as a new draft owned by the session in
  /// [ticket], if that session and photo are still current. The draft (and
  /// its scan id) is created here, once, on the explicit tap; nothing is
  /// written just because a photo was analyzed.
  void _openReview(
    ScanCaptureTicket ticket,
    DetectorResult result,
    File image,
    String source,
  ) {
    if (!mounted) return;
    final draft = _sessionGuard.draftFor(
      ticket,
      photoGeneration: _imageGeneration,
      result: result,
      source: source,
      image: FileImage(image),
    );
    if (draft == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(_sessionChangedMessage)),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => ScanReviewPage(draft: draft),
      ),
    );
  }

  Future<void> _sendImageDoubleModel() async {
    if (_image == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No image selected')),
      );
      return;
    }

    if (AppConfig.roboflowApiKey.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text(
                'Falta configurar ROBOFLOW_API_KEY para poder detectar piezas.')),
      );
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      // Read the image as bytes and decode it using image library
      final bytes = await _image!.readAsBytes();
      final img = img_lib.decodeImage(bytes);
      if (img == null) throw Exception('Failed to decode image');

      // Encode the original image bytes to Base64
      String base64Image = base64Encode(bytes);

      // Optional: Print the Base64 string length to verify
      print('Base64 Image Length: ${base64Image.length}');

      // Define your API key and endpoint details
      final apiKey = AppConfig.roboflowApiKey;
      final workspace = 'lego-brick-detector-xvqkq'; // Your workspace
      final modelVersion = '2'; // Model version 2

      // Construct the URI with query parameters
      final uri =
          Uri.parse('https://detect.roboflow.com/$workspace/$modelVersion')
              .replace(queryParameters: {
        'api_key': apiKey,
        'confidence': '0.3',
        'format': 'json'
      });

      // Send the POST request with application/x-www-form-urlencoded
      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded',
        },
        body: base64Image, // Sending the Base64 string as the body
      );

      // Check the response status
      if (response.statusCode == 200) {
        // Parse the JSON response
        final responseData = jsonDecode(response.body);

        // The response body is not logged.

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Image sent successfully')),
        );

        // Now, for each prediction, crop the image with 10% margin and send it to model version 4
        List<Map<String, dynamic>> predictions =
            List<Map<String, dynamic>>.from(responseData['predictions'] ?? []);
        Map<String, int> foundObjectsModel4 =
            {}; // To store unique detected classes

        for (var prediction in predictions) {
          // Extract bounding box parameters as doubles for precision
          double x = prediction['x'];
          double y = prediction['y'];
          double width = prediction['width'];
          double height = prediction['height'];

          // Calculate 10% margin
          double marginWidth = width * 0.1;
          double marginHeight = height * 0.1;

          // Adjusted bounding box with margin
          double left = x - (width / 2) - marginWidth;
          double top = y - (height / 2) - marginHeight;
          double right = x + (width / 2) + marginWidth;
          double bottom = y + (height / 2) + marginHeight;

          // Ensure the coordinates are within the image bounds
          left = left.clamp(0.0, img.width.toDouble());
          top = top.clamp(0.0, img.height.toDouble());
          right = right.clamp(0.0, img.width.toDouble());
          bottom = bottom.clamp(0.0, img.height.toDouble());

          // Calculate new width and height
          double croppedWidth = right - left;
          double croppedHeight = bottom - top;

          // Convert to integers for cropping
          int leftInt = left.toInt();
          int topInt = top.toInt();
          int croppedWidthInt = croppedWidth.toInt();
          int croppedHeightInt = croppedHeight.toInt();

          // Now crop the image
          img_lib.Image croppedImage = img_lib.copyCrop(img,
              x: leftInt,
              y: topInt,
              width: croppedWidthInt,
              height: croppedHeightInt);

          // // Before sending cropped image to model version 4, display it to the user and wait for 'OK'
          // // Convert the cropped image to bytes for display
          // List<int> displayCroppedBytes = img_lib.encodePng(croppedImage);
          //
          // // Now, create an Image widget using the bytes
          // Widget croppedImageWidget = Image.memory(Uint8List.fromList(displayCroppedBytes));
          //
          // // Await user confirmation
          // await showDialog(
          //   context: context,
          //   builder: (BuildContext context) {
          //     return AlertDialog(
          //       title: Text('Cropped Image with Margin'),
          //       content: SingleChildScrollView(
          //         child: Column(
          //           mainAxisSize: MainAxisSize.min,
          //           children: [
          //             croppedImageWidget,
          //             SizedBox(height: 20),
          //             Text('Do you want to send this image to the model?'),
          //           ],
          //         ),
          //       ),
          //       actions: [
          //         TextButton(
          //           child: Text('OK'),
          //           onPressed: () {
          //             Navigator.of(context).pop(); // Close the dialog
          //           },
          //         ),
          //       ],
          //     );
          //   },
          // );

          // Encode the cropped image to Base64
          List<int> croppedBytes = img_lib.encodeJpg(croppedImage);
          String base64CroppedImage = base64Encode(croppedBytes);

          // Now send the cropped image to model version 4
          final workspaceAedifica = 'aedifica'; // Your workspace
          final modelVersionAedifica =
              '3'; // Model version 2 (la que se entrenó solo con imagenes individuales)

          // Construct the URI with query parameters for model version 4
          final uri4 = Uri.parse(
                  'https://detect.roboflow.com/$workspaceAedifica/$modelVersionAedifica')
              .replace(queryParameters: {
            'api_key': apiKey,
            'confidence': '0.7',
            'format': 'json'
          });

          // Send the POST request with application/x-www-form-urlencoded
          final croppedResponse = await http.post(
            uri4,
            headers: {
              'Content-Type': 'application/x-www-form-urlencoded',
            },
            body: base64CroppedImage, // Sending the Base64 string as the body
          );

          // Handle the response from model version 4
          if (croppedResponse.statusCode == 200) {
            final croppedResponseData = jsonDecode(croppedResponse.body);

            // Extract the first prediction
            List<dynamic> predictionsModel4 =
                croppedResponseData['predictions'] ?? [];
            if (predictionsModel4.isNotEmpty) {
              var firstPrediction = predictionsModel4[0];
              String predictedClass = firstPrediction['class'].toString();

              // If not already in foundObjectsModel4, add it
              foundObjectsModel4[predictedClass] =
                  (foundObjectsModel4[predictedClass] ?? 0) + 1;
              print("======= found objects model $modelVersionAedifica: ");
              print(foundObjectsModel4);
            }
          } else {
            debugPrint(
                'Error from aedifica model: HTTP ${croppedResponse.statusCode}');
          }
        }

        // Now you can use foundObjectsModel4 as needed, e.g., display in a dialog
        foundObjects = foundObjectsModel4;

        // Show the response in an alert dialog
        showDialog(
          context: context,
          builder: (BuildContext context) {
            return AlertDialog(
              title: Text('Objetos detectados'),
              content: SingleChildScrollView(
                child: Column(
                  children: foundObjects.entries.map((entry) {
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: [
                          CachedNetworkImage(
                            imageUrl: AppConfig.catalogAssetUrl(
                                'parts/${entry.key}.png'),
                            width: 80,
                            height: 80,
                            fit: BoxFit.contain,
                            placeholder: (context, url) => const Center(
                              child: CircularProgressIndicator(),
                            ),
                            errorWidget: (context, url, error) =>
                                CachedNetworkImage(
                              imageUrl: AppConfig.catalogAssetUrl(null),
                              fit: BoxFit.contain,
                            ),
                          ),
                          const Spacer(),
                          Text(
                            'Pieza ${entry.key}',
                            style: const TextStyle(fontSize: 16),
                          ),
                          const Spacer(),
                          Text(
                            'x${entry.value}',
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const Spacer(),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
              actions: [
                TextButton(
                  child: Text('OK'),
                  onPressed: () {
                    Navigator.of(context).pop(); // Close the dialog
                    _showModelsToBeBuilt(foundObjects);
                  },
                ),
              ],
            );
          },
        );
      } else {
        // Status only: the body may echo request details.
        debugPrint('Detector request failed: HTTP ${response.statusCode}');

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to upload image')),
        );
      }
    } catch (e) {
      // Type only: an http ClientException's message includes the URI, and
      // with it the api_key.
      debugPrint('Detector request failed: ${e.runtimeType}');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('An error occurred')),
      );
    } finally {
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _showModelsToBeBuilt(Map<String, int> foundObjects) async {
    try {
      setState(() {
        _isLoading = true;
      });

      print("Dentro de showModelsToBeBuilt, foundObjects: $foundObjects");
      modelsCanBeBuilt = [];

      if (foundObjects.isEmpty) {
        print("No se encontraron objetos");
        setState(() {
          modelsCanBeBuilt = [];
          _isLoading = false;
        });
        _loadFilteredModels(modelsCanBeBuilt);

        return;
      }

      // Fetch every build with its BOM in one round trip, then filter
      // client-side — with only 13 builds/26 requirements this avoids the
      // per-model N+1 queries the previous per-piece lookup used.
      final builds = await _catalogRepository.listBuilds();
      final validModels = CatalogRepository.findCompatibleBuilds(
        builds: builds,
        availableQuantities: foundObjects,
      );

      modelsCanBeBuilt = validModels;

      setState(() {
        modelsCanBeBuilt = validModels;
        _isLoading = false;
      });
      _loadFilteredModels(modelsCanBeBuilt);
    } catch (e) {
      print("Error: $e");
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _loadFilteredModels(List<CatalogBuild> modelsCanBeBuilt) async {
    _futureModelsCanBeBuilt = Future.value(modelsCanBeBuilt);

    // SOLO PRINT:
    _futureModelsCanBeBuilt.then((models) {
      print("Models that can be built:");
      for (var model in models) {
        print(model);
      }
    }).catchError((error) {
      print("Error fetching models: $error");
    });

    setState(() {});

    showModalBottomSheet(
      context: context,
      isScrollControlled: true, // This allows the bottom sheet to be larger
      backgroundColor: Colors.transparent,
      builder: (BuildContext context) {
        return DraggableScrollableSheet(
          initialChildSize: 0.6, // Initial height (60% of screen)
          minChildSize: 0.2, // Minimum height when dragged down
          maxChildSize: 0.9, // Maximum height when dragged up
          builder: (context, scrollController) {
            return Container(
              decoration: BoxDecoration(
                color: Theme.of(context).scaffoldBackgroundColor,
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: Column(
                children: [
                  // Handle bar at the top
                  Container(
                    margin: EdgeInsets.symmetric(vertical: 10),
                    height: 4,
                    width: 40,
                    decoration: BoxDecoration(
                      color: Colors.grey[300],
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  // Title
                  Padding(
                    padding: const EdgeInsets.all(16.0),
                    child: Text(
                      'Modelos que puedes construir',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  // List of models
                  Expanded(
                    child: FutureBuilder<List<CatalogBuild>>(
                      future: _futureModelsCanBeBuilt,
                      builder: (context, snapshot) {
                        if (snapshot.connectionState ==
                            ConnectionState.waiting) {
                          return Center(child: CircularProgressIndicator());
                        }

                        if (snapshot.hasError) {
                          return Center(
                            child: Text('Error: ${snapshot.error}'),
                          );
                        }

                        if (!snapshot.hasData || snapshot.data!.isEmpty) {
                          return Center(
                            child: Padding(
                              padding: const EdgeInsets.all(16.0),
                              child: Text(
                                  'No se encontraron modelos que se puedan construir con las piezas encontradas.'),
                            ),
                          );
                        }

                        final models = snapshot.data!;
                        return ListView.builder(
                          cacheExtent: 9999,
                          itemCount: models.length,
                          itemBuilder: ((context, index) {
                            final legoModel = models[index];
                            return LegoBuildCard(
                              legoBuild: LegoBuild.fromCatalogBuild(legoModel),
                            );
                          }),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: Text('Inicio'),
      ),
      body: SingleChildScrollView(
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _image == null
                  ? const Text(
                      '¡Toma una foto o elige una de tu galería para comenzar!',
                      softWrap: true,
                      textAlign: TextAlign.center,
                      style:
                          TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    )
                  : ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.of(context).size.height *
                            0.5, // 50% of screen height
                        maxWidth: MediaQuery.of(context).size.width *
                            0.9, // 90% of screen width
                      ),
                      child: Image.file(
                        _image!,
                        fit: BoxFit.contain,
                      ),
                    ),
              SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FloatingActionButton(
                    onPressed: _takePhoto,
                    tooltip: 'Tomar foto',
                    child: Icon(Icons.camera_alt),
                    heroTag: 'camera',
                  ),
                  SizedBox(width: 20),
                  FloatingActionButton(
                    onPressed: _chooseFromGallery,
                    tooltip: 'Elegir de la galería',
                    child: Icon(Icons.photo_library),
                    heroTag: 'gallery',
                  ),
                ],
              ),
              SizedBox(height: 20),
              // Add the SwitchListTile here
              SwitchListTile(
                title: Text('Usar modelo avanzado (más lento)'),
                value: _useAdvancedModel,
                onChanged: (bool value) {
                  setState(() {
                    _useAdvancedModel = value;
                  });
                },
              ),
              SizedBox(height: 10),
              _isLoading
                  ? CircularProgressIndicator()
                  : ElevatedButton(
                      onPressed: _image !=
                              null // Ensure an image is selected before allowing to press the button
                          ? () {
                              if (_useAdvancedModel) {
                                _sendImageDoubleModel();
                              } else {
                                _sendImageOriginal();
                              }
                            }
                          : null,
                      child: Text('Buscar modelos'),
                    ),
            ],
          ),
        ),
      ),
    );
  }
}

// Funcion para parsear el JSON de la respuesta de la API: cantidad por pieza
// detectada (flujo rápido). Only predictions whose class_id and label form
// one of [quickScanSupportedClasses] count; residual outputs, mismatched
// pairs and malformed entries are skipped (the quick scan is temporary and
// never written; the persisted flow keeps every box for review).
Map<String, int> countDetectedClasses(Object? responseData) {
  final pieceCount = <String, int>{};
  final predictions =
      responseData is Map ? responseData['predictions'] : null;
  if (predictions is! List) return pieceCount;

  for (final prediction in predictions) {
    if (prediction is! Map) continue;
    final classId = prediction['class_id'];
    final label = prediction['class'];
    if (classId is! num ||
        !classId.isFinite ||
        classId != classId.truncate() ||
        label is! String) {
      continue;
    }
    final part = quickScanSupportedClasses[classId.toInt()];
    if (part == null || part != label) continue;
    pieceCount[part] = (pieceCount[part] ?? 0) + 1;
  }

  return pieceCount;
}
