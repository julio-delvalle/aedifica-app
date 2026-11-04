import 'package:cached_network_image/cached_network_image.dart';
import 'package:camera_test_app/config/app_config.dart';
import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/ui/inventory/build_compatibility_controller.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart'
    show PartImageBuilder;
import 'package:camera_test_app/ui/legoModelDetail/lego_model_detail_page.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
import 'package:camera_test_app/ui/widgets/coverage_indicator.dart';
import 'package:camera_test_app/ui/widgets/graphite_widgets.dart';
import 'package:flutter/material.dart';

/// «Construcciones con mi inventario» (M3.3/M3.4) as its own page: each
/// catalog build with its completeness against the user's saved balances,
/// ranked. Read-only. Inside the app it is «Construir → Con mis piezas».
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
  late final CatalogRepository _catalogRepository;
  late final BuildCompatibilityController _controller;

  @override
  void initState() {
    super.initState();
    _catalogRepository = widget.catalogRepository ?? CatalogRepository();
    _controller = BuildCompatibilityController(
      catalogRepository: _catalogRepository,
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
            actions: [
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: 'Actualizar',
                onPressed: canRefresh ? _controller.refresh : null,
              ),
            ],
          ),
          body: BuildCompatibilityView(
            controller: _controller,
            catalogRepository: _catalogRepository,
            inventoryRepository: widget.inventoryRepository,
            authUserSource: widget.authUserSource,
            partImageBuilder: widget.partImageBuilder,
            coverImageBuilder: widget.coverImageBuilder,
          ),
        );
      },
    );
  }
}

/// The ranked list of a [BuildCompatibilityController]: complete and
/// partial builds by coverage, then those without coverage or data. Tapping
/// a build opens its single detail, which lists every part it needs.
class BuildCompatibilityView extends StatelessWidget {
  const BuildCompatibilityView({
    super.key,
    required this.controller,
    required this.catalogRepository,
    required this.inventoryRepository,
    required this.authUserSource,
    this.partImageBuilder,
    this.coverImageBuilder,
    this.onReturn,
  });

  final BuildCompatibilityController controller;
  final CatalogRepository catalogRepository;
  final InventoryRepository inventoryRepository;
  final AuthUserSource authUserSource;
  final PartImageBuilder? partImageBuilder;
  final PartImageBuilder? coverImageBuilder;

  /// Called when a detail opened from here is closed.
  final VoidCallback? onReturn;

  static const _sections = [
    (BuildCategory.buildable, 'Construibles'),
    (BuildCategory.partial, 'Parciales'),
    (BuildCategory.noCoverage, 'Sin cobertura'),
    (BuildCategory.noBom, 'Sin información de piezas'),
    (BuildCategory.notEvaluable, 'Datos no evaluables'),
  ];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    switch (controller.status) {
      case BuildCompatibilityStatus.signedOut:
        return StateMessage(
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
        if (controller.catalogFailed && controller.inventoryFailed) {
          message = 'No se pudieron cargar el catálogo ni tu inventario.';
        } else if (controller.catalogFailed) {
          message = 'No se pudo cargar el catálogo de construcciones.';
        } else {
          message = 'No se pudo cargar tu inventario.';
        }
        return _refreshable(StateMessage(
          icon: Icons.cloud_off,
          message: message,
          action: ElevatedButton(
            onPressed: controller.refresh,
            child: const Text('Reintentar'),
          ),
        ));
      case BuildCompatibilityStatus.ready:
        if (controller.catalogEmpty) {
          return _refreshable(const StateMessage(
            icon: Icons.category_outlined,
            message: 'El catálogo no tiene construcciones.',
          ));
        }
        return _refreshable(_buildList(context));
    }
  }

  Widget _refreshable(Widget child) =>
      RefreshIndicator(onRefresh: controller.refresh, child: child);

  Widget _buildList(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: GraphiteSpacing.xl),
      children: [
        if (controller.isRefreshing) const LinearProgressIndicator(),
        Padding(
          padding: const EdgeInsets.fromLTRB(
              GraphiteSpacing.page, GraphiteSpacing.l, GraphiteSpacing.page, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Cada construcción se evalúa por separado con tu inventario '
                'actual; no se reserva ninguna pieza.',
                style: textTheme.bodySmall,
              ),
              if (controller.inventoryEmpty)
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
    final evaluations = controller.inCategory(category);
    if (evaluations.isEmpty) return const [];
    return [
      SectionTitle('$title (${evaluations.length})'),
      for (final evaluation in evaluations) _buildTile(context, evaluation),
    ];
  }

  Future<void> _open(BuildContext context, BuildEvaluation evaluation) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => LegoModelDetailPage(
        legoBuild: LegoBuild.fromCatalogBuild(evaluation.build),
        catalogRepository: catalogRepository,
        inventoryRepository: inventoryRepository,
        authUserSource: authUserSource,
        partImageBuilder: partImageBuilder,
        coverImageBuilder: coverImageBuilder,
      ),
    ));
    onReturn?.call();
  }

  Widget _buildTile(BuildContext context, BuildEvaluation evaluation) {
    final textTheme = Theme.of(context).textTheme;
    final builder = coverImageBuilder ?? catalogBuildCover;
    final result = evaluation.result;
    return InkWell(
      key: ValueKey('build-${evaluation.build.id}'),
      onTap: () => _open(context, evaluation),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: GraphiteSpacing.page,
          vertical: GraphiteSpacing.s,
        ),
        child: Row(
          children: [
            ImageTile(
              child: catalogImageBox(
                  56, builder(context, evaluation.build.coverImagePath)),
            ),
            const SizedBox(width: GraphiteSpacing.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    evaluation.build.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleMedium,
                  ),
                  const SizedBox(height: GraphiteSpacing.xs),
                  CoverageIndicator(
                    result: result,
                    notEvaluableLabel:
                        'Los datos de piezas de esta construcción no son '
                        'válidos.',
                  ),
                  if (result != null &&
                      result.hasSufficientData &&
                      !result.isBuildable)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        _missingSummary(evaluation),
                        style: textTheme.bodySmall,
                      ),
                    ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right),
          ],
        ),
      ),
    );
  }

  /// «Faltan 3 piezas de 2 tipos», from the engine's missingByPart.
  String _missingSummary(BuildEvaluation evaluation) {
    final missing = evaluation.result!.missingByPart;
    final units = missing.values.fold<int>(0, (sum, n) => sum + n);
    final types = missing.length;
    return 'Faltan $units ${units == 1 ? 'pieza' : 'piezas'} de $types '
        '${types == 1 ? 'tipo' : 'tipos'}';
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
      child: Center(
        child: Icon(Icons.view_in_ar_outlined,
            color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    );
  }
}
