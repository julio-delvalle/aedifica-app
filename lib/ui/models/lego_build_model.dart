import 'package:camera_test_app/data/catalog_repository.dart';

class LegoBuild {
  final String id;
  final int? legacyId;
  final String name;
  final String description;
  final String? coverImagePath;
  final String? manualPath;
  final String? sourceUrl;
  final int numPieces;
  final bool isCalculable;

  const LegoBuild({
    required this.id,
    this.legacyId,
    required this.name,
    required this.description,
    this.coverImagePath,
    this.manualPath,
    this.sourceUrl,
    required this.numPieces,
    this.isCalculable = true,
  });

  factory LegoBuild.fromCatalogBuild(CatalogBuild build) {
    return LegoBuild(
      id: build.id,
      legacyId: build.legacyId,
      name: build.name,
      description: build.description,
      coverImagePath: build.coverImagePath,
      manualPath: build.manualPath,
      sourceUrl: build.sourceUrl,
      numPieces: build.totalPieces,
      isCalculable: build.hasBom,
    );
  }
}
