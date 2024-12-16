import 'package:camera_test_app/ui/models/saved_collection_model.dart';
import 'package:camera_test_app/ui/savedModels/saved_collection_card.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:camera_test_app/config/app_config.dart';

class SavedModelsPage extends StatefulWidget {
  const SavedModelsPage({Key? key}) : super(key: key);

  @override
  State<SavedModelsPage> createState() => _SavedModelsPageState();
}

class _SavedModelsPageState extends State<SavedModelsPage> {
  List<SavedCollection> savedCollections = [];

  @override
  void initState() {
    super.initState();
    _initializeCollections();
  }

  Future<void> _initializeCollections() async {
    final user = Supabase.instance.client.auth.currentUser;

    if (user != null) {
      // Fetch models
      try {
        final client = Supabase.instance.client;
        final models = await client.rpc('get_models_with_pieces_count');

        // Define models for each collection
        Map<String, List<String>> collectionModelNames = {
          'Naturaleza': ['Tree', 'Cactus In Pot', 'Mushroom'],
          'Animales': ['Dogiphant', 'Penguin', 'Duck', 'Duck'],
        };

        // Create savedCollections
        List<SavedCollection> tempSavedCollections = [];

        collectionModelNames.forEach((collectionName, modelNames) {
          // Filter models for this collection
          List<dynamic> filteredModels = [];

          // Handle duplicates
          for (String modelName in modelNames) {
            var model = models.firstWhere(
                  (m) => m['name'] == modelName,
              orElse: () => null,
            );
            if (model != null) {
              filteredModels.add(model);
            }
          }

          // Get coverImage from first model
          String? coverImage;
          if (filteredModels.isNotEmpty) {
            var firstModel = filteredModels.first;
            coverImage = AppConfig.getFullImageUrl(firstModel['cover_image']);
          }

          // Create SavedCollection instance
          tempSavedCollections.add(SavedCollection(
            id: tempSavedCollections.length + 1,
            name: collectionName,
            description: 'Colección de modelos de $collectionName',
            coverImage: coverImage,
          ));
        });

        setState(() {
          savedCollections = tempSavedCollections;
        });
      } catch (e) {
        print('Error loading models: $e');
        // Handle error if necessary
      }
    } else {
      setState(() {
        savedCollections = [];
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final user = Supabase.instance.client.auth.currentUser;
    print('User: $user');

    return Scaffold(
      appBar: AppBar(
        title: const Text('Modelos Guardados'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: user == null
          ? const Center(
        child: Text(
          '¡Para guardar colecciones, debes iniciar sesión!',
          style: TextStyle(fontSize: 16),
          textAlign: TextAlign.center,
        ),
      )
          : savedCollections.isEmpty
          ? const Center(
        child: CircularProgressIndicator(), // Show a loading indicator while collections are being fetched
      )
          : GridView.count(
        crossAxisCount: 2,
        padding: const EdgeInsets.all(4.0),
        childAspectRatio: 8.0 / 9.0,
        children: savedCollections
            .map(
              (savedCollection) => SavedCollectionCard(
            savedCollection: savedCollection,
          ),
        )
            .toList(),
      ),
    );
  }
}