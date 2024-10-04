import 'package:flutter/material.dart';
import 'dart:io';
import 'package:image_picker/image_picker.dart';

class CameraScreen extends StatefulWidget {

  @override
  _CameraScreenState createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen> {
  File? _image;
  final ImagePicker _picker = ImagePicker();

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
            
          ],
        ),
      ),
      
    );
  }
}
