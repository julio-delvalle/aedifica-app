import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/ui/inventory/build_compatibility_page.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart'
    show PartImageBuilder;
import 'package:camera_test_app/ui/models/lego_build_model.dart';
import 'package:camera_test_app/ui/widgets/lego_build_card.dart';
import 'package:flutter/material.dart';

/// The «Descubrir» tab: catalog search and recommendations, plus the entry
/// to the builds that can be made with the user's inventory (M3.3).
class SearchMainPage extends StatefulWidget {
  const SearchMainPage({
    super.key,
    this.catalogRepository,
    this.inventoryRepository,
    this.authUserSource,
    this.partImageBuilder,
    this.coverImageBuilder,
  });

  /// Injected in tests; defaults to the Supabase-backed catalog.
  final CatalogRepository? catalogRepository;

  /// Injected in tests; created only when the builds screen opens otherwise.
  final InventoryRepository? inventoryRepository;
  final AuthUserSource? authUserSource;
  final PartImageBuilder? partImageBuilder;
  final PartImageBuilder? coverImageBuilder;

  @override
  State<SearchMainPage> createState() => _SearchMainPageState();
}

class _SearchMainPageState extends State<SearchMainPage> {
  late final CatalogRepository _catalogRepository;
  InventoryRepository? _inventoryRepository;
  AuthUserSource? _authUserSource;
  late Future<List<CatalogBuild>> _futureModels;
  List<CatalogBuild> _allModels = [];
  List<CatalogBuild> _filteredModels = [];

  @override
  void initState() {
    super.initState();
    _catalogRepository = widget.catalogRepository ?? CatalogRepository();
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

  /// Opens «Construcciones con mi inventario» on this tab's navigator. It
  /// reads the balances itself; without a session it only invites to sign in.
  void _openCompatibility() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => BuildCompatibilityPage(
          catalogRepository: _catalogRepository,
          inventoryRepository: _inventoryRepository ??=
              widget.inventoryRepository ?? InventoryRepository(),
          authUserSource: _authUserSource ??=
              widget.authUserSource ?? AuthUserSource(),
          partImageBuilder: widget.partImageBuilder,
          coverImageBuilder: widget.coverImageBuilder,
        ),
      ),
    );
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
        title: const Text('Descubrir'),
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
              // The screen's main action: the app's primary colour, with
              // its matching on-primary colour for text and icons.
              Card(
                key: const ValueKey('compatibility-card'),
                margin: const EdgeInsets.only(bottom: 12),
                color: Theme.of(context).colorScheme.primary,
                child: ListTile(
                  iconColor: Theme.of(context).colorScheme.onPrimary,
                  textColor: Theme.of(context).colorScheme.onPrimary,
                  leading: const Icon(Icons.construction),
                  title: const Text('Buscar construcciones disponibles',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: const Text(
                      'Consulta qué puedes construir con tu inventario'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _openCompatibility,
                ),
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
