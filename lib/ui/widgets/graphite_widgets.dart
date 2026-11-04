import 'package:camera_test_app/data/build_completeness.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
import 'package:camera_test_app/ui/widgets/coverage_indicator.dart';
import 'package:flutter/material.dart';

/// The readable name of a part: the catalog name with «x» shown as «×»
/// between dimensions («Brick 2 × 4»), or «Pieza 3001» when the catalog has
/// no name for it. Nothing is invented.
String partDisplayName(String? name, String partNumber) {
  final trimmed = name?.trim() ?? '';
  if (trimmed.isEmpty) return 'Pieza $partNumber';
  return trimmed.replaceAllMapped(
    RegExp(r'(\d)\s*[xX]\s*(\d)'),
    (m) => '${m[1]} × ${m[2]}',
  );
}

/// The compact, high-contrast top bar of the root tabs, with the brand in
/// lowercase.
class BrandAppBar extends StatelessWidget implements PreferredSizeWidget {
  const BrandAppBar({super.key, this.actions});

  final List<Widget>? actions;

  @override
  Size get preferredSize => const Size.fromHeight(52);

  @override
  Widget build(BuildContext context) {
    final g = GraphiteColors.of(context);
    return AppBar(
      automaticallyImplyLeading: false,
      title: Semantics(
        label: 'aedifica',
        child: Text(
          'aedifica',
          style: TextStyle(
            color: g.onTopBar,
            fontSize: 20,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.4,
          ),
        ),
      ),
      actions: actions,
    );
  }
}

/// The strong title at the top of a page body.
class PageHeading extends StatelessWidget {
  const PageHeading(this.title, {super.key, this.subtitle, this.trailing});

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        GraphiteSpacing.page,
        GraphiteSpacing.xl,
        GraphiteSpacing.page,
        GraphiteSpacing.m,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(title, style: textTheme.headlineMedium),
                ),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: GraphiteSpacing.xs),
                    child: Text(subtitle!, style: textTheme.bodySmall),
                  ),
              ],
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// A section title inside a page.
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          GraphiteSpacing.page, GraphiteSpacing.l, GraphiteSpacing.page, 4),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text(title, style: Theme.of(context).textTheme.titleLarge),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// A full-page message (empty, signed out, error), scrollable so
/// pull-to-refresh keeps working on it.
class StateMessage extends StatelessWidget {
  const StateMessage({
    super.key,
    required this.icon,
    required this.message,
    this.detail,
    this.action,
  });

  final IconData icon;
  final String message;
  final String? detail;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final g = GraphiteColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return LayoutBuilder(
      builder: (context, constraints) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(
                minHeight:
                    constraints.maxHeight.isFinite ? constraints.maxHeight : 0),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(GraphiteSpacing.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 40, color: g.textSecondary),
                    const SizedBox(height: GraphiteSpacing.l),
                    Text(
                      message,
                      style: textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    if (detail != null) ...[
                      const SizedBox(height: GraphiteSpacing.s),
                      Text(
                        detail!,
                        style: textTheme.bodyMedium
                            ?.copyWith(color: g.textSecondary),
                        textAlign: TextAlign.center,
                      ),
                    ],
                    if (action != null) ...[
                      const SizedBox(height: GraphiteSpacing.l),
                      action!,
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A rounded box on the image background colour, for build and part
/// pictures (drawn whole by their builders).
class ImageTile extends StatelessWidget {
  const ImageTile({
    super.key,
    required this.child,
    this.size,
    this.radius = GraphiteRadius.control,
    this.padding = const EdgeInsets.all(6),
  });

  final Widget child;
  final double? size;
  final double radius;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final box = DecoratedBox(
      decoration: BoxDecoration(
        color: GraphiteColors.of(context).imageBackground,
        borderRadius: BorderRadius.circular(radius),
      ),
      child: Padding(padding: padding, child: child),
    );
    return size == null ? box : SizedBox.square(dimension: size, child: box);
  }
}

/// A model in a two-column grid: the image leads, the name is clear, and an
/// optional coverage sits below.
class BuildModelCard extends StatelessWidget {
  const BuildModelCard({
    super.key,
    required this.name,
    required this.image,
    this.meta,
    this.coverage,
    this.showCoverage = false,
    this.onTap,
  });

  final String name;
  final Widget image;
  final String? meta;
  final BuildCompleteness? coverage;

  /// Coverage is drawn only when asked, so «null» can still mean «not
  /// evaluable» for the cards that show it.
  final bool showCoverage;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(GraphiteSpacing.s),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 1,
                child: ImageTile(
                  radius: GraphiteRadius.control,
                  padding: const EdgeInsets.all(GraphiteSpacing.s),
                  child: image,
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(4, GraphiteSpacing.s, 4, 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.titleMedium,
                    ),
                    if (meta != null) Text(meta!, style: textTheme.bodySmall),
                    if (showCoverage) ...[
                      const SizedBox(height: GraphiteSpacing.s),
                      CoverageIndicator(result: coverage),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A theme or a collection in a two-column grid: a leading image and a
/// clear title, with no prominent codes.
class GroupCard extends StatelessWidget {
  const GroupCard({
    super.key,
    required this.title,
    required this.image,
    this.meta,
    this.onTap,
  });

  final String title;
  final Widget image;
  final String? meta;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AspectRatio(
              aspectRatio: 4 / 3,
              child: ImageTile(
                radius: 0,
                padding: const EdgeInsets.all(GraphiteSpacing.m),
                child: image,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(GraphiteSpacing.m,
                  GraphiteSpacing.m, GraphiteSpacing.m, GraphiteSpacing.m),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleLarge,
                  ),
                  if (meta != null) Text(meta!, style: textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A two-column grid that lets each cell take the height its content needs
/// (no fixed aspect ratio that could clip text at large scales).
class FlowGrid extends StatelessWidget {
  const FlowGrid({
    super.key,
    required this.children,
    this.columns = 2,
    this.padding = const EdgeInsets.symmetric(horizontal: GraphiteSpacing.page),
  });

  final List<Widget> children;
  final int columns;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i += columns) {
      rows.add(IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var c = 0; c < columns; c++) ...[
              if (c > 0) const SizedBox(width: GraphiteSpacing.grid),
              Expanded(
                child: i + c < children.length
                    ? children[i + c]
                    : const SizedBox.shrink(),
              ),
            ],
          ],
        ),
      ));
    }
    return Padding(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var r = 0; r < rows.length; r++) ...[
            if (r > 0) const SizedBox(height: GraphiteSpacing.grid),
            rows[r],
          ],
        ],
      ),
    );
  }
}

/// A compact inventory row: thumbnail and name lead, the part number is
/// secondary and the quantity is aligned at the end.
class InventoryRow extends StatelessWidget {
  const InventoryRow({
    super.key,
    required this.name,
    required this.partNumber,
    required this.image,
    required this.quantity,
    this.onTap,
  });

  final String name;
  final String partNumber;
  final Widget image;
  final int quantity;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final g = GraphiteColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return InkWell(
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: GraphiteSpacing.page,
            vertical: GraphiteSpacing.s,
          ),
          child: Row(
            children: [
              ImageTile(size: 48, child: image),
              const SizedBox(width: GraphiteSpacing.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: textTheme.titleMedium),
                    Text('Ref. $partNumber', style: textTheme.bodySmall),
                  ],
                ),
              ),
              const SizedBox(width: GraphiteSpacing.m),
              quantity > 0
                  ? Text(
                      '×$quantity',
                      style: textTheme.titleLarge,
                    )
                  : Text(
                      'Sin existencias',
                      style:
                          textTheme.bodySmall?.copyWith(color: g.textSecondary),
                    ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One part a model needs: its picture, readable name, reference, how many
/// the model needs, how many are available and what is missing.
class RequiredPartTile extends StatelessWidget {
  const RequiredPartTile({
    super.key,
    required this.name,
    required this.partNumber,
    required this.image,
    required this.required,
    this.available,
    this.missing,
    this.availableLabel = 'Tienes',
  });

  final String name;
  final String partNumber;
  final Widget image;
  final int required;

  /// Real units available (stock or pieces of the photo), possibly more than
  /// [required]; null when unknown (no session or no data).
  final int? available;

  /// The engine's shortfall for this part (missingByPart); null when there
  /// is nothing to compare against.
  final int? missing;
  final String availableLabel;

  @override
  Widget build(BuildContext context) {
    final g = GraphiteColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final available = this.available;
    final missing = this.missing;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: GraphiteSpacing.s),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ImageTile(size: 56, child: image),
          const SizedBox(width: GraphiteSpacing.m),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: textTheme.titleMedium),
                Text('Ref. $partNumber', style: textTheme.bodySmall),
                const SizedBox(height: 4),
                Wrap(
                  spacing: GraphiteSpacing.m,
                  runSpacing: 2,
                  children: [
                    Text('Necesita $required', style: textTheme.bodyMedium),
                    if (available != null)
                      Text('$availableLabel $available',
                          style: textTheme.bodyMedium),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: GraphiteSpacing.s),
          if (missing != null)
            missing == 0
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.check_circle, size: 18, color: g.textPrimary),
                      const SizedBox(width: 4),
                      Text('Completa', style: textTheme.bodySmall),
                    ],
                  )
                : Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      border: Border.all(color: g.textPrimary),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      'Faltan $missing',
                      style: textTheme.bodySmall?.copyWith(
                          color: g.textPrimary, fontWeight: FontWeight.w700),
                    ),
                  ),
        ],
      ),
    );
  }
}
