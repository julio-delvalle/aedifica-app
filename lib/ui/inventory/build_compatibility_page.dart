import 'package:cached_network_image/cached_network_image.dart';
import 'package:camera_test_app/config/app_config.dart';
import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/ui/inventory/build_compatibility_controller.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart'
    show PartImageBuilder, catalogPartImage;
import 'package:flutter/material.dart';

/// «Construcciones con mi inventario» (M3.3/M3.4): each catalog build with
/// its completeness against the user's saved balances, ranked, and on demand
/// every part it needs. Read-only.
class BuildCompatibilityPage extends StatefulWidget {
  const BuildCompatibilityPage({
    super.key,
    this.catalogRepository,
    required this.inventoryRepository,
    required this.authUserSource,
    this.partImageBuilder,
    this.coverImageBuilder,
  });

  /// Injected in tests; created when the page opens otherwise.
  final CatalogRepository? catalogRepository;
  final InventoryRepository inventoryRepository;
  final AuthUserSource authUserSource;

  /// Injected in tests; default to the catalog images from Storage.
  final PartImageBuilder? partImageBuilder;
  final PartImageBuilder? coverImageBuilder;

  @override
  State<BuildCompatibilityPage> createState() => _BuildCompatibilityPageState();
}

class _BuildCompatibilityPageState extends State<BuildCompatibilityPage> {
  late final BuildCompatibilityController _controller;

  static const _sections = [
    (BuildCategory.buildable, 'Construibles'),
    (BuildCategory.partial, 'Parciales'),
    (BuildCategory.noCoverage, 'Sin cobertura'),
    (BuildCategory.noBom, 'Sin información de piezas'),
    (BuildCategory.notEvaluable, 'Datos no evaluables'),
  ];

  @override
  void initState() {
    super.initState();
    _controller = BuildCompatibilityController(
      catalogRepository: widget.catalogRepository ?? CatalogRepository(),
      inventoryRepository: widget.inventoryRepository,
      authUserSource: widget.authUserSource,
    )..start();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final canRefresh = _controller.isSignedIn &&
            _controller.status != BuildCompatibilityStatus.loading &&
            !_controller.isRefreshing;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Construcciones con mi inventario'),
            backgroundColor: Theme.of(context).colorScheme.inversePrimary,
            actions: [
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: 'Actualizar',
                onPressed: canRefresh ? _controller.refresh : null,
              ),
            ],
          ),
          body: _buildBody(context),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context) {
    switch (_controller.status) {
      case BuildCompatibilityStatus.signedOut:
        return _message(
          context,
          icon: Icons.lock_outline,
          message: 'Inicia sesión para comparar las construcciones con tu '
              'inventario.',
          action: ElevatedButton(
            onPressed: () =>
                Navigator.of(context, rootNavigator: true).pushNamed('/login'),
            child: const Text('Iniciar sesión'),
          ),
        );
      case BuildCompatibilityStatus.loading:
        return const Center(child: CircularProgressIndicator());
      case BuildCompatibilityStatus.error:
        final String message;
        if (_controller.catalogFailed && _controller.inventoryFailed) {
          message = 'No se pudieron cargar el catálogo ni tu inventario.';
        } else if (_controller.catalogFailed) {
          message = 'No se pudo cargar el catálogo de construcciones.';
        } else {
          message = 'No se pudo cargar tu inventario.';
        }
        return _refreshable(_message(
          context,
          icon: Icons.cloud_off,
          message: message,
          action: ElevatedButton(
            onPressed: _controller.refresh,
            child: const Text('Reintentar'),
          ),
        ));
      case BuildCompatibilityStatus.ready:
        if (_controller.catalogEmpty) {
          return _refreshable(_message(
            context,
            icon: Icons.category_outlined,
            message: 'El catálogo no tiene construcciones.',
          ));
        }
        return _refreshable(_buildList(context));
    }
  }

  Widget _refreshable(Widget child) =>
      RefreshIndicator(onRefresh: _controller.refresh, child: child);

  /// Scrollable so pull-to-refresh also works on the message states.
  Widget _message(
    BuildContext context, {
    required IconData icon,
    required String message,
    Widget? action,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) => ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 48, color: Colors.grey),
                    const SizedBox(height: 16),
                    Text(
                      message,
                      style: const TextStyle(fontSize: 16),
                      textAlign: TextAlign.center,
                    ),
                    if (action != null) ...[
                      const SizedBox(height: 16),
                      action,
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

  Widget _buildList(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (_controller.isRefreshing) const LinearProgressIndicator(),
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Cada construcción se evalúa por separado con tu inventario '
                'actual; no se reserva ninguna pieza.',
                style: TextStyle(color: Colors.grey),
              ),
              if (_controller.inventoryEmpty)
                const Padding(
                  padding: EdgeInsets.only(top: 8.0),
                  child: Text('Tu inventario está vacío.'),
                ),
            ],
          ),
        ),
        for (final (category, title) in _sections)
          ..._buildSection(context, category, title),
      ],
    );
  }

  List<Widget> _buildSection(
    BuildContext context,
    BuildCategory category,
    String title,
  ) {
    final evaluations = _controller.inCategory(category);
    if (evaluations.isEmpty) return const [];
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(
          '$title (${evaluations.length})',
          style: Theme.of(context).textTheme.titleMedium,
        ),
      ),
      for (final evaluation in evaluations) _buildTile(context, evaluation),
    ];
  }

  Widget _buildThumbnail(BuildContext context, CatalogBuild build) {
    final builder = widget.coverImageBuilder ?? catalogBuildCover;
    return catalogImageBox(56, builder(context, build.coverImagePath));
  }

  Widget _buildTile(BuildContext context, BuildEvaluation evaluation) {
    final key = ValueKey('build-${evaluation.build.id}');
    final leading = _buildThumbnail(context, evaluation.build);
    final title = Text(
      evaluation.build.name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
    );
    final result = evaluation.result;
    if (result == null) {
      return ListTile(
        key: key,
        leading: leading,
        title: title,
        subtitle: const Text(
          'Los datos de piezas de esta construcción no son válidos.',
        ),
      );
    }
    if (!result.hasSufficientData) {
      return ListTile(
        key: key,
        leading: leading,
        title: title,
        subtitle: const Text('Sin información de piezas para evaluarla.'),
      );
    }

    return ExpansionTile(
      key: key,
      leading: leading,
      title: title,
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${formatCompleteness(result)} · ${result.coveredUnits}/'
            '${result.requiredUnits} piezas · '
            '${result.isBuildable ? 'Construible' : 'Incompleta'}',
          ),
          const SizedBox(height: 4),
          LinearProgressIndicator(value: result.completeness),
        ],
      ),
      childrenPadding: const EdgeInsets.only(left: 16),
      children: [
        for (final line in evaluation.parts)
          _buildPartRow(context, evaluation, line),
      ],
    );
  }

  Widget _buildPartRow(
    BuildContext context,
    BuildEvaluation evaluation,
    BuildPartLine line,
  ) {
    final imageBuilder = widget.partImageBuilder ?? catalogPartImage;
    return ListTile(
      key: ValueKey('part-${evaluation.build.id}-${line.partNumber}'),
      dense: true,
      leading: catalogImageBox(40, imageBuilder(context, line.imagePath)),
      title: Text(
        line.name ?? 'Nombre no disponible',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      // Units of this build's requirement, not the whole stock held.
      subtitle: Text(
        'Pieza ${line.partNumber} · ${line.covered}/${line.required} '
        'cubiertas',
      ),
      trailing: line.isCovered
          ? const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.check_circle, color: Colors.green, size: 20),
                SizedBox(width: 4),
                Text('Disponible'),
              ],
            )
          : Text(
              'Faltan ${line.missing}',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
    );
  }
}

/// The fixed square every image of this screen is laid out in. The
/// constraints are tight, so an image drawn with BoxFit.contain (as the
/// catalog builders do) scales by its longest side and stays whole and
/// centred, with no cropping and nothing drawn outside the box.
Widget catalogImageBox(double size, Widget image) =>
    SizedBox.square(dimension: size, child: image);

/// A build's cover from the catalog bucket, whole (BoxFit.contain), with a
/// neutral placeholder while it loads and the same neutral tile when there
/// is no cover or it fails.
Widget catalogBuildCover(BuildContext context, String? coverImagePath) {
  if (coverImagePath == null || coverImagePath.trim().isEmpty) {
    return const _CoverFallback();
  }
  return CachedNetworkImage(
    imageUrl: AppConfig.catalogAssetUrl(coverImagePath),
    fit: BoxFit.contain,
    placeholder: (context, url) =>
        const Center(child: CircularProgressIndicator(strokeWidth: 2)),
    errorWidget: (context, url, error) => const _CoverFallback(),
  );
}

class _CoverFallback extends StatelessWidget {
  const _CoverFallback();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        borderRadius: const BorderRadius.all(Radius.circular(8)),
      ),
      child: const Center(
        child: Icon(Icons.view_in_ar_outlined, color: Colors.grey),
      ),
    );
  }
}
