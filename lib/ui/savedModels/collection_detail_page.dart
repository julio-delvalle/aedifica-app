import 'package:flutter/material.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';
import 'package:camera_test_app/ui/models/saved_collection_model.dart';
import 'package:camera_test_app/ui/widgets/lego_build_card.dart';
import 'package:camera_test_app/config/app_config.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class CollectionDetailPage extends StatefulWidget {
  final SavedCollection collection;

  const CollectionDetailPage({required this.collection, Key? key})
      : super(key: key);

  @override
  _CollectionDetailPageState createState() => _CollectionDetailPageState();
}

class _CollectionDetailPageState extends State<CollectionDetailPage> {
  // List<dynamic> _allModels = []; // All models fetched
  List<dynamic> _filteredModels = []; // Models filtered based on the collection

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    print('Loading data for collection: ${widget.collection.name}');
    try {
      final client = Supabase.instance.client;
      final models = await client.rpc('get_models_with_pieces_count');
      print('Models fetched: $models');

      List<dynamic> filteredModels = [];

      // Define the model names for each collection
      List<String> modelNames = [];
      if (widget.collection.name.toLowerCase() == 'naturaleza') {
        modelNames = ['Tree', 'Cactus In Pot', 'Mushroom'];
      } else if (widget.collection.name.toLowerCase() == 'animales') {
        modelNames = ['Dogiphant', 'Penguin', 'Duck', 'Duck 2']; // 'Duck' twice
      }

      // Filter models based on modelNames, including duplicates
      for (String modelName in modelNames) {
        var model = models.firstWhere(
              (m) => m['name'] == modelName,
          orElse: () => null,
        );
        if (model != null) {
          filteredModels.add(model);
        }
      }

      setState(() {
        // _allModels = models;
        _filteredModels = filteredModels;
      });
    } catch (e) {
      print('Error loading models: $e');
      // Handle error, e.g., show a SnackBar
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error loading models: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.collection.name),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: RefreshIndicator(
        onRefresh: _loadData,
        child: Padding(
          padding: const EdgeInsets.all(12.0),
          child: _filteredModels.isEmpty
              ? Center(
            child: const Text(
              'No hay modelos en esta colección.',
              style: TextStyle(fontSize: 16),
            ),
          )
              : ListView.builder(
            itemCount: _filteredModels.length,
            itemBuilder: (context, index) {
              final legoModel = _filteredModels[index];
              return LegoBuildCard(
                legoBuild: LegoBuild(
                  id: legoModel['id'],
                  name: legoModel['name'],
                  coverImage:
                  AppConfig.getFullImageUrl(legoModel['cover_image']),
                  originalUrl: legoModel['original_url'],
                  manualUrl: legoModel['manual_url'],
                  description: legoModel['description'],
                  numPieces: legoModel['total_pieces'],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}