// Offline, deterministic tests for the catalog data layer introduced in
// M2.1c part 3. These intentionally never call Supabase.initialize, never
// touch the network, and never require a real Supabase/Roboflow key: they
// only exercise pure functions/constructors (AppConfig path building,
// CatalogBuild/CatalogPartRequirement parsing, LegoBuild mapping, and
// CatalogRepository's client-side compatibility filter).

import 'package:flutter_test/flutter_test.dart';
import 'package:camera_test_app/config/app_config.dart';
import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';

void main() {
  group('AppConfig.catalogAssetUrl path normalization', () {
    test('builds a catalog URL for a relative path with no leading slash', () {
      final url = AppConfig.catalogAssetUrl('parts/3001.png');
      expect(
        url,
        '${AppConfig.supabaseUrl}/storage/v1/object/public/catalog/parts/3001.png',
      );
    });

    test('a leading slash normalizes to the same URL as without one', () {
      final withSlash = AppConfig.catalogAssetUrl('/parts/3001.png');
      final withoutSlash = AppConfig.catalogAssetUrl('parts/3001.png');
      expect(withSlash, withoutSlash);
    });

    test('an already-absolute http(s) URL passes through unchanged', () {
      const absoluteHttps = 'https://example.com/some/other/image.png';
      expect(AppConfig.catalogAssetUrl(absoluteHttps), absoluteHttps);

      const absoluteHttp = 'http://example.com/some/other/image.png';
      expect(AppConfig.catalogAssetUrl(absoluteHttp), absoluteHttp);
    });
  });

  group('AppConfig.catalogAssetUrl default fallback', () {
    const expectedDefault =
        '${AppConfig.supabaseUrl}/storage/v1/object/public/catalog/parts/default.png';

    test('falls back to parts/default.png for a null path', () {
      expect(AppConfig.catalogAssetUrl(null), expectedDefault);
    });

    test('falls back to parts/default.png for an empty path', () {
      expect(AppConfig.catalogAssetUrl(''), expectedDefault);
    });

    test('falls back to parts/default.png for a blank/whitespace path', () {
      expect(AppConfig.catalogAssetUrl('   '), expectedDefault);
    });
  });

  group('LegoBuild.fromCatalogBuild', () {
    test('carries a uuid id and the new column names through unchanged', () {
      const build = CatalogBuild(
        id: '11111111-1111-1111-1111-111111111111',
        legacyId: 4,
        name: 'House',
        description: '',
        coverImagePath: 'builds/covers/4.webp',
        manualPath: null,
        sourceUrl: 'https://brickit.app/ideas/255508',
        totalPieces: 3,
        hasBom: true,
        requirements: [],
      );

      final legoBuild = LegoBuild.fromCatalogBuild(build);

      expect(legoBuild.id, '11111111-1111-1111-1111-111111111111');
      expect(legoBuild.id, isA<String>());
      expect(legoBuild.legacyId, 4);
      expect(legoBuild.name, 'House');
      expect(legoBuild.coverImagePath, 'builds/covers/4.webp');
      expect(legoBuild.manualPath, isNull);
      expect(legoBuild.sourceUrl, 'https://brickit.app/ideas/255508');
      expect(legoBuild.numPieces, 3);
      expect(legoBuild.isCalculable, isTrue);
    });

    test('marks a build with no BOM as not calculable', () {
      const build = CatalogBuild(
        id: '22222222-2222-2222-2222-222222222222',
        legacyId: 6,
        name: 'Bench',
        description: '',
        coverImagePath: 'builds/covers/6.webp',
        manualPath: null,
        sourceUrl: 'https://brickit.app/ideas/171721',
        totalPieces: 0,
        hasBom: false,
        requirements: [],
      );

      final legoBuild = LegoBuild.fromCatalogBuild(build);

      expect(legoBuild.numPieces, 0);
      expect(legoBuild.isCalculable, isFalse);
    });
  });

  group('CatalogBuild.fromRow', () {
    test('sums quantity_required across every embedded requirement', () {
      final row = {
        'id': '33333333-3333-3333-3333-333333333333',
        'legacy_id': 1,
        'name': 'Tree',
        'description': '',
        'cover_image_path': 'builds/covers/1.webp',
        'manual_path': 'builds/manuals/1.pdf',
        'source_url': 'https://brickit.app/ideas/253574',
        'build_parts': [
          {
            'part_number': '3001',
            'quantity_required': 2,
            'parts': {
              'part_number': '3001',
              'name': 'Brick 2 x 4',
              'image_path': 'parts/3001.png',
            },
          },
          {
            'part_number': '3003',
            'quantity_required': 5,
            'parts': {
              'part_number': '3003',
              'name': 'Brick 2 x 2',
              'image_path': 'parts/3003.png',
            },
          },
        ],
      };

      final build = CatalogBuild.fromRow(row);

      expect(build.totalPieces, 7);
      expect(build.hasBom, isTrue);
      expect(build.requirements, hasLength(2));
      expect(build.requirements.first.partNumber, '3001');
      expect(build.requirements.first.quantityRequired, 2);
    });

    test('a build with an empty build_parts list has zero pieces and no BOM',
        () {
      final row = {
        'id': '44444444-4444-4444-4444-444444444444',
        'legacy_id': 6,
        'name': 'Bench',
        'description': '',
        'cover_image_path': 'builds/covers/6.webp',
        'manual_path': null,
        'source_url': 'https://brickit.app/ideas/171721',
        'build_parts': [],
      };

      final build = CatalogBuild.fromRow(row);

      expect(build.totalPieces, 0);
      expect(build.hasBom, isFalse);
      expect(build.requirements, isEmpty);
    });
  });

  group('CatalogRepository.findCompatibleBuilds', () {
    const buildable = CatalogBuild(
      id: 'aaaa',
      legacyId: 1,
      name: 'Tree',
      description: '',
      coverImagePath: null,
      manualPath: null,
      sourceUrl: null,
      totalPieces: 7,
      hasBom: true,
      requirements: [
        CatalogPartRequirement(
          partNumber: '3001',
          name: 'Brick 2 x 4',
          imagePath: null,
          quantityRequired: 2,
        ),
        CatalogPartRequirement(
          partNumber: '3003',
          name: 'Brick 2 x 2',
          imagePath: null,
          quantityRequired: 5,
        ),
      ],
    );

    const noBom = CatalogBuild(
      id: 'bbbb',
      legacyId: 6,
      name: 'Bench',
      description: '',
      coverImagePath: null,
      manualPath: null,
      sourceUrl: null,
      totalPieces: 0,
      hasBom: false,
      requirements: [],
    );

    test('includes a build only when every requirement is satisfied', () {
      final result = CatalogRepository.findCompatibleBuilds(
        builds: [buildable, noBom],
        availableQuantities: {'3001': 2, '3003': 5},
      );

      expect(result, [buildable]);
    });

    test('excludes a build missing some required quantity', () {
      final result = CatalogRepository.findCompatibleBuilds(
        builds: [buildable, noBom],
        availableQuantities: {'3001': 2, '3003': 1},
      );

      expect(result, isEmpty);
    });

    test('always excludes builds without a BOM, even with abundant pieces', () {
      final result = CatalogRepository.findCompatibleBuilds(
        builds: [noBom],
        availableQuantities: {'3001': 999, '3003': 999},
      );

      expect(result, isEmpty);
    });
  });
}
