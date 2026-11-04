import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/data/scan_repository.dart';
import 'package:camera_test_app/ui/bottom_navbar.dart';
import 'package:camera_test_app/ui/home/photo_flows.dart';
import 'package:camera_test_app/ui/inventory/build_compatibility_controller.dart';
import 'package:camera_test_app/ui/inventory/build_compatibility_page.dart'
    show catalogBuildCover;
import 'package:camera_test_app/ui/inventory/inventory_controller.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart'
    show PartImageBuilder, catalogPartImage;
import 'package:camera_test_app/ui/legoModelDetail/lego_model_detail_page.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';
import 'package:camera_test_app/ui/scan/pending_scans_page.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
import 'package:camera_test_app/ui/widgets/coverage_indicator.dart';
import 'package:camera_test_app/ui/widgets/graphite_widgets.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// «Inicio»: a four-column composition of blocks, like phone widgets.
///
/// 1. Escaneo rápido (4×2) · 2. Agregar piezas and Inventario (2×2 each) ·
/// 3. Recomendaciones para armar (4×2) · 4. Escaneos por revisar (4×1, only
/// when there are some). Units are proportions: blocks grow with their
/// content instead of clipping it.
class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    this.catalogRepository,
    this.inventoryRepository,
    this.scanRepository,
    this.authUserSource,
    this.coverImageBuilder,
    this.partImageBuilder,
    this.picker = pickPhotoWithImagePicker,
    this.userNameOf,
    this.photoScanDependencies,
  });

  /// Injected in tests; default to the Supabase-backed implementations.
  final CatalogRepository? catalogRepository;
  final InventoryRepository? inventoryRepository;
  final ScanRepository? scanRepository;
  final AuthUserSource? authUserSource;
  final PartImageBuilder? coverImageBuilder;
  final PartImageBuilder? partImageBuilder;
  final PhotoPicker picker;

  /// The signed-in user's name; injected in tests, read from the Supabase
  /// user's metadata (the «name» given at registration) otherwise.
  final String? Function()? userNameOf;

  /// Injected in tests; defaults to the real detector and Supabase.
  final PhotoScanDependencies? photoScanDependencies;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final CatalogRepository _catalogRepository;
  late final InventoryRepository _inventoryRepository;
  late final ScanRepository _scanRepository;
  late final AuthUserSource _authUserSource;
  late final InventoryController _inventory;
  late final BuildCompatibilityController _builds;
  late final PendingScansController _pending;
  AppShellScope? _shell;
  int _lastPendingCount = 0;

  @override
  void initState() {
    super.initState();
    _catalogRepository = widget.catalogRepository ?? CatalogRepository();
    _inventoryRepository = widget.inventoryRepository ?? InventoryRepository();
    _scanRepository = widget.scanRepository ?? ScanRepository();
    _authUserSource = widget.authUserSource ?? AuthUserSource();
    _inventory = InventoryController(
      repository: _inventoryRepository,
      authUserSource: _authUserSource,
    )..start();
    _builds = BuildCompatibilityController(
      catalogRepository: _catalogRepository,
      inventoryRepository: _inventoryRepository,
      authUserSource: _authUserSource,
    )..start();
    _pending = PendingScansController(
      repository: _scanRepository,
      authUserSource: _authUserSource,
    )..start();
    _pending.addListener(_trackPending);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shell = AppShellScope.maybeOf(context);
    if (shell != _shell) {
      _shell?.selectedTab.removeListener(_onTabChanged);
      _shell = shell;
      _shell?.selectedTab.addListener(_onTabChanged);
    }
  }

  /// Coming back to Inicio re-reads what other tabs may have changed.
  void _onTabChanged() {
    if (_shell?.selectedTab.value == AppTab.home) _refreshAll();
  }

  void _trackPending() {
    if (_pending.status == PendingScansStatus.ready) {
      _lastPendingCount = _pending.scans.length;
    } else if (_pending.status != PendingScansStatus.loading) {
      _lastPendingCount = 0;
    }
  }

  Future<void> _refreshAll() async {
    await Future.wait([
      _inventory.refresh(),
      _builds.refresh(),
      _pending.refresh(),
    ]);
  }

  @override
  void dispose() {
    _shell?.selectedTab.removeListener(_onTabChanged);
    _pending.removeListener(_trackPending);
    _inventory.dispose();
    _builds.dispose();
    _pending.dispose();
    super.dispose();
  }

  PhotoScanDependencies get _scanDependencies =>
      widget.photoScanDependencies ??
      PhotoScanDependencies(scanRepository: _scanRepository);

  /// The quick scan itself writes nothing, but its explicit «Revisar y
  /// agregar al inventario» can, so Inicio re-reads on return.
  Future<void> _quickScan() async {
    await startQuickScan(
      context,
      picker: widget.picker,
      catalogRepository: _catalogRepository,
      authUserSource: _authUserSource,
      inventoryRepository: _inventoryRepository,
      dependencies: _scanDependencies,
    );
    if (mounted) await _refreshAll();
  }

  Future<void> _addPieces() async {
    await startAddPieces(
      context,
      inventoryRepository: _inventoryRepository,
      authUserSource: _authUserSource,
      partImageBuilder: widget.partImageBuilder ?? catalogPartImage,
      currentQuantities: _inventory.status == InventoryStatus.ready
          ? {for (final i in _inventory.items) i.partNumber: i.quantity}
          : null,
      picker: widget.picker,
      dependencies: _scanDependencies,
    );
    if (mounted) await _refreshAll();
  }

  void _openInventory() => _shell?.goTo(AppTab.inventory);

  void _openRecommendations() =>
      _shell?.goTo(AppTab.build, section: BuildSection.withMyPieces);

  Future<void> _openPending() async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => PendingScansPage(
        scanRepository: _scanRepository,
        inventoryRepository: _inventoryRepository,
        authUserSource: _authUserSource,
      ),
    ));
    if (mounted) await _refreshAll();
  }

  Future<void> _openBuild(BuildEvaluation evaluation) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => LegoModelDetailPage(
        legoBuild: LegoBuild.fromCatalogBuild(evaluation.build),
        catalogRepository: _catalogRepository,
        inventoryRepository: _inventoryRepository,
        authUserSource: _authUserSource,
        coverImageBuilder: widget.coverImageBuilder,
        partImageBuilder: widget.partImageBuilder,
      ),
    ));
    if (mounted) await _refreshAll();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const BrandAppBar(),
      body: ListenableBuilder(
        listenable: Listenable.merge([_inventory, _builds, _pending]),
        builder: (context, _) => RefreshIndicator(
          onRefresh: _refreshAll,
          child: LayoutBuilder(builder: (context, constraints) {
            const gap = GraphiteSpacing.grid;
            final width = constraints.maxWidth - 2 * GraphiteSpacing.page;
            // One column of the conceptual 4-column grid.
            final unit = (width - 3 * gap) / 4;
            final twoRows = 2 * unit + gap;
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(
                  GraphiteSpacing.page,
                  GraphiteSpacing.xl,
                  GraphiteSpacing.page,
                  GraphiteSpacing.xxl),
              children: [
                Semantics(
                  header: true,
                  child: Text(_greeting(),
                      style: Theme.of(context).textTheme.headlineMedium),
                ),
                const SizedBox(height: GraphiteSpacing.l),
                _QuickScanBlock(minHeight: twoRows, onTap: _quickScan),
                const SizedBox(height: gap),
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: _HomeTile(
                          key: const ValueKey('home-add-pieces'),
                          minHeight: twoRows,
                          icon: Icons.add_a_photo_outlined,
                          title: 'Agregar piezas',
                          body: 'Cámara, galería o registro manual',
                          onTap: _addPieces,
                        ),
                      ),
                      const SizedBox(width: gap),
                      Expanded(
                        child: _HomeTile(
                          key: const ValueKey('home-inventory'),
                          minHeight: twoRows,
                          icon: Icons.inventory_2_outlined,
                          title: 'Inventario',
                          body: _inventorySummary(),
                          onTap: _openInventory,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: gap),
                _buildRecommendations(context, minHeight: twoRows),
                if (_authUserSource.currentUserId != null &&
                    _lastPendingCount > 0) ...[
                  const SizedBox(height: gap),
                  _PendingStrip(
                    minHeight: unit,
                    count: _lastPendingCount,
                    onTap: _openPending,
                  ),
                ],
              ],
            );
          }),
        ),
      ),
    );
  }

  /// «Hola, Julio» with a session, «Inicio» without one. Without a name on
  /// record it reads «Hola»: no name is invented.
  String _greeting() {
    if (_authUserSource.currentUserId == null) return 'Inicio';
    final name = firstName(widget.userNameOf != null
        ? widget.userNameOf!()
        : Supabase.instance.client.auth.currentUser?.userMetadata?['name']
            as String?);
    return name == null ? 'Hola' : 'Hola, $name';
  }

  String _inventorySummary() {
    switch (_inventory.status) {
      case InventoryStatus.signedOut:
        return 'Inicia sesión para ver tus piezas';
      case InventoryStatus.loading:
        return 'Cargando…';
      case InventoryStatus.error:
        return 'No se pudo cargar';
      case InventoryStatus.ready:
        final items = _inventory.items;
        final types = items.where((i) => i.quantity > 0).length;
        final units = items.fold<int>(0, (sum, i) => sum + i.quantity);
        if (units == 0) return 'Aún no tienes piezas';
        return '$units ${units == 1 ? 'pieza' : 'piezas'} · '
            '$types ${types == 1 ? 'tipo' : 'tipos'}';
    }
  }

  Widget _buildRecommendations(BuildContext context,
      {required double minHeight}) {
    final g = GraphiteColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    final Widget content;
    var showMore = false;
    switch (_builds.status) {
      case BuildCompatibilityStatus.signedOut:
        content = Text(
          'Inicia sesión para ver qué puedes armar con tu inventario.',
          style: textTheme.bodyMedium?.copyWith(color: g.textSecondary),
        );
      case BuildCompatibilityStatus.loading:
        content = const Center(
          child: Padding(
            padding: EdgeInsets.all(GraphiteSpacing.l),
            child: CircularProgressIndicator(),
          ),
        );
      case BuildCompatibilityStatus.error:
        content = Row(
          children: [
            Expanded(
              child: Text('No se pudieron calcular las recomendaciones.',
                  style: textTheme.bodyMedium),
            ),
            TextButton(
              onPressed: _builds.refresh,
              child: const Text('Reintentar'),
            ),
          ],
        );
      case BuildCompatibilityStatus.ready:
        final top = [
          ..._builds.inCategory(BuildCategory.buildable),
          ..._builds.inCategory(BuildCategory.partial),
        ].take(2).toList();
        showMore = true;
        if (top.isEmpty) {
          content = Text(
            _builds.inventoryEmpty
                ? 'Agrega piezas a tu inventario para ver qué puedes armar.'
                : 'Tus piezas todavía no cubren ningún modelo del catálogo.',
            style: textTheme.bodyMedium?.copyWith(color: g.textSecondary),
          );
        } else {
          content = IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < 2; i++) ...[
                  if (i > 0) const SizedBox(width: GraphiteSpacing.m),
                  Expanded(
                    child: i < top.length
                        ? _RecommendationItem(
                            evaluation: top[i],
                            image:
                                (widget.coverImageBuilder ?? catalogBuildCover)(
                                    context, top[i].build.coverImagePath),
                            onTap: () => _openBuild(top[i]),
                          )
                        : const SizedBox.shrink(),
                  ),
                ],
              ],
            ),
          );
        }
    }

    return Card(
      key: const ValueKey('home-recommendations'),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: minHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(GraphiteSpacing.l,
              GraphiteSpacing.s, GraphiteSpacing.s, GraphiteSpacing.l),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      header: true,
                      child: Text('Recomendaciones para armar',
                          style: textTheme.titleLarge),
                    ),
                  ),
                  if (showMore)
                    TextButton(
                      onPressed: _openRecommendations,
                      child: const Text('Ver más'),
                    ),
                ],
              ),
              const SizedBox(height: GraphiteSpacing.s),
              Padding(
                padding: const EdgeInsets.only(right: GraphiteSpacing.s),
                child: content,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickScanBlock extends StatelessWidget {
  const _QuickScanBlock({required this.minHeight, required this.onTap});

  final double minHeight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final g = GraphiteColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return Material(
      key: const ValueKey('home-quick-scan'),
      color: g.action,
      borderRadius: BorderRadius.circular(GraphiteRadius.card),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: const EdgeInsets.all(GraphiteSpacing.xl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Icon(Icons.photo_camera_outlined, color: g.onAction, size: 32),
                const SizedBox(height: GraphiteSpacing.l),
                Text(
                  'Escaneo rápido',
                  style: textTheme.headlineSmall?.copyWith(color: g.onAction),
                ),
                const SizedBox(height: GraphiteSpacing.xs),
                Text(
                  'Toma una foto y mira qué puedes armar',
                  style: textTheme.bodyLarge?.copyWith(color: g.onAction),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeTile extends StatelessWidget {
  const _HomeTile({
    super.key,
    required this.minHeight,
    required this.icon,
    required this.title,
    required this.body,
    required this.onTap,
  });

  final double minHeight;
  final IconData icon;
  final String title;
  final String body;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final g = GraphiteColors.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight),
          child: Padding(
            padding: const EdgeInsets.all(GraphiteSpacing.l),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Icon(icon, size: 28, color: g.textPrimary),
                const SizedBox(height: GraphiteSpacing.l),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: textTheme.titleLarge),
                    const SizedBox(height: 2),
                    Text(body, style: textTheme.bodySmall),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RecommendationItem extends StatelessWidget {
  const _RecommendationItem({
    required this.evaluation,
    required this.image,
    required this.onTap,
  });

  final BuildEvaluation evaluation;
  final Widget image;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      key: ValueKey('home-recommendation-${evaluation.build.id}'),
      borderRadius: BorderRadius.circular(GraphiteRadius.control),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(aspectRatio: 4 / 3, child: ImageTile(child: image)),
          const SizedBox(height: GraphiteSpacing.s),
          Text(
            evaluation.build.name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: GraphiteSpacing.xs),
          CoverageIndicator(result: evaluation.result),
        ],
      ),
    );
  }
}

class _PendingStrip extends StatelessWidget {
  const _PendingStrip({
    required this.minHeight,
    required this.count,
    required this.onTap,
  });

  final double minHeight;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Card(
      key: const ValueKey('home-pending-scans'),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: minHeight.clamp(56, 96)),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: GraphiteSpacing.l),
            child: Row(
              children: [
                const Icon(Icons.fact_check_outlined),
                const SizedBox(width: GraphiteSpacing.m),
                Expanded(
                  child: Text(
                    count == 1
                        ? '1 escaneo por revisar'
                        : '$count escaneos por revisar',
                    style: textTheme.titleMedium,
                  ),
                ),
                const Icon(Icons.chevron_right),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The first word of [fullName], or null when it is missing or blank.
String? firstName(String? fullName) {
  final words = fullName?.trim().split(RegExp(r'\s+')) ?? const [];
  return words.isEmpty || words.first.isEmpty ? null : words.first;
}
