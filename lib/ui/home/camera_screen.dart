import 'package:flutter/material.dart';
import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';

class CameraScreen extends StatefulWidget {

  @override
  _CameraScreenState createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  File? _image;
  final ImagePicker _picker = ImagePicker();
  bool _isLoading = false;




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
          SnackBar(content: Text('Image uploaded successfully')),
        );

        // Show the response in an alert dialog
        List<dynamic> foundObjects = _showResponseDialog(responseData);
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

  List<dynamic> _showResponseDialog(Map<String, dynamic> responseData) {
  // Extract relevant information from the response
    List<dynamic> foundObjects = [];
    List<dynamic> predictions = responseData['predictions'] ?? [];
    String model = responseData['model'] ?? 'N/A';
    String version = responseData['version'] ?? 'N/A';
    String timestamp = responseData['timestamp'] ?? 'N/A';

    // Build a string to display predictions
    String predictionsText = predictions.isNotEmpty
        ? predictions.map((prediction) {
            foundObjects.add(prediction['class']);
            return 'Class: ${prediction['class']}\n'
                'Confidence: ${(prediction['confidence'] * 100).toStringAsFixed(2)}%\n'
                'Position: (${prediction['x']}, ${prediction['y']})\n'
                'Size: ${prediction['width']}x${prediction['height']}\n';
          }).join('\n')
        : 'No objects detected.';

    // Construct the full message
    String message = '''
  Model: $model
  Version: $version
  Timestamp: $timestamp

  Predictions:
  $predictionsText
  ''';

    // Show the AlertDialog
    showDialog(
      context: context,
      builder: (BuildContext context) {
        return AlertDialog(
          title: Text('Detection Results'),
          content: SingleChildScrollView(
            child: Text(
              message,
              style: TextStyle(fontSize: 14),
            ),
          ),
          actions: [
            TextButton(
              child: Text('OK'),
              onPressed: () {
                Navigator.of(context).pop(); // Close the dialog
              },
            ),
          ],
        );
      },
    );
    return foundObjects;
  }







  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        title: Text('Inicio'),
      ),
      body: Center(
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
                Image.file(_image!), //Si no hay imagen seleccionada, muestra el texto, si hay imagen seleccionada, muestra la imagen
            SizedBox(height: 20), //SizedBox para separar los objetos 20px
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                FloatingActionButton(
                  onPressed: _takePhoto,
                  tooltip: 'Tomar foto',
                  child: Icon(Icons.camera_alt),
                ),
                SizedBox(width: 20), //SizedBox para separar los objetos 20px
                FloatingActionButton(
                  onPressed: _chooseFromGallery,
                tooltip: 'Elegir de la galería',
                  child: Icon(Icons.photo_library),
                ),
              ],
            ),
            SizedBox(height: 20), //SizedBox para separar los objetos 20px
            _isLoading
              ? CircularProgressIndicator()
              : ElevatedButton(
                  onPressed: _sendImage,
                  child: Text('Enviar Imagen'),
                ),
          ],
        ),
      ),
      
    );
  }
}
