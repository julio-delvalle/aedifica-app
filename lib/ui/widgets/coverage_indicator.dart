import 'package:camera_test_app/data/build_completeness.dart';
import 'package:camera_test_app/ui/inventory/build_compatibility_controller.dart'
    show formatCompleteness;
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
import 'package:flutter/material.dart';

/// How much of a model's bill of materials some pieces cover — requirement
/// coverage, not assembly progress. One implementation for Inicio, the
/// lists and the detail ([compact] false). It only renders what the engine
/// computed (evaluateBuildCompleteness); nothing is recalculated here.
class CoverageIndicator extends StatelessWidget {
  const CoverageIndicator({
    super.key,
    required this.result,
    this.compact = true,
    this.notEvaluableLabel = 'Datos de piezas no evaluables',
  });

  /// Null when the engine rejected the build's data.
  final BuildCompleteness? result;
  final bool compact;
  final String notEvaluableLabel;

  @override
  Widget build(BuildContext context) {
    final g = GraphiteColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final result = this.result;

    if (result == null || !result.hasSufficientData) {
      final label =
          result == null ? notEvaluableLabel : 'Sin información de piezas';
      return Semantics(
        label: 'Cobertura: $label',
        excludeSemantics: true,
        child: Row(
          children: [
            Icon(Icons.info_outline, size: 16, color: g.textSecondary),
            const SizedBox(width: GraphiteSpacing.xs),
            Flexible(child: Text(label, style: textTheme.bodySmall)),
          ],
        ),
      );
    }

    final percent = formatCompleteness(result)!;
    final summary =
        '$percent · ${result.coveredUnits} de ${result.requiredUnits} piezas';
    final status = result.isBuildable ? 'Completo' : 'Incompleto';
    // Only the drawing is clamped; the numbers stay the engine's.
    final value = (result.completeness ?? 0).clamp(0.0, 1.0);
    final barHeight = compact ? 6.0 : 10.0;

    return Semantics(
      label: 'Cobertura de piezas: $summary. $status.',
      excludeSemantics: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Flexible(
                child: Text(
                  summary,
                  style: compact
                      ? textTheme.bodySmall?.copyWith(color: g.textPrimary)
                      : textTheme.titleMedium,
                ),
              ),
              if (result.isBuildable) ...[
                const SizedBox(width: GraphiteSpacing.s),
                Icon(Icons.check_circle,
                    size: compact ? 14 : 18, color: g.textPrimary),
                const SizedBox(width: 2),
                Text(
                  status,
                  style: (compact ? textTheme.bodySmall : textTheme.bodyMedium)
                      ?.copyWith(
                          color: g.textPrimary, fontWeight: FontWeight.w700),
                ),
              ],
            ],
          ),
          SizedBox(height: compact ? GraphiteSpacing.xs : GraphiteSpacing.s),
          ClipRRect(
            borderRadius: BorderRadius.circular(barHeight),
            child: SizedBox(
              height: barHeight,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: g.selection),
                  FractionallySizedBox(
                    alignment: AlignmentDirectional.centerStart,
                    widthFactor: value,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: g.action,
                        borderRadius: BorderRadius.circular(barHeight),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
