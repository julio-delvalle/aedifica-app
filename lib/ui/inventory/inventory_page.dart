import 'package:cached_network_image/cached_network_image.dart';
import 'package:camera_test_app/config/app_config.dart';
import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/ui/inventory/inventory_controller.dart';
import 'package:flutter/material.dart';

typedef PartImageBuilder = Widget Function(
    BuildContext context, String? imagePath);

/// Read-only view of the signed-in user's current inventory
/// (public.user_inventory joined with public.parts).
class InventoryPage extends StatefulWidget {
  const InventoryPage({
    super.key,
    this.repository,
    this.authUserSource,
    this.partImageBuilder,
  });

  /// Injected in tests; defaults to the Supabase-backed repository.
  final InventoryRepository? repository;

  /// Injected in tests; defaults to the Supabase auth session.
  final AuthUserSource? authUserSource;

  /// Injected in tests; defaults to the catalog image from Storage.
  final PartImageBuilder? partImageBuilder;

  @override
  State<InventoryPage> createState() => _InventoryPageState();
}

class _InventoryPageState extends State<InventoryPage> {
  late final InventoryController _controller;

  @override
  void initState() {
    super.initState();
    _controller = InventoryController(
      repository: widget.repository ?? InventoryRepository(),
      authUserSource: widget.authUserSource ?? AuthUserSource(),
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
            _controller.status != InventoryStatus.loading &&
            !_controller.isRefreshing;

        return Scaffold(
          appBar: AppBar(
            title: const Text('Mi inventario'),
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
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '¡Para ver tu inventario, debes iniciar sesión!',
              style: TextStyle(fontSize: 16),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: () {
                Navigator.of(context, rootNavigator: true).pushNamed('/login');
              },
              child: const Text('Iniciar sesión'),
            ),
          ],
        ),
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

  Widget _buildItemList(BuildContext context) {
    final items = _controller.items;
    final totalUnits = items.fold<int>(0, (sum, item) => sum + item.quantity);

    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      itemCount: items.length + 1,
      separatorBuilder: (context, index) => const Divider(height: 1),
      itemBuilder: (context, index) {
        if (index == 0) {
          return Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${items.length} tipos de pieza · $totalUnits unidades',
                  style: const TextStyle(color: Colors.grey),
                ),
                if (_controller.refreshFailed)
                  Padding(
                    padding: const EdgeInsets.only(top: 8.0),
                    child: Text(
                      'No se pudo actualizar. Desliza hacia abajo para '
                      'reintentar.',
                      style:
                          TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ),
              ],
            ),
          );
        }
        return _buildItemTile(context, items[index - 1]);
      },
    );
  }

  Widget _buildItemTile(BuildContext context, InventoryItem item) {
    final imageBuilder = widget.partImageBuilder ?? _defaultPartImage;
    return ListTile(
      leading: SizedBox(
        width: 48,
        height: 48,
        child: imageBuilder(context, item.imagePath),
      ),
      title: Text(item.name ?? 'Nombre no disponible'),
      subtitle: Text('Pieza ${item.partNumber}'),
      trailing: Text(
        '×${item.quantity}',
        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
      ),
    );
  }

  static Widget _defaultPartImage(BuildContext context, String? imagePath) {
    return CachedNetworkImage(
      imageUrl: AppConfig.catalogAssetUrl(imagePath),
      fit: BoxFit.contain,
      placeholder: (context, url) =>
          const Center(child: CircularProgressIndicator(strokeWidth: 2)),
      errorWidget: (context, url, error) => const Icon(Icons.extension),
    );
  }
}
