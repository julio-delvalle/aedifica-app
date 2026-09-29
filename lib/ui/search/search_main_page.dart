import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';
import 'package:camera_test_app/ui/widgets/lego_build_card.dart';
import 'package:flutter/material.dart';

class SearchMainPage extends StatefulWidget {
  const SearchMainPage({super.key});

  @override
  State<SearchMainPage> createState() => _SearchMainPageState();
}

class _SearchMainPageState extends State<SearchMainPage> {
  final CatalogRepository _catalogRepository = CatalogRepository();
  late Future<List<CatalogBuild>> _futureModels;
  List<CatalogBuild> _allModels = [];
  List<CatalogBuild> _filteredModels = [];

  @override
  void initState() {
    super.initState();
    // Initialize the future in initState
    _loadData();
  }

  Future<void> _loadData() async {
    try {
      _futureModels = _catalogRepository.listBuilds();
      final models = await _futureModels;

      if (mounted) {
        // Check if widget is still mounted
        setState(() {
          _allModels = models;
          _filteredModels = models;
        });
      }
    } catch (e) {
      print('Error loading models: $e');
      // Optionally show a snackbar or other error indication
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error loading models: $e')),
        );
      }
    }
  }

  void _filterModels(String query) {
    setState(() {
      if (query.isEmpty) {
        _filteredModels = _allModels;
      } else {
        _filteredModels = _allModels
            .where((model) =>
                model.name.toLowerCase().contains(query.toLowerCase()))
            .toList();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Buscar'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
      ),
      body: RefreshIndicator(
        onRefresh: _loadData,
        child: Padding(
          padding: const EdgeInsets.all(12.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SearchAnchor(
                  builder: (BuildContext context, SearchController controller) {
                return SearchBar(
                  controller: controller,
                  padding: const WidgetStatePropertyAll<EdgeInsets>(
                      EdgeInsets.symmetric(horizontal: 16.0)),
                  // onTap: () {
                  //   controller.openView();
                  // },
                  onChanged: (query) {
                    _filterModels(query);
                  },
                  leading: const Icon(Icons.search),
                );
              }, suggestionsBuilder:
                      (BuildContext context, SearchController controller) {
                return _filteredModels.map((model) {
                  return ListTile(
                    title: Text(model.name),
                    onTap: () {
                      setState(() {
                        controller.closeView(model.name);
                        _filterModels(model.name);
                      });
                    },
                  );
                }).toList();
              }),
              const SizedBox(height: 15),
              const Divider(
                height: 20,
                thickness: 1,
                color: Colors.grey,
              ),
              const Text('Recomendaciones',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                  textAlign: TextAlign.left),
              Expanded(
                  child: FutureBuilder<List<CatalogBuild>>(
                future: _futureModels,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }

                  if (snapshot.hasError) {
                    return Center(child: Text('Error: ${snapshot.error}'));
                  }

                  if (!snapshot.hasData || snapshot.data!.isEmpty) {
                    return const Center(child: Text('No data available'));
                  }

                  return ListView.builder(
                    cacheExtent: 9999,
                    itemCount: _filteredModels.length,
                    itemBuilder: ((context, index) {
                      final legoModel = _filteredModels[index];
                      return LegoBuildCard(
                        legoBuild: LegoBuild.fromCatalogBuild(legoModel),
                      );
                    }),
                  );
                },
              )),
            ],
          ),
        ),
      ),
    );
  }
}
