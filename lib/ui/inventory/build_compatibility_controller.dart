import 'dart:async';

import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/build_completeness.dart';
import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:flutter/foundation.dart';

enum BuildCompatibilityStatus { signedOut, loading, ready, error }

/// Where a build lands, decided only from evaluateBuildCompleteness' fields.
enum BuildCategory {
  /// isBuildable.
  buildable,

  /// Has a BOM and some coverage, but is incomplete.
  partial,

  /// Has a BOM and nothing of it is covered.
  noCoverage,

  /// No requirements on record (hasSufficientData == false).
  noBom,

  /// The engine rejected the build's data (e.g. a requirement ≤ 0).
  notEvaluable,
}

/// One part_number of a build's BOM, its rows summed, for display.
class BuildPartLine {
  const BuildPartLine({
    required this.partNumber,
    required this.name,
    required this.imagePath,
    required this.required,
    required this.missing,
  });

  final String partNumber;

  /// Null when no BOM row of this part carries a name.
  final String? name;
  final String? imagePath;

  /// Sum of every BOM row of [partNumber].
  final int required;

  /// From the engine's missingByPart (0 when absent).
  final int missing;

  /// Units of this build's requirement the inventory covers (never more than
  /// [required], whatever the stock).
  int get covered => required - missing;
  bool get isCovered => missing == 0;
}

/// One catalog build and how the user's current balances cover it.
class BuildEvaluation {
  const BuildEvaluation._(this.build, this.result, this.category, this.parts);

  final CatalogBuild build;

  /// Null only for [BuildCategory.notEvaluable].
  final BuildCompleteness? result;
  final BuildCategory category;

  /// One line per part_number of a valid BOM: parts with a shortfall first,
  /// then fully covered ones, each group in BOM order. Empty without a
  /// (valid) BOM.
  final List<BuildPartLine> parts;

  factory BuildEvaluation.of(
    CatalogBuild build,
    Map<String, int> availableByPart,
  ) {
    final BuildCompleteness result;
    try {
      result = evaluateBuildCompleteness(
        requirements: [
          for (final requirement in build.requirements)
            BuildRequirement(
              partNumber: requirement.partNumber,
              quantity: requirement.quantityRequired,
            ),
        ],
        availableByPart: availableByPart,
      );
    } on ArgumentError {
      return BuildEvaluation._(
          build, null, BuildCategory.notEvaluable, const []);
    }
    final BuildCategory category;
    if (!result.hasSufficientData) {
      category = BuildCategory.noBom;
    } else if (result.isBuildable) {
      category = BuildCategory.buildable;
    } else if (result.coveredUnits > 0) {
      category = BuildCategory.partial;
    } else {
      category = BuildCategory.noCoverage;
    }
    return BuildEvaluation._(
        build, result, category, _partLines(build, result.missingByPart));
  }

  static List<BuildPartLine> _partLines(
    CatalogBuild build,
    Map<String, int> missingByPart,
  ) {
    // Insertion order = first appearance in the BOM.
    final required = <String, int>{};
    final names = <String, String>{};
    final images = <String, String>{};
    for (final row in build.requirements) {
      final partNumber = row.partNumber;
      required.update(partNumber, (sum) => sum + row.quantityRequired,
          ifAbsent: () => row.quantityRequired);
      final name = row.name.trim();
      if (name.isNotEmpty) names.putIfAbsent(partNumber, () => name);
      final image = row.imagePath;
      if (image != null) images.putIfAbsent(partNumber, () => image);
    }
    final lines = [
      for (final entry in required.entries)
        BuildPartLine(
          partNumber: entry.key,
          name: names[entry.key],
          imagePath: images[entry.key],
          required: entry.value,
          missing: missingByPart[entry.key] ?? 0,
        ),
    ];
    return List.unmodifiable([
      ...lines.where((line) => !line.isCovered),
      ...lines.where((line) => line.isCovered),
    ]);
  }
}

/// [evaluations] grouped by category. Every group keeps catalog order except
/// [BuildCategory.partial], ranked by the engine's exact completeness
/// (covered / required, highest first) with ties left in catalog order.
/// [evaluations] itself is not reordered.
Map<BuildCategory, List<BuildEvaluation>> rankEvaluations(
  List<BuildEvaluation> evaluations,
) {
  final groups = {
    for (final category in BuildCategory.values)
      category: <(int, BuildEvaluation)>[],
  };
  for (var i = 0; i < evaluations.length; i++) {
    groups[evaluations[i].category]!.add((i, evaluations[i]));
  }
  groups[BuildCategory.partial]!.sort((a, b) {
    final ra = a.$2.result!;
    final rb = b.$2.result!;
    // covered_a / required_a vs covered_b / required_b, without division or
    // overflow.
    final left = BigInt.from(ra.coveredUnits) * BigInt.from(rb.requiredUnits);
    final right = BigInt.from(rb.coveredUnits) * BigInt.from(ra.requiredUnits);
    final byCompleteness = right.compareTo(left);
    // Explicit catalog-order tie-break: List.sort is not guaranteed stable.
    return byCompleteness != 0 ? byCompleteness : a.$1.compareTo(b.$1);
  });
  return {
    for (final entry in groups.entries)
      entry.key: List.unmodifiable([for (final (_, e) in entry.value) e]),
  };
}

/// Completeness as a whole percentage, truncated from exact integer units so
/// an incomplete build never reads "100%" and a covered one never reads
/// "0%". Null when there is no BOM.
String? formatCompleteness(BuildCompleteness result) {
  if (!result.hasSufficientData) return null;
  if (result.isBuildable) return '100%';
  if (result.coveredUnits == 0) return '0%';
  final percent = result.coveredUnits * 100 ~/ result.requiredUnits;
  return percent == 0 ? '<1%' : '$percent%';
}

/// «Construcciones con mi inventario»: every catalog build evaluated, one by
/// one, against the signed-in user's persisted balances
/// (public.user_inventory). Nothing is reserved and nothing is written.
///
/// Each load reads both the catalog and the balances again, tagged with the
/// session epoch and a request id; answers arriving after a sign-out, an
/// account switch (A → sign-out → A included) or a newer load are dropped.
class BuildCompatibilityController extends ChangeNotifier {
  BuildCompatibilityController({
    required CatalogRepository catalogRepository,
    required InventoryRepository inventoryRepository,
    required AuthUserSource authUserSource,
  })  : _catalogRepository = catalogRepository,
        _inventoryRepository = inventoryRepository,
        _authUserSource = authUserSource;

  final CatalogRepository _catalogRepository;
  final InventoryRepository _inventoryRepository;
  final AuthUserSource _authUserSource;

  StreamSubscription<String?>? _authSubscription;
  String? _userId;
  int _epoch = 0;
  int _requestId = 0;
  bool _disposed = false;

  BuildCompatibilityStatus _status = BuildCompatibilityStatus.signedOut;
  List<BuildEvaluation> _evaluations = const [];
  Map<BuildCategory, List<BuildEvaluation>> _sections = const {};
  bool _inventoryEmpty = false;
  bool _catalogFailed = false;
  bool _inventoryFailed = false;
  bool _isRefreshing = false;

  BuildCompatibilityStatus get status => _status;

  /// In catalog order. Empty unless [status] is ready.
  List<BuildEvaluation> get evaluations => _evaluations;

  /// Ready and the catalog has no builds at all.
  bool get catalogEmpty =>
      _status == BuildCompatibilityStatus.ready && _evaluations.isEmpty;

  /// A successful read confirmed the user holds no balance rows.
  bool get inventoryEmpty => _inventoryEmpty;

  /// On error: which of the two reads failed (possibly both).
  bool get catalogFailed => _catalogFailed;
  bool get inventoryFailed => _inventoryFailed;

  /// A reload is in flight while the previous results stay on screen.
  bool get isRefreshing => _isRefreshing;
  bool get isSignedIn => _userId != null;

  /// The builds of [category] in display order (see [rankEvaluations]).
  List<BuildEvaluation> inCategory(BuildCategory category) =>
      _sections[category] ?? const [];

  void start() {
    _authSubscription ??= _authUserSource.userIdChanges.listen(_switchUser);
    _switchUser(_authUserSource.currentUserId, force: true);
  }

  /// Re-reads catalog and balances (open, refresh, retry). A failure
  /// replaces any previous results with the error state.
  Future<void> refresh() async {
    final userId = _userId;
    if (userId == null || _authUserSource.currentUserId != userId) return;

    final epoch = _epoch;
    final requestId = ++_requestId;
    if (_status == BuildCompatibilityStatus.ready) {
      _isRefreshing = true;
    } else {
      _status = BuildCompatibilityStatus.loading;
    }
    _notify();

    final reads = await Future.wait([
      _capture(_catalogRepository.listBuilds),
      _capture(() => _inventoryRepository.listInventory(userId)),
    ]);
    if (_disposed || epoch != _epoch || requestId != _requestId) return;

    final builds = reads[0].value as List<CatalogBuild>?;
    final items = reads[1].value as List<InventoryItem>?;
    _isRefreshing = false;
    if (builds == null || items == null) {
      _evaluations = const [];
      _sections = const {};
      _inventoryEmpty = false;
      _catalogFailed = builds == null;
      _inventoryFailed = items == null;
      _status = BuildCompatibilityStatus.error;
    } else {
      // (user_id, part_number) is the table's primary key: one row per part.
      final available = {for (final i in items) i.partNumber: i.quantity};
      _evaluations = List.unmodifiable([
        for (final build in builds) BuildEvaluation.of(build, available),
      ]);
      _sections = rankEvaluations(_evaluations);
      _inventoryEmpty = items.isEmpty;
      _catalogFailed = false;
      _inventoryFailed = false;
      _status = BuildCompatibilityStatus.ready;
    }
    _notify();
  }

  void _switchUser(String? userId, {bool force = false}) {
    if (!force && userId == _userId) return;
    _userId = userId;
    // Drop the previous session's results now and invalidate its requests.
    _epoch++;
    _evaluations = const [];
    _sections = const {};
    _inventoryEmpty = false;
    _catalogFailed = false;
    _inventoryFailed = false;
    _isRefreshing = false;
    if (userId == null) {
      _status = BuildCompatibilityStatus.signedOut;
      _notify();
    } else {
      _status = BuildCompatibilityStatus.loading;
      refresh();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _authSubscription?.cancel();
    super.dispose();
  }
}

/// A read's value, or null if it failed (the error itself is never shown).
class _Read {
  const _Read(this.value);
  final Object? value;
}

Future<_Read> _capture(Future<Object?> Function() read) =>
    Future.sync(read).then(_Read.new, onError: (Object _) => const _Read(null));
