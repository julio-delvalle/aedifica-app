import 'package:camera_test_app/ui/theme/graphite_theme.dart';
import 'package:flutter/material.dart';

/// Opens [builder] as Grafito's floating, centred modal: dimmed backdrop,
/// rounded corners, closable by tapping outside, back or its close button.
/// Every auxiliary decision of the app uses it (never a bottom sheet or a
/// panel expanded inside the page).
Future<T?> showGraphiteDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool barrierDismissible = true,
}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierColor: Colors.black54,
    builder: builder,
  );
}

/// The frame of every Grafito dialog: a title row with a close button, an
/// optional description, a scrollable body and optional actions. Its size
/// follows the keyboard and the text scale.
class GraphiteDialogFrame extends StatelessWidget {
  const GraphiteDialogFrame({
    super.key,
    required this.title,
    this.description,
    required this.child,
    this.actions = const [],
    this.leading,
    this.onClose,
  });

  final String title;
  final String? description;
  final Widget child;
  final List<Widget> actions;

  /// E.g. a back button for an inner step.
  final Widget? leading;

  /// Defaults to closing the dialog.
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final g = GraphiteColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(
        horizontal: GraphiteSpacing.l,
        vertical: GraphiteSpacing.xl,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            GraphiteSpacing.xl,
            GraphiteSpacing.m,
            GraphiteSpacing.s,
            GraphiteSpacing.l,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  if (leading != null) ...[
                    leading!,
                    const SizedBox(width: GraphiteSpacing.xs),
                  ],
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text(title, style: textTheme.headlineSmall),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Cerrar',
                    icon: const Icon(Icons.close),
                    onPressed:
                        onClose ?? () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(right: GraphiteSpacing.l),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (description != null) ...[
                        Text(
                          description!,
                          style: textTheme.bodyMedium
                              ?.copyWith(color: g.textSecondary),
                        ),
                        const SizedBox(height: GraphiteSpacing.l),
                      ] else
                        const SizedBox(height: GraphiteSpacing.s),
                      child,
                    ],
                  ),
                ),
              ),
              if (actions.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(
                    top: GraphiteSpacing.l,
                    right: GraphiteSpacing.l,
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: GraphiteSpacing.s,
                    runSpacing: GraphiteSpacing.s,
                    children: actions,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One choice of an action dialog.
class ActionOption<T> {
  const ActionOption({
    required this.value,
    required this.icon,
    required this.label,
    this.description,
    this.enabled = true,
    this.badge,
  });

  final T value;
  final IconData icon;
  final String label;
  final String? description;
  final bool enabled;

  /// A short status shown as text (e.g. «Futuro») next to the label.
  final String? badge;
}

/// A centred dialog that only picks an action and returns its value; the
/// caller then opens the real flow (camera, gallery, …).
Future<T?> showActionDialog<T>(
  BuildContext context, {
  required String title,
  String? description,
  required List<ActionOption<T>> options,
}) {
  return showGraphiteDialog<T>(
    context,
    builder: (context) => GraphiteDialogFrame(
      title: title,
      description: description,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final option in options) ...[
            ActionOptionTile(
              option: option,
              onTap: () => Navigator.of(context).pop(option.value),
            ),
            const SizedBox(height: GraphiteSpacing.s),
          ],
        ],
      ),
    ),
  );
}

class ActionOptionTile<T> extends StatelessWidget {
  const ActionOptionTile({super.key, required this.option, this.onTap});

  final ActionOption<T> option;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final g = GraphiteColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final enabled = option.enabled;
    final foreground = enabled ? g.textPrimary : g.textSecondary;
    return Semantics(
      button: true,
      enabled: enabled,
      label: [
        option.label,
        if (option.badge != null) option.badge!,
        if (!enabled) 'no disponible',
      ].join(', '),
      excludeSemantics: true,
      child: Material(
        color: enabled ? g.surface : g.background,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(GraphiteRadius.control),
          side: BorderSide(color: g.border),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: enabled ? onTap : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: GraphiteSpacing.l,
                vertical: GraphiteSpacing.m,
              ),
              child: Row(
                children: [
                  Icon(option.icon, color: foreground),
                  const SizedBox(width: GraphiteSpacing.l),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: GraphiteSpacing.s,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              option.label,
                              style: textTheme.titleMedium
                                  ?.copyWith(color: foreground),
                            ),
                            if (option.badge != null)
                              StatusBadge(label: option.badge!),
                          ],
                        ),
                        if (option.description != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(option.description!,
                                style: textTheme.bodySmall),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A small neutral label (e.g. «Futuro», «Demo»).
class StatusBadge extends StatelessWidget {
  const StatusBadge({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final g = GraphiteColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: g.selection,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: Theme.of(context)
            .textTheme
            .labelSmall
            ?.copyWith(color: g.textPrimary, fontWeight: FontWeight.w700),
      ),
    );
  }
}
