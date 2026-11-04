import 'package:camera_test_app/data/catalog_repository.dart';

/// A thematic grouping of catalog models (Naturaleza, Animales, …). A model
/// may belong to several themes.
class BuildTheme {
  const BuildTheme({
    required this.id,
    required this.name,
    required this.buildIds,
  });

  final String id;
  final String name;

  /// builds.id of its models, in display order. Empty when the theme has no
  /// real assignments yet; the UI does not show empty themes.
  final List<String> buildIds;
}

/// Themes and the models in each one. The backend session will provide a
/// Supabase-backed implementation (see docs/ui-backend-handoff.md).
abstract class BuildThemeRepository {
  /// True while the groupings come from the provisional name mapping rather
  /// than from administered data.
  bool get isProvisional;

  Future<List<BuildTheme>> listThemes();
}

/// The groupings the app already had before the redesign (formerly in
/// SavedModelsPage and CollectionDetailPage), matched to the real catalog
/// by exact model name. Objetos and Letras y números are prepared without
/// any content: no assignment is invented.
class ProvisionalBuildThemeRepository implements BuildThemeRepository {
  ProvisionalBuildThemeRepository({required CatalogRepository catalog})
      : _catalog = catalog;

  final CatalogRepository _catalog;

  static const Map<String, (String, List<String>)> _byName = {
    'naturaleza': ('Naturaleza', ['Tree', 'Cactus In Pot', 'Mushroom']),
    'animales': ('Animales', ['Dogiphant', 'Penguin', 'Duck', 'Duck 2']),
    'objetos': ('Objetos', []),
    'letras-numeros': ('Letras y números', []),
  };

  @override
  bool get isProvisional => true;

  @override
  Future<List<BuildTheme>> listThemes() async {
    final builds = await _catalog.listBuilds();
    return [
      for (final MapEntry(key: id, value: (name, modelNames))
          in _byName.entries)
        BuildTheme(
          id: id,
          name: name,
          // «Duck» was listed twice in the old mapping; each model once.
          buildIds: <String>{
            for (final modelName in modelNames)
              if (CatalogRepository.findByName(builds, modelName)
                  case final match?)
                match.id,
          }.toList(),
        ),
    ];
  }
}
