import 'package:flutter/material.dart';

/// Grafito: Aedifica's small visual system. Neutral surfaces, strong titles
/// and colour only from the build images; states are always told with text
/// and icons too, never by colour alone.
///
/// Spacing (dp): 4, 8, 12, 16, 24, 32. Radii: controls 12, cards 16,
/// dialogs 20.
abstract final class GraphiteSpacing {
  static const double xs = 4;
  static const double s = 8;
  static const double m = 12;
  static const double l = 16;
  static const double xl = 24;
  static const double xxl = 32;

  /// Side margin of every page on a phone.
  static const double page = 20;

  /// Gap between the cells of every grid.
  static const double grid = 12;
}

abstract final class GraphiteRadius {
  static const double control = 12;
  static const double card = 16;
  static const double dialog = 20;
}

/// The Grafito colour tokens that ColorScheme has no slot for.
@immutable
class GraphiteColors extends ThemeExtension<GraphiteColors> {
  const GraphiteColors({
    required this.background,
    required this.surface,
    required this.imageBackground,
    required this.textPrimary,
    required this.textSecondary,
    required this.border,
    required this.action,
    required this.onAction,
    required this.selection,
    required this.topBar,
    required this.onTopBar,
  });

  final Color background;
  final Color surface;
  final Color imageBackground;
  final Color textPrimary;
  final Color textSecondary;
  final Color border;
  final Color action;
  final Color onAction;
  final Color selection;
  final Color topBar;
  final Color onTopBar;

  static const light = GraphiteColors(
    background: Color(0xFFF4F4F6),
    surface: Color(0xFFFFFFFF),
    imageBackground: Color(0xFFE9E9EC),
    textPrimary: Color(0xFF181A1E),
    textSecondary: Color(0xFF626771),
    border: Color(0xFFDEDFE3),
    action: Color(0xFF181A1E),
    onAction: Color(0xFFFFFFFF),
    selection: Color(0xFFE5E6E9),
    topBar: Color(0xFF181A1E),
    onTopBar: Color(0xFFF4F5F7),
  );

  static const dark = GraphiteColors(
    background: Color(0xFF131416),
    surface: Color(0xFF202124),
    imageBackground: Color(0xFF34363B),
    textPrimary: Color(0xFFF4F5F7),
    textSecondary: Color(0xFFAFB4BD),
    border: Color(0xFF36383E),
    action: Color(0xFFECEEF1),
    onAction: Color(0xFF171A20),
    selection: Color(0xFF373A41),
    topBar: Color(0xFF1C1E22),
    onTopBar: Color(0xFFF4F5F7),
  );

  /// The tokens of [context]'s theme (light ones if none was registered).
  static GraphiteColors of(BuildContext context) =>
      Theme.of(context).extension<GraphiteColors>() ?? light;

  @override
  GraphiteColors copyWith({
    Color? background,
    Color? surface,
    Color? imageBackground,
    Color? textPrimary,
    Color? textSecondary,
    Color? border,
    Color? action,
    Color? onAction,
    Color? selection,
    Color? topBar,
    Color? onTopBar,
  }) {
    return GraphiteColors(
      background: background ?? this.background,
      surface: surface ?? this.surface,
      imageBackground: imageBackground ?? this.imageBackground,
      textPrimary: textPrimary ?? this.textPrimary,
      textSecondary: textSecondary ?? this.textSecondary,
      border: border ?? this.border,
      action: action ?? this.action,
      onAction: onAction ?? this.onAction,
      selection: selection ?? this.selection,
      topBar: topBar ?? this.topBar,
      onTopBar: onTopBar ?? this.onTopBar,
    );
  }

  @override
  GraphiteColors lerp(ThemeExtension<GraphiteColors>? other, double t) {
    if (other is! GraphiteColors) return this;
    return GraphiteColors(
      background: Color.lerp(background, other.background, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      imageBackground: Color.lerp(imageBackground, other.imageBackground, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      border: Color.lerp(border, other.border, t)!,
      action: Color.lerp(action, other.action, t)!,
      onAction: Color.lerp(onAction, other.onAction, t)!,
      selection: Color.lerp(selection, other.selection, t)!,
      topBar: Color.lerp(topBar, other.topBar, t)!,
      onTopBar: Color.lerp(onTopBar, other.onTopBar, t)!,
    );
  }
}

/// The app theme for [brightness], built on the platform font.
ThemeData buildGraphiteTheme(Brightness brightness) {
  final g = brightness == Brightness.light
      ? GraphiteColors.light
      : GraphiteColors.dark;
  final isLight = brightness == Brightness.light;

  final scheme = ColorScheme(
    brightness: brightness,
    primary: g.action,
    onPrimary: g.onAction,
    primaryContainer: g.selection,
    onPrimaryContainer: g.textPrimary,
    secondary: g.textSecondary,
    onSecondary: g.surface,
    secondaryContainer: g.selection,
    onSecondaryContainer: g.textPrimary,
    tertiary: g.textSecondary,
    onTertiary: g.surface,
    error: isLight ? const Color(0xFFB3261E) : const Color(0xFFF2B8B5),
    onError: isLight ? const Color(0xFFFFFFFF) : const Color(0xFF601410),
    errorContainer: isLight ? const Color(0xFFF9DEDC) : const Color(0xFF8C1D18),
    onErrorContainer:
        isLight ? const Color(0xFF410E0B) : const Color(0xFFF9DEDC),
    surface: g.surface,
    onSurface: g.textPrimary,
    onSurfaceVariant: g.textSecondary,
    surfaceContainerLowest: g.surface,
    surfaceContainerLow: g.surface,
    surfaceContainer: g.background,
    surfaceContainerHigh: g.selection,
    surfaceContainerHighest: g.imageBackground,
    outline: g.textSecondary,
    outlineVariant: g.border,
    inverseSurface: g.textPrimary,
    onInverseSurface: g.background,
    inversePrimary: g.topBar,
    shadow: Colors.black,
    scrim: Colors.black,
    surfaceTint: Colors.transparent,
  );

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
  );
  final text = base.textTheme.apply(
    bodyColor: g.textPrimary,
    displayColor: g.textPrimary,
  );
  final textTheme = text.copyWith(
    // Page titles.
    headlineMedium: text.headlineMedium?.copyWith(
      fontSize: 32,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.5,
      height: 1.1,
    ),
    headlineSmall: text.headlineSmall?.copyWith(
      fontSize: 22,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.2,
    ),
    // Model, part and section names.
    titleLarge: text.titleLarge?.copyWith(
      fontSize: 18,
      fontWeight: FontWeight.w700,
    ),
    titleMedium: text.titleMedium?.copyWith(
      fontSize: 16,
      fontWeight: FontWeight.w700,
    ),
    bodyLarge: text.bodyLarge?.copyWith(fontSize: 16),
    bodyMedium: text.bodyMedium?.copyWith(fontSize: 14.5),
    // Metadata.
    bodySmall: text.bodySmall?.copyWith(fontSize: 12.5, color: g.textSecondary),
    labelSmall: text.labelSmall?.copyWith(
      fontSize: 12,
      color: g.textSecondary,
    ),
  );

  final controlShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(GraphiteRadius.control),
  );
  const controlSize = Size(48, 48);

  return base.copyWith(
    scaffoldBackgroundColor: g.background,
    canvasColor: g.background,
    textTheme: textTheme,
    extensions: [g],
    dividerColor: g.border,
    dividerTheme: DividerThemeData(color: g.border, thickness: 1, space: 1),
    appBarTheme: AppBarTheme(
      backgroundColor: g.topBar,
      foregroundColor: g.onTopBar,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      toolbarHeight: 52,
      titleTextStyle: textTheme.titleMedium?.copyWith(
        color: g.onTopBar,
        fontSize: 17,
      ),
      iconTheme: IconThemeData(color: g.onTopBar),
      actionsIconTheme: IconThemeData(color: g.onTopBar),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: g.surface,
      surfaceTintColor: Colors.transparent,
      indicatorColor: g.selection,
      height: 68,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (states) => textTheme.labelMedium?.copyWith(
          fontWeight: states.contains(WidgetState.selected)
              ? FontWeight.w700
              : FontWeight.w500,
          color: states.contains(WidgetState.selected)
              ? g.textPrimary
              : g.textSecondary,
        ),
      ),
      iconTheme: WidgetStateProperty.resolveWith(
        (states) => IconThemeData(
          color: states.contains(WidgetState.selected)
              ? g.textPrimary
              : g.textSecondary,
        ),
      ),
    ),
    cardTheme: CardThemeData(
      color: g.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(GraphiteRadius.card),
        side: BorderSide(color: g.border),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: g.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(GraphiteRadius.dialog),
      ),
      titleTextStyle: textTheme.headlineSmall,
      contentTextStyle: textTheme.bodyMedium,
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: g.action,
        foregroundColor: g.onAction,
        elevation: 0,
        minimumSize: controlSize,
        shape: controlShape,
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: g.action,
        foregroundColor: g.onAction,
        minimumSize: controlSize,
        shape: controlShape,
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: g.textPrimary,
        minimumSize: controlSize,
        side: BorderSide(color: g.border),
        shape: controlShape,
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: g.textPrimary,
        minimumSize: controlSize,
        shape: controlShape,
        textStyle: const TextStyle(fontWeight: FontWeight.w700),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(minimumSize: controlSize),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: g.action,
      foregroundColor: g.onAction,
      elevation: 1,
      shape: controlShape,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: g.action,
        selectedForegroundColor: g.onAction,
        foregroundColor: g.textPrimary,
        side: BorderSide(color: g.border),
        minimumSize: controlSize,
        shape: controlShape,
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: g.surface,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(GraphiteRadius.control),
        borderSide: BorderSide(color: g.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(GraphiteRadius.control),
        borderSide: BorderSide(color: g.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(GraphiteRadius.control),
        borderSide: BorderSide(color: g.textPrimary, width: 1.5),
      ),
    ),
    searchBarTheme: SearchBarThemeData(
      backgroundColor: WidgetStatePropertyAll(g.surface),
      surfaceTintColor: const WidgetStatePropertyAll(Colors.transparent),
      elevation: const WidgetStatePropertyAll(0),
      side: WidgetStatePropertyAll(BorderSide(color: g.border)),
      shape: WidgetStatePropertyAll(controlShape),
      constraints: const BoxConstraints(minHeight: 48),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: g.textPrimary,
      unselectedLabelColor: g.textSecondary,
      indicatorColor: g.textPrimary,
      dividerColor: g.border,
      labelStyle: textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
      unselectedLabelStyle:
          textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w500),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? g.action : null,
      ),
      checkColor: WidgetStatePropertyAll(g.onAction),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: g.action,
      linearTrackColor: g.selection,
    ),
    listTileTheme: ListTileThemeData(
      iconColor: g.textPrimary,
      minVerticalPadding: 10,
      contentPadding:
          const EdgeInsets.symmetric(horizontal: GraphiteSpacing.page),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: g.textPrimary,
      contentTextStyle: TextStyle(color: g.background),
      shape: controlShape,
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: g.selection,
      side: BorderSide.none,
      labelStyle: textTheme.labelSmall?.copyWith(color: g.textPrimary),
    ),
  );
}
