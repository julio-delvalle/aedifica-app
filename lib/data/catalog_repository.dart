import 'package:supabase_flutter/supabase_flutter.dart';

/// A single bill-of-materials line: a part and how many of it a build needs.
class CatalogPartRequirement {
  final String partNumber;
  final String name;
  final String? imagePath;
  final int quantityRequired;

  const CatalogPartRequirement({
    required this.partNumber,
    required this.name,
    required this.imagePath,
    required this.quantityRequired,
  });

  factory CatalogPartRequirement.fromRow(Map<String, dynamic> row) {
    final part = row['parts'] as Map<String, dynamic>?;
    return CatalogPartRequirement(
      partNumber: row['part_number'] as String,
      name: (part?['name'] as String?) ?? '',
      imagePath: part?['image_path'] as String?,
      quantityRequired: (row['quantity_required'] as num).toInt(),
    );
  }
}

/// A build (buildable model) together with its resolved bill of materials.
///
/// [legacyId] only orders/traces back to the imported catalog extract; it is
/// never used as a lookup key — [id] (the builds.id uuid) is. [hasBom] is
/// false for builds imported without requirements (legacy_id 6 and 11): they
/// can still be listed, but must be excluded from compatibility
/// recommendations.
class CatalogBuild {
  final String id;
  final int? legacyId;
  final String name;
  final String description;
  final String? coverImagePath;
  final String? manualPath;
  final String? sourceUrl;
  final int totalPieces;
  final bool hasBom;
  final List<CatalogPartRequirement> requirements;

  const CatalogBuild({
    required this.id,
    required this.legacyId,
    required this.name,
    required this.description,
    required this.coverImagePath,
    required this.manualPath,
    required this.sourceUrl,
    required this.totalPieces,
    required this.hasBom,
    required this.requirements,
  });

  factory CatalogBuild.fromRow(Map<String, dynamic> row) {
    final rawRequirements = (row['build_parts'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    final requirements =
        rawRequirements.map(CatalogPartRequirement.fromRow).toList();
    final totalPieces = requirements.fold<int>(
      0,
      (sum, requirement) => sum + requirement.quantityRequired,
    );

    return CatalogBuild(
      id: row['id'] as String,
      legacyId: (row['legacy_id'] as num?)?.toInt(),
      name: row['name'] as String,
      description: (row['description'] as String?) ?? '',
      coverImagePath: row['cover_image_path'] as String?,
      manualPath: row['manual_path'] as String?,
      sourceUrl: row['source_url'] as String?,
      totalPieces: totalPieces,
      hasBom: requirements.isNotEmpty,
      requirements: requirements,
    );
  }
}

/// The single data-access point for the public catalog (public.parts,
/// public.builds, public.build_parts). With only 13 builds and 26
/// requirements, listing/detail queries embed the full BOM in one round
/// trip via PostgREST's nested-resource selection, and compatibility is
/// computed client-side — no dedicated RPC is added for this.
class CatalogRepository {
  CatalogRepository({SupabaseClient? client})
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  static const String _buildSelectWithBom =
      'id, legacy_id, name, description, cover_image_path, manual_path, source_url, '
      'build_parts(part_number, quantity_required, parts(part_number, name, image_path))';

  /// All builds, ordered by legacy_id, each with its BOM already resolved.
  Future<List<CatalogBuild>> listBuilds() async {
    final rows = await _client
        .from('builds')
        .select(_buildSelectWithBom)
        .order('legacy_id');
    return rows.map(CatalogBuild.fromRow).toList();
  }

  /// A single build (with BOM) by its uuid [id], or null if it doesn't exist.
  Future<CatalogBuild?> getBuildById(String id) async {
    final row = await _client
        .from('builds')
        .select(_buildSelectWithBom)
        .eq('id', id)
        .maybeSingle();
    if (row == null) return null;
    return CatalogBuild.fromRow(row);
  }

  /// Builds that can be assembled from [availableQuantities] (keyed by
  /// part_number). Builds without a BOM (hasBom == false) are always
  /// excluded, since "no requirements on record" cannot mean "compatible".
  static List<CatalogBuild> findCompatibleBuilds({
    required List<CatalogBuild> builds,
    required Map<String, int> availableQuantities,
  }) {
    return builds.where((build) {
      if (!build.hasBom) return false;
      return build.requirements.every((requirement) {
        final available = availableQuantities[requirement.partNumber] ?? 0;
        return available >= requirement.quantityRequired;
      });
    }).toList();
  }

  /// First build whose name matches [name] exactly, or null.
  static CatalogBuild? findByName(List<CatalogBuild> builds, String name) {
    for (final build in builds) {
      if (build.name == name) return build;
    }
    return null;
  }
}
