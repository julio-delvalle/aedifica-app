/// One bill-of-materials row of a single build. A build may list the same
/// [partNumber] in several rows; they are summed before evaluation. Colour
/// is deliberately not part of the key.
class BuildRequirement {
  final String partNumber;
  final int quantity;

  const BuildRequirement({required this.partNumber, required this.quantity});
}

/// How much of one build an inventory covers, counted in units (not part
/// types). Builds are evaluated independently: nothing is reserved or
/// consumed between evaluations.
class BuildCompleteness {
  final int requiredUnits;
  final int coveredUnits;

  /// coveredUnits / requiredUnits in [0, 1], or null when the build has no
  /// BOM on record ([hasSufficientData] == false).
  final double? completeness;

  /// False when the build has no requirements: "no BOM" cannot mean either
  /// "complete" or "incomplete".
  final bool hasSufficientData;

  /// Decided on exact integer units, never on a rounded [completeness].
  final bool isBuildable;

  /// Units still missing per required part_number, listing only parts with a
  /// shortfall. Unmodifiable snapshot; its values sum to
  /// requiredUnits - coveredUnits.
  ///
  /// An empty map alone does not mean the build is buildable: a build with
  /// no BOM also has an empty map. Check [isBuildable] (or
  /// [hasSufficientData]) instead.
  final Map<String, int> missingByPart;

  const BuildCompleteness._({
    required this.requiredUnits,
    required this.coveredUnits,
    required this.completeness,
    required this.hasSufficientData,
    required this.isBuildable,
    required this.missingByPart,
  });
}

/// Evaluates one build's [requirements] against [availableByPart] (units in
/// inventory keyed by part_number). Neither input is modified.
///
/// Throws [ArgumentError] if any requirement quantity is not strictly
/// positive, or if any inventory quantity is negative — including inventory
/// entries for parts the build does not use.
BuildCompleteness evaluateBuildCompleteness({
  required Iterable<BuildRequirement> requirements,
  required Map<String, int> availableByPart,
}) {
  final requiredByPart = <String, int>{};
  for (final requirement in requirements) {
    if (requirement.quantity <= 0) {
      throw ArgumentError.value(
        requirement.quantity,
        'requirements',
        'Requirement for part ${requirement.partNumber} must be greater '
            'than 0',
      );
    }
    requiredByPart.update(
      requirement.partNumber,
      (sum) => sum + requirement.quantity,
      ifAbsent: () => requirement.quantity,
    );
  }

  availableByPart.forEach((partNumber, quantity) {
    if (quantity < 0) {
      throw ArgumentError.value(
        quantity,
        'availableByPart',
        'Inventory for part $partNumber must not be negative',
      );
    }
  });

  var requiredUnits = 0;
  var coveredUnits = 0;
  final missingByPart = <String, int>{};
  requiredByPart.forEach((partNumber, required) {
    final available = availableByPart[partNumber] ?? 0;
    final covered = available < required ? available : required;
    requiredUnits += required;
    coveredUnits += covered;
    if (covered < required) missingByPart[partNumber] = required - covered;
  });

  final hasSufficientData = requiredUnits > 0;
  return BuildCompleteness._(
    requiredUnits: requiredUnits,
    coveredUnits: coveredUnits,
    completeness: hasSufficientData ? coveredUnits / requiredUnits : null,
    hasSufficientData: hasSufficientData,
    isBuildable: hasSufficientData && coveredUnits == requiredUnits,
    missingByPart: Map.unmodifiable(missingByPart),
  );
}
