import 'package:camera_test_app/dummy_data/dummy_lego_models.dart';
import 'package:camera_test_app/ui/bottom_navbar.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';
import 'package:camera_test_app/ui/models/saved_collection_model.dart';
import 'package:camera_test_app/ui/savedModels/saved_collection_card.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';


class SavedModelsPage extends StatefulWidget {
  const SavedModelsPage({super.key});

  @override
  State<SavedModelsPage> createState() => _SavedModelsPageState();
}
class _SavedModelsPageState extends State<SavedModelsPage> {
  List<SavedCollection> savedCollections = Supabase.instance.client.auth.currentUser != null ? [
    SavedCollection(id: 1, name: 'Colección 1', description: 'Descripción 1'),
    SavedCollection(id: 2, name: 'Colección 2', description: 'Descripción 2'), 
    SavedCollection(id: 3, name: 'Colección 3', description: 'Descripción 3'),
    SavedCollection(id: 4, name: 'Colección 4', description: 'Descripción 4'),
    SavedCollection(id: 5, name: 'Colección 5', description: 'Descripción 5'),
    SavedCollection(id: 6, name: 'Colección 6', description: 'Descripción 6'),
  ] : [];

  @override
  Widget build(BuildContext context) {
    final user = Supabase.instance.client.auth.currentUser;
    print('Userrrr: $user');

    return Scaffold(
      appBar: AppBar(
        title: const Text('Modelos guardados'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: user == null
          ? const Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text(
                    '¡Para guardar colecciones, debes iniciar sesión!',
                    style: TextStyle(fontSize: 16),
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            )
          : GridView.count(
              crossAxisCount: 2,
              padding: EdgeInsets.all(4.0),
              childAspectRatio: 8.0 / 9.0,
              children: savedCollections
                  .map(
                    (savedCollection) =>
                        SavedCollectionCard(savedCollection: savedCollection),
                  )
                  .toList(),
            ),
    );
  }
}
