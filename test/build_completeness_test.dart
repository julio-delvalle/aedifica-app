// Offline tests for the pure build-completeness engine (M3.1) and its
// per-part shortfall (M3.2). Fixtures are synthetic; no catalog data is read.

import 'package:camera_test_app/data/build_completeness.dart';
import 'package:flutter_test/flutter_test.dart';

BuildRequirement req(String partNumber, int quantity) =>
    BuildRequirement(partNumber: partNumber, quantity: quantity);

BuildCompleteness evaluate(
  List<BuildRequirement> requirements,
  Map<String, int> availableByPart,
) =>
    evaluateBuildCompleteness(
      requirements: requirements,
      availableByPart: availableByPart,
    );

void main() {
  final bom = [req('3001', 2), req('3003', 4)];

  group('coverage', () {
    test('empty inventory with a valid BOM is 0% and not buildable', () {
      final result = evaluate(bom, const {});

      expect(result.requiredUnits, 6);
      expect(result.coveredUnits, 0);
      expect(result.completeness, 0);
      expect(result.hasSufficientData, isTrue);
      expect(result.isBuildable, isFalse);
      expect(result.missingByPart, {'3001': 2, '3003': 4});
    });

    test('partial inventory', () {
      final result = evaluate(bom, const {'3001': 2, '3003': 1});

      expect(result.requiredUnits, 6);
      expect(result.coveredUnits, 3);
      expect(result.completeness, 0.5);
      expect(result.isBuildable, isFalse);
      expect(result.missingByPart, {'3003': 3});
    });

    test('exact inventory is 100% and buildable', () {
      final result = evaluate(bom, const {'3001': 2, '3003': 4});

      expect(result.coveredUnits, 6);
      expect(result.completeness, 1);
      expect(result.isBuildable, isTrue);
      expect(result.missingByPart, isEmpty);
    });

    test('excess inventory caps at 100% without overcounting', () {
      final result = evaluate(bom, const {'3001': 50, '3003': 40});

      expect(result.requiredUnits, 6);
      expect(result.coveredUnits, 6);
      expect(result.completeness, 1);
      expect(result.isBuildable, isTrue);
      expect(result.missingByPart, isEmpty);
    });

    test('excess of one part does not offset a shortage of another', () {
      final result = evaluate(bom, const {'3001': 100, '3003': 3});

      expect(result.coveredUnits, 5);
      expect(result.completeness, 5 / 6);
      expect(result.isBuildable, isFalse);
      expect(result.missingByPart, {'3003': 1});
    });

    test('parts outside the build add no coverage', () {
      final without = evaluate(bom, const {'3001': 1});
      final withForeign =
          evaluate(bom, const {'3001': 1, '9999': 500, '3002': 7});

      expect(withForeign.coveredUnits, without.coveredUnits);
      expect(withForeign.completeness, without.completeness);
      expect(withForeign.isBuildable, isFalse);
      expect(withForeign.missingByPart, {'3001': 1, '3003': 4});
    });

    test('a required part missing from inventory counts as 0 available', () {
      final result = evaluate(bom, const {'3003': 4});

      expect(result.coveredUnits, 4);
      expect(result.completeness, 4 / 6);
      expect(result.isBuildable, isFalse);
      expect(result.missingByPart, {'3001': 2});
    });

    test('part numbers are text keys, never parsed as integers', () {
      final result = evaluate([req('03001', 1)], const {'3001': 1});

      expect(result.coveredUnits, 0);
      expect(result.isBuildable, isFalse);
      expect(result.missingByPart, {'03001': 1});
    });

    test('duplicate requirements are summed before capping by inventory', () {
      final result = evaluate([req('A', 3), req('A', 4)], const {'A': 5});

      expect(result.requiredUnits, 7);
      expect(result.coveredUnits, 5);
      expect(result.completeness, 5 / 7);
      expect(result.isBuildable, isFalse);
      expect(result.missingByPart, {'A': 2});
    });

    test('completeness is weighted by units, not by part types', () {
      final result = evaluate([req('A', 9), req('B', 1)], const {'B': 1});

      expect(result.requiredUnits, 10);
      expect(result.coveredUnits, 1);
      expect(result.completeness, closeTo(0.1, 1e-12));
      expect(result.isBuildable, isFalse);
      expect(result.missingByPart, {'A': 9});
    });

    test('999 of 1000 units is still not buildable', () {
      final result = evaluate([req('A', 1000)], const {'A': 999});

      expect(result.coveredUnits, 999);
      expect(result.completeness, 0.999);
      expect(result.isBuildable, isFalse);
      expect(result.missingByPart, {'A': 1});
    });

    test('missing units sum to required minus covered', () {
      final scenarios = <(List<BuildRequirement>, Map<String, int>)>[
        (bom, const {}),
        (bom, const {'3001': 1, '3003': 9}),
        ([req('A', 3), req('A', 4), req('B', 2)], const {'A': 5, 'Z': 3}),
        ([req('A', 9), req('B', 1)], const {'B': 1}),
        ([req('A', 1000)], const {'A': 999}),
      ];

      for (final (requirements, inventory) in scenarios) {
        final result = evaluate(requirements, inventory);
        final missingUnits = result.missingByPart.values
            .fold<int>(0, (sum, quantity) => sum + quantity);

        expect(missingUnits, result.requiredUnits - result.coveredUnits);
        expect(result.missingByPart.values, everyElement(greaterThan(0)));
      }
    });
  });

  group('empty BOM', () {
    test('has no completeness, insufficient data and is not buildable', () {
      final result = evaluate(const [], const {'3001': 10});

      expect(result.requiredUnits, 0);
      expect(result.coveredUnits, 0);
      expect(result.completeness, isNull);
      expect(result.hasSufficientData, isFalse);
      expect(result.isBuildable, isFalse);
      expect(result.missingByPart, isEmpty);
    });

    test('with empty inventory behaves the same', () {
      final result = evaluate(const [], const {});

      expect(result.completeness, isNull);
      expect(result.hasSufficientData, isFalse);
      expect(result.isBuildable, isFalse);
      expect(result.missingByPart, isEmpty);
    });

    test('still validates the inventory', () {
      expect(() => evaluate(const [], const {'3001': -1}), throwsArgumentError);
    });
  });

  group('validation', () {
    test('rejects a zero requirement', () {
      expect(
        () => evaluate([req('A', 0)], const {'A': 5}),
        throwsArgumentError,
      );
    });

    test('rejects a negative requirement', () {
      expect(
        () => evaluate([req('A', -2)], const {'A': 5}),
        throwsArgumentError,
      );
    });

    test('rejects an invalid row even if a duplicate would make the sum valid',
        () {
      expect(
        () => evaluate([req('A', 5), req('A', -1)], const {'A': 10}),
        throwsArgumentError,
      );
    });

    test('rejects negative inventory for a required part', () {
      expect(() => evaluate(bom, const {'3001': -1}), throwsArgumentError);
    });

    test('rejects negative inventory for a part outside the build', () {
      expect(
        () => evaluate(bom, const {'3001': 2, '3003': 4, '9999': -3}),
        throwsArgumentError,
      );
    });

    test('accepts zero inventory', () {
      final result = evaluate(bom, const {'3001': 0, '3003': 0});

      expect(result.coveredUnits, 0);
      expect(result.completeness, 0);
    });
  });

  group('independence and purity', () {
    test('evaluating two builds with the same inventory consumes nothing', () {
      final inventory = {'A': 3, 'B': 2};
      final first = evaluate([req('A', 3)], inventory);
      final second = evaluate([req('A', 3), req('B', 2)], inventory);
      final firstAgain = evaluate([req('A', 3)], inventory);

      expect(first.isBuildable, isTrue);
      expect(second.isBuildable, isTrue);
      expect(second.coveredUnits, 5);
      expect(firstAgain.coveredUnits, first.coveredUnits);
      expect(inventory, {'A': 3, 'B': 2});
    });

    test('inputs are left untouched', () {
      final requirements = [req('A', 3), req('A', 4), req('B', 1)];
      final inventory = {'A': 5, 'C': 9};
      final requirementsBefore = [
        for (final r in requirements) (r.partNumber, r.quantity),
      ];

      evaluate(requirements, inventory);

      expect(requirements, hasLength(3));
      expect(
        [for (final r in requirements) (r.partNumber, r.quantity)],
        requirementsBefore,
      );
      expect(inventory, {'A': 5, 'C': 9});
    });

    test('works with unmodifiable inputs', () {
      final result = evaluate(
        List.unmodifiable([req('A', 3), req('A', 4)]),
        Map.unmodifiable({'A': 5}),
      );

      expect(result.coveredUnits, 5);
    });

    test('the returned missing map cannot be modified', () {
      final result = evaluate(bom, const {'3001': 1});

      expect(() => result.missingByPart['3001'] = 0, throwsUnsupportedError);
      expect(() => result.missingByPart.remove('3003'), throwsUnsupportedError);
      expect(() => result.missingByPart.clear(), throwsUnsupportedError);
      expect(result.missingByPart, {'3001': 1, '3003': 4});
    });

    test('changing the inputs afterwards does not alter the result', () {
      final requirements = [req('A', 3), req('B', 2)];
      final inventory = {'A': 1};
      final result = evaluate(requirements, inventory);

      requirements
        ..add(req('C', 5))
        ..removeAt(0);
      inventory
        ..['A'] = 10
        ..['B'] = 2;

      expect(result.requiredUnits, 5);
      expect(result.coveredUnits, 1);
      expect(result.isBuildable, isFalse);
      expect(result.missingByPart, {'A': 2, 'B': 2});
    });
  });
}
