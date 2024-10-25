import 'package:flutter/material.dart';
import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'package:supabase_flutter/supabase_flutter.dart';

class CameraScreen extends StatefulWidget {

  @override
  _CameraScreenState createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  File? _image;
  final ImagePicker _picker = ImagePicker();
  bool _isLoading = false;
  Map<String, int> foundObjects = {};
  List<int> modelsCanBeBuilt = [];




  // Funciones para tomar foto y elegir de la galería

  Future<void> _takePhoto() async {
    final pickedFile = await _picker.pickImage(source: ImageSource.camera);

    if(pickedFile != null) {
      setState(() {
        _image = File(pickedFile.path);
      });
    }
  }

  Future<void> _chooseFromGallery() async {
    final pickedFile = await _picker.pickImage(source: ImageSource.gallery);

    if(pickedFile != null) {
      setState(() {
        _image = File(pickedFile.path);
      });
    }
  }

  // Funcion para enviar la imagen a la API

  Future<void> _sendImage() async {
    if (_image == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('No image selected')),
      );
      return;
    }

    setState(() {
      _isLoading = true;
    });

    try {
      // Read the image as bytes
      final bytes = await _image!.readAsBytes();

      // Encode the image to Base64
      String base64Image = base64Encode(bytes);

      // Optional: Print the Base64 string length to verify
      print('Base64 Image Length: ${base64Image.length}');

      // Define your API key and endpoint details
      final apiKey = 'GieaCkX0VOqdFvB5SAc5'; // Replace with your actual API key
      final workspace = 'aedifica'; // Your workspace
      final modelVersion = '1'; // Your model version

      // Construct the URI with query parameters
      final uri = Uri.parse('https://detect.roboflow.com/$workspace/$modelVersion')
          .replace(queryParameters: {'api_key': apiKey});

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

        // Handle the JSON data as needed
        print('Success: $responseData');

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Se envió la imagen correctamente')),
        );

        // Show the response in an alert dialog
        foundObjects = _decodeDetectedItems(responseData);
        showDialog(
          context: context,
          builder: (BuildContext context) {
            return AlertDialog(
              title: Text('Objetos detectados'),
              content: SingleChildScrollView(
                child: Text(
                  foundObjects.toString(),
                  style: TextStyle(fontSize: 14),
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
        // Handle server errors
        print('Error: ${response.statusCode} - ${response.body}');

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to upload image')),
        );
      }
    } catch (e) {
      // Handle any exceptions
      print('Exception: $e');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('An error occurred')),
      );
    } finally {
       setState(() {
         _isLoading = false;
       });
     }
  }



  // Funcion para parsear el JSON de la respuesta de la API
  Map<String, int> _decodeDetectedItems(Map<String, dynamic> responseData) {
  Map<String, int> pieceCount = {};
  List<dynamic> predictions = responseData['predictions'] ?? [];

  for (var prediction in predictions) {
    String pieceId = prediction['class'].toString();
    // Increment the count for this piece ID, or initialize it to 1 if it's the first occurrence
    pieceCount[pieceId] = (pieceCount[pieceId] ?? 0) + 1;
  }

  return pieceCount;
}


Future<void> _showModelsToBeBuilt(Map<String, int> foundObjects) async {
  try {
    setState(() {
      _isLoading = true;
    });

    print("Dentro de showModelsToBeBuilt, foundObjects: $foundObjects");
    modelsCanBeBuilt = [];

    if(foundObjects.isEmpty) {
      print("No se encontraron objetos");
      return;
    }

    final supabase = Supabase.instance.client;

    // First, get all models that contain ANY of the found pieces
    final response = await supabase
      .from('lego_model_pieces')
      .select('model_id, piece_id, quantity')
      .inFilter('piece_id', foundObjects.keys.toList());

    // Group the response by model_id
    Map<int, Map<String, int>> modelPieces = {};
    for (var row in response) {
      int modelId = row['model_id'];
      String pieceId = row['piece_id'].toString();
      int quantity = row['quantity'];

      modelPieces[modelId] = modelPieces[modelId] ?? {};
      modelPieces[modelId]![pieceId] = quantity;
    }

    // Check each model if it can be built with the found pieces
    List<int> validModels = [];
    for (var entry in modelPieces.entries) {
      int modelId = entry.key;
      Map<String, int> requiredPieces = entry.value;
      bool canBuild = true;

      // Get all required pieces for this model
      final modelRequirements = await supabase
        .from('lego_model_pieces')
        .select('piece_id, quantity')
        .eq('model_id', modelId);

      // Check if we have enough of each required piece
      for (var requirement in modelRequirements) {
        String pieceId = requirement['piece_id'].toString();
        int requiredQuantity = requirement['quantity'];
        
        // If we don't have the piece or don't have enough quantity
        if (!foundObjects.containsKey(pieceId) || 
            (foundObjects[pieceId] ?? 0) < requiredQuantity) {
          canBuild = false;
          break;
        }
      }

      if (canBuild) {
        validModels.add(modelId);
      }
    }

    modelsCanBeBuilt = validModels;
    print("Models that can be built: $modelsCanBeBuilt");

    setState(() {
      modelsCanBeBuilt = validModels;
      _isLoading = false;
    });
  } catch (e) {
    print("Error: $e");
    setState(() {
      _isLoading = false;
    });
  }
}

  // //Funcion para mostrar los modelos que se pueden construir con los objetos encontrados
  // void _showModelsToBeBuilt(Map<String, int> foundObjects){
  //   print("Dentro de showModelsToBeBuilt, foundObjects: $foundObjects");
  //   // Create a copy of foundObjects
  //   Map<String, int> foundObjectsCopy = Map.from(foundObjects);
  //   modelsCanBeBuilt = [];


  //   if(foundObjectsCopy.isEmpty){
  //     print("No se encontraron objetos");
  //   }else{
  //     var firstFoundPiece = foundObjectsCopy.keys.first;
  //     foundObjectsCopy.remove(firstFoundPiece);
  //     print("Removed first item. Updated foundObjectsCopy: $foundObjectsCopy");

  //     // Get Supabase client
  //     final supabase = Supabase.instance.client;

  //     // Query the lego_model_pieces table
  //     final response = supabase
  //         .from('lego_model_pieces')
  //         .select('model_id')
  //         .eq('piece_id', firstFoundPiece)
  //         .lte('quantity', foundObjects[firstFoundPiece]!);

  //     print("Se obtuvo primera respuesta de modelos:");
  //     response.then((data) {
  //       print("Response data: $data");
        
  //       if (data != null && data.isNotEmpty) {
  //         // Si no está vacío, se encontró al menos un modelo que tiene esas piezas
  //         List<int> modelIds = data.map<int>((item) => item['model_id'] as int).toList();
  //         print("Model IDs encontrados pasada 1: $modelIds");
  //         modelsCanBeBuilt = modelIds;

          


  //         // Si hay más piezas para checkear, hace un while con el resto de piezas, 
  //         //TOMANDO SOLO LOS MODELOS QUE LLEVAN TODAS LAS PIEZAS
  //         while(foundObjectsCopy.isNotEmpty){
  //           var nextFoundPiece = foundObjectsCopy.keys.first;
  //           foundObjectsCopy.remove(nextFoundPiece);
  //           print("Removed next item. Updated foundObjectsCopy: $foundObjectsCopy, foundPiece: $nextFoundPiece");

  //           final response = supabase
  //             .from('lego_model_pieces')
  //             .select('model_id')
  //             .eq('piece_id', nextFoundPiece)
  //             .lte('quantity', foundObjects[nextFoundPiece]!)
  //             .inFilter('model_id', modelIds);

  //           response.then((data) {
  //             modelIds = data.map<int>((item) => item['model_id'] as int).toList();
  //             modelsCanBeBuilt = modelIds;
  //             print("Response data pasada (n): $modelsCanBeBuilt");
  //           });
  //         }
  //       } else {
  //         print("No se encontró ningún modelo con las piezas encontradas");
  //       }
  //     }).catchError((error) {
  //       print("Error al consultar a Supabase: $error");
  //     });
  //   }

  // }





  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: Text('Inicio'),
      ),
      body: SingleChildScrollView( // Add scroll capability
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _image == null ? 
                  const Text('¡Toma una foto o elige una de tu galería para comenzar!', 
                    softWrap: true, 
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ) 
              :
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.of(context).size.height * 0.5, // 50% of screen height
                      maxWidth: MediaQuery.of(context).size.width * 0.9, // 90% of screen width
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
                  ),
                  SizedBox(width: 20),
                  FloatingActionButton(
                    onPressed: _chooseFromGallery,
                    tooltip: 'Elegir de la galería',
                    child: Icon(Icons.photo_library),
                  ),
                ],
              ),
              SizedBox(height: 20),
              _isLoading
                ? CircularProgressIndicator()
                : ElevatedButton(
                    onPressed: _sendImage,
                    child: Text('Enviar Imagen'),
                  ),
            ],
          ),
        ),
      ),
    );
  }
}
