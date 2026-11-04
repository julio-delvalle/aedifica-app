import 'package:cached_network_image/cached_network_image.dart';
import 'package:camera_test_app/config/app_config.dart';
import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/data/scan_repository.dart';
import 'package:camera_test_app/ui/bottom_navbar.dart';
import 'package:camera_test_app/ui/inventory/inventory_adjust_page.dart';
import 'package:camera_test_app/ui/inventory/inventory_controller.dart';
import 'package:camera_test_app/ui/inventory/part_detail_page.dart';
import 'package:camera_test_app/ui/home/photo_flows.dart';
import 'package:camera_test_app/ui/scan/pending_scans_page.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
import 'package:camera_test_app/ui/widgets/graphite_widgets.dart';
import 'package:flutter/material.dart';

typedef PartImageBuilder = Widget Function(
    BuildContext context, String? imagePath);

/// «Inventario», a tab of its own: the signed-in user's current inventory
/// (public.user_inventory joined with public.parts) as a compact list, with
/// «Agregar piezas», pending scans, manual adjustments and each part's
/// history.
class InventoryPage extends StatefulWidget {
  const InventoryPage({
    super.key,
    this.repository,
    this.authUserSource,
    this.partImageBuilder,
    this.scanRepository,
    this.picker = pickPhotoWithImagePicker,
    this.photoScanDependencies,
  });

  /// Injected in tests; defaults to the Supabase-backed repository.
  final InventoryRepository? repository;

  /// Injected in tests; defaults to the Supabase auth session.
  final AuthUserSource? authUserSource;

  /// Injected in tests; defaults to the catalog image from Storage.
  final PartImageBuilder? partImageBuilder;

  /// Injected in tests; created on first use otherwise.
  final ScanRepository? scanRepository;

  /// Opens the real camera/gallery picker; replaced in tests.
  final PhotoPicker picker;

  /// Injected in tests; defaults to the real detector and Supabase.
  final PhotoScanDependencies? photoScanDependencies;

  @override
  State<InventoryPage> createState() => _InventoryPageState();
}

class _InventoryPageState extends State<InventoryPage> {
  late final InventoryRepository _repository;
  late final AuthUserSource _authUserSource;
  late final InventoryController _controller;
  AppShellScope? _shell;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? InventoryRepository();
    _authUserSource = widget.authUserSource ?? AuthUserSource();
    _controller = InventoryController(
      repository: _repository,
      authUserSource: _authUserSource,
    )..start();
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

  /// Back on «Inventario»: a scan may have been confirmed from Inicio.
  void _onTabChanged() {
    if (_shell?.selectedTab.value == AppTab.inventory) _controller.refresh();
  }

  /// Saved scans waiting for review. A scan confirmed there (M2.5) changes
  /// the inventory, so it is re-read from the server on return.
  Future<void> _openPendingScans() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => PendingScansPage(
          scanRepository: widget.scanRepository,
          inventoryRepository: _repository,
          authUserSource: _authUserSource,
        ),
      ),
    );
    if (!mounted) return;
    await _controller.refresh();
  }

  /// Opens the manual adjustment screen on this tab's navigator, then
  /// re-reads the inventory from the server whatever happened there.
  Future<void> _openAdjust() async {
    final items = _controller.items;
    final currentQuantities = _controller.status == InventoryStatus.ready
        ? {for (final item in items) item.partNumber: item.quantity}
        : null;

    await openInventoryAdjustment(
      context,
      repository: _repository,
      authUserSource: _authUserSource,
      partImageBuilder: widget.partImageBuilder ?? catalogPartImage,
      currentQuantities: currentQuantities,
    );
    if (!mounted) return;
    await _controller.refresh();
  }

  /// The same «Agregar piezas» dialog as Inicio; re-reads on return.
  Future<void> _openAddPieces() async {
    final items = _controller.items;
    await startAddPieces(
      context,
      inventoryRepository: _repository,
      authUserSource: _authUserSource,
      partImageBuilder: widget.partImageBuilder ?? catalogPartImage,
      currentQuantities: _controller.status == InventoryStatus.ready
          ? {for (final item in items) item.partNumber: item.quantity}
          : null,
      picker: widget.picker,
      dependencies: widget.photoScanDependencies ??
          PhotoScanDependencies(scanRepository: widget.scanRepository),
    );
    if (!mounted) return;
    await _controller.refresh();
  }

  /// Opens the part's detail and history (M2.6); the inventory is re-read on
  /// return, since an adjustment or an undo may have happened there.
  Future<void> _openDetail(InventoryItem item) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => PartDetailPage(
          item: item,
          repository: _repository,
          authUserSource: _authUserSource,
          partImageBuilder: widget.partImageBuilder ?? catalogPartImage,
        ),
      ),
    );
    if (!mounted) return;
    await _controller.refresh();
  }

  @override
  void dispose() {
    _shell?.selectedTab.removeListener(_onTabChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final canRefresh = _controller.isSignedIn &&
            _controller.status != InventoryStatus.loading &&
            !_controller.isRefreshing;

        return Scaffold(
          appBar: BrandAppBar(
            actions: [
              if (_controller.isSignedIn) ...[
                IconButton(
                  icon: const Icon(Icons.add_a_photo_outlined),
                  tooltip: 'Agregar piezas',
                  onPressed: _openAddPieces,
                ),
                IconButton(
                  icon: const Icon(Icons.fact_check_outlined),
                  tooltip: 'Escaneos pendientes',
                  onPressed: _openPendingScans,
                ),
              ],
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: 'Actualizar',
                onPressed: canRefresh ? _controller.refresh : null,
              ),
            ],
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PageHeading('Mi inventario', subtitle: _totals()),
              Expanded(child: _buildBody(context)),
            ],
          ),
          floatingActionButton: _controller.isSignedIn
              ? FloatingActionButton.extended(
                  onPressed: _openAdjust,
                  icon: const Icon(Icons.edit),
                  label: const Text('Ajustar'),
                )
              : null,
        );
      },
    );
  }

  /// Small totals under the title, once a list is loaded.
  String? _totals() {
    if (_controller.status != InventoryStatus.ready ||
        _controller.items.isEmpty) {
      return null;
    }
    final items = _controller.items;
    // Rows at 0 are listed (their history stays reachable) but are not
    // counted as part types in stock.
    final inStock = items.where((item) => item.quantity > 0).length;
    final outOfStock = items.length - inStock;
    final totalUnits = items.fold<int>(0, (sum, item) => sum + item.quantity);
    return '$inStock tipos de pieza · $totalUnits unidades'
        '${outOfStock == 0 ? '' : ' · $outOfStock sin existencias'}';
  }

  Widget _buildBody(BuildContext context) {
    switch (_controller.status) {
      case InventoryStatus.signedOut:
        return _buildSignedOutView(context);
      case InventoryStatus.loading:
        return const Center(child: CircularProgressIndicator());
      case InventoryStatus.error:
        return _refreshable(_buildMessage(
          context,
          icon: Icons.cloud_off,
          message: 'No se pudo cargar tu inventario.',
          action: ElevatedButton(
            onPressed: _controller.refresh,
            child: const Text('Reintentar'),
          ),
        ));
      case InventoryStatus.ready:
        if (_controller.items.isEmpty) {
          // With no list to keep on screen, a failed refresh is shown as an
          // error: an empty inventory can't be confirmed as current.
          if (_controller.refreshFailed) {
            return _refreshable(_buildMessage(
              context,
              icon: Icons.cloud_off,
              message: 'No se pudo actualizar tu inventario.',
              action: ElevatedButton(
                onPressed: _controller.refresh,
                child: const Text('Reintentar'),
              ),
            ));
          }
          return _refreshable(_buildMessage(
            context,
            icon: Icons.inventory_2_outlined,
            message: 'Tu inventario está vacío.',
          ));
        }
        return _refreshable(_buildItemList(context));
    }
  }

  Widget _buildSignedOutView(BuildContext context) {
    return StateMessage(
      icon: Icons.lock_outline,
      message: '¡Para ver tu inventario, debes iniciar sesión!',
      action: ElevatedButton(
        onPressed: () {
          Navigator.of(context, rootNavigator: true).pushNamed('/login');
        },
        child: const Text('Iniciar sesión'),
      ),
    );
  }

  Widget _refreshable(Widget child) {
    return RefreshIndicator(onRefresh: _controller.refresh, child: child);
  }

  /// Scrollable so pull-to-refresh also works on the empty and error states.
  Widget _buildMessage(
    BuildContext context, {
    required IconData icon,
    required String message,
    Widget? action,
  }) {
    return StateMessage(icon: icon, message: message, action: action);
  }

  Widget _buildItemList(BuildContext context) {
    final items = _controller.items;
    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      // Room for the "Ajustar" button over the last row.
      padding: const EdgeInsets.only(bottom: 88),
      itemCount: items.length + 1,
      separatorBuilder: (context, index) => index == 0
          ? const SizedBox.shrink()
          : const Divider(indent: GraphiteSpacing.page + 60),
      itemBuilder: (context, index) {
        if (index == 0) {
          if (!_controller.refreshFailed) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.fromLTRB(GraphiteSpacing.page, 0,
                GraphiteSpacing.page, GraphiteSpacing.s),
            child: Text(
              'No se pudo actualizar. Desliza hacia abajo para '
              'reintentar.',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          );
        }
        return _buildItemTile(context, items[index - 1]);
      },
    );
  }

  Widget _buildItemTile(BuildContext context, InventoryItem item) {
    final imageBuilder = widget.partImageBuilder ?? catalogPartImage;
    return InventoryRow(
      key: ValueKey('inventory-${item.partNumber}'),
      name: item.name == null
          ? 'Nombre no disponible'
          : partDisplayName(item.name, item.partNumber),
      partNumber: item.partNumber,
      image: imageBuilder(context, item.imagePath),
      quantity: item.quantity,
      onTap: () => _openDetail(item),
    );
  }
}

/// The catalog image of a part from Storage, with the usual fallbacks.
Widget catalogPartImage(BuildContext context, String? imagePath) {
  return CachedNetworkImage(
    imageUrl: AppConfig.catalogAssetUrl(imagePath),
    fit: BoxFit.contain,
    placeholder: (context, url) =>
        const Center(child: CircularProgressIndicator(strokeWidth: 2)),
    errorWidget: (context, url, error) => const Icon(Icons.extension),
  );
}
