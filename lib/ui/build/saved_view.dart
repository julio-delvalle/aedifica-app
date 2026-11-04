import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/data/saved_models_repository.dart';
import 'package:camera_test_app/ui/build/explore_view.dart'
    show ModelNavigation;
import 'package:camera_test_app/ui/inventory/inventory_page.dart'
    show PartImageBuilder;
import 'package:camera_test_app/ui/saved/saved_models_controller.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
import 'package:camera_test_app/ui/widgets/graphite_dialog.dart';
import 'package:camera_test_app/ui/widgets/graphite_widgets.dart';
import 'package:flutter/material.dart';

/// «Guardados»: «Todos los guardados» always first, then the personal collections. There
/// is no general «create collection» button here: collections are created
/// from «Guardar en colección».
class SavedView extends StatefulWidget {
  const SavedView({
    super.key,
    required this.catalogRepository,
    required this.inventoryRepository,
    required this.authUserSource,
    this.savedModels,
    this.coverImageBuilder,
    this.partImageBuilder,
  });

  final CatalogRepository catalogRepository;
  final InventoryRepository inventoryRepository;
  final AuthUserSource authUserSource;

  /// Defaults to the app's SavedModelsScope.
  final SavedModelsController? savedModels;
  final PartImageBuilder? coverImageBuilder;
  final PartImageBuilder? partImageBuilder;

  @override
  State<SavedView> createState() => _SavedViewState();
}

class _SavedViewState extends State<SavedView>
    with AutomaticKeepAliveClientMixin {
  Map<String, CatalogBuild> _catalog = const {};
  bool _catalogFailed = false;

  @override
  bool get wantKeepAlive => true;

  SavedModelsController? get _controller =>
      widget.savedModels ?? SavedModelsScope.maybeOf(context);

  ModelNavigation get _navigation => ModelNavigation(
        catalogRepository: widget.catalogRepository,
        inventoryRepository: widget.inventoryRepository,
        authUserSource: widget.authUserSource,
        savedModels: widget.savedModels,
        coverImageBuilder: widget.coverImageBuilder,
        partImageBuilder: widget.partImageBuilder,
      );

  @override
  void initState() {
    super.initState();
    _loadCatalog();
  }

  Future<void> _loadCatalog() async {
    try {
      final builds = await widget.catalogRepository.listBuilds();
      if (!mounted) return;
      setState(() {
        _catalog = {for (final b in builds) b.id: b};
        _catalogFailed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _catalogFailed = true);
    }
  }

  Future<void> _refresh() async {
    await Future.wait([
      _loadCatalog(),
      if (_controller != null) _controller!.refresh(),
    ]);
  }

  void _open(String? collectionId) {
    final controller = _controller!;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => SavedCollectionPage(
        controller: controller,
        collectionId: collectionId,
        catalog: _catalog,
        navigation: _navigation,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final controller = _controller;
    if (controller == null) return const _UnavailableMessage();
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        switch (controller.status) {
          case SavedModelsStatus.signedOut:
            return StateMessage(
              icon: Icons.bookmark_border,
              message: 'Inicia sesión para ver tus modelos guardados.',
              action: ElevatedButton(
                onPressed: () => Navigator.of(context, rootNavigator: true)
                    .pushNamed('/login'),
                child: const Text('Iniciar sesión'),
              ),
            );
          case SavedModelsStatus.loading:
            return const Center(child: CircularProgressIndicator());
          case SavedModelsStatus.unavailable:
            return RefreshIndicator(
                onRefresh: _refresh, child: const _UnavailableMessage());
          case SavedModelsStatus.error:
            return RefreshIndicator(
              onRefresh: _refresh,
              child: StateMessage(
                icon: Icons.cloud_off,
                message: 'No se pudieron cargar tus guardados.',
                action: ElevatedButton(
                  onPressed: controller.refresh,
                  child: const Text('Reintentar'),
                ),
              ),
            );
          case SavedModelsStatus.ready:
            return RefreshIndicator(
              onRefresh: _refresh,
              child: _buildGrid(context, controller),
            );
        }
      },
    );
  }

  Widget _cover(BuildContext context, List<String> buildIds) {
    final first = buildIds
        .map((id) => _catalog[id])
        .whereType<CatalogBuild>()
        .firstOrNull;
    if (first == null) {
      return Icon(Icons.bookmarks_outlined,
          size: 40, color: GraphiteColors.of(context).textSecondary);
    }
    return _navigation.cover(context, first.coverImagePath);
  }

  Widget _buildGrid(BuildContext context, SavedModelsController controller) {
    final snapshot = controller.snapshot;
    final textTheme = Theme.of(context).textTheme;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.only(bottom: GraphiteSpacing.xxl),
      children: [
        if (controller.isDemo) const _DemoNotice(),
        if (controller.refreshFailed)
          Padding(
            key: const ValueKey('saved-refresh-failed'),
            padding: const EdgeInsets.fromLTRB(GraphiteSpacing.page,
                GraphiteSpacing.l, GraphiteSpacing.page, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'No se pudieron actualizar tus guardados; lo que ves '
                    'puede no estar al día.',
                    style: textTheme.bodySmall,
                  ),
                ),
                TextButton(
                  onPressed: controller.refresh,
                  child: const Text('Reintentar'),
                ),
              ],
            ),
          ),
        if (_catalogFailed)
          Padding(
            padding: const EdgeInsets.fromLTRB(GraphiteSpacing.page,
                GraphiteSpacing.l, GraphiteSpacing.page, 0),
            child: Text('No se pudo cargar el catálogo; faltan imágenes.',
                style: textTheme.bodySmall),
          ),
        const SizedBox(height: GraphiteSpacing.l),
        FlowGrid(children: [
          GroupCard(
            key: const ValueKey('saved-all'),
            title: 'Todos los guardados',
            meta: _countLabel(snapshot.savedBuildIds.length),
            image: _cover(context, snapshot.savedBuildIds),
            onTap: () => _open(null),
          ),
          for (final collection in snapshot.collections)
            GroupCard(
              key: ValueKey('saved-collection-${collection.id}'),
              title: collection.name,
              meta: _countLabel(collection.buildIds.length),
              image: _cover(context, collection.buildIds),
              onTap: () => _open(collection.id),
            ),
        ]),
        if (snapshot.savedBuildIds.isEmpty)
          Padding(
            padding: const EdgeInsets.all(GraphiteSpacing.page),
            child: Text(
              'Guarda modelos desde su detalle con «Guardar». Desde ahí '
              'también puedes crear colecciones.',
              style: textTheme.bodyMedium
                  ?.copyWith(color: GraphiteColors.of(context).textSecondary),
            ),
          ),
      ],
    );
  }
}

String _countLabel(int count) => count == 1 ? '1 modelo' : '$count modelos';

class _UnavailableMessage extends StatelessWidget {
  const _UnavailableMessage();

  @override
  Widget build(BuildContext context) {
    return const StateMessage(
      icon: Icons.bookmark_border,
      message: 'Guardados todavía no está conectado',
      detail: 'La interfaz está lista, pero falta conectar el almacenamiento '
          'de tu cuenta. Por ahora no se guarda ningún modelo.',
    );
  }
}

class _DemoNotice extends StatelessWidget {
  const _DemoNotice();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
          GraphiteSpacing.page, GraphiteSpacing.l, GraphiteSpacing.page, 0),
      child: Row(
        children: [
          const StatusBadge(label: 'Demo'),
          const SizedBox(width: GraphiteSpacing.s),
          Expanded(
            child: Text(
              'Modo demostración: los guardados viven en memoria y no se '
              'guardan en tu cuenta.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

enum _ModelAction { removeFromCollection, unsave }

/// «Todos los guardados» ([collectionId] null) or one personal collection.
class SavedCollectionPage extends StatelessWidget {
  const SavedCollectionPage({
    super.key,
    required this.controller,
    required this.collectionId,
    required this.catalog,
    required this.navigation,
  });

  final SavedModelsController controller;
  final String? collectionId;
  final Map<String, CatalogBuild> catalog;
  final ModelNavigation navigation;

  SavedCollection? _collection() => controller.snapshot.collections
      .where((c) => c.id == collectionId)
      .firstOrNull;

  void _showError(BuildContext context, Object error) {
    final message = switch (error) {
      SavedModelsUnavailableException e => e.message,
      SavedModelsException e => e.message,
      _ => 'No se pudo completar la operación. Inténtalo de nuevo.',
    };
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<bool> _confirm(
    BuildContext context, {
    required String title,
    required String message,
    required String confirmLabel,
  }) async {
    final confirmed = await showGraphiteDialog<bool>(
      context,
      builder: (context) => GraphiteDialogFrame(
        title: title,
        description: message,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(confirmLabel),
          ),
        ],
        child: const SizedBox.shrink(),
      ),
    );
    return confirmed ?? false;
  }

  Future<void> _deleteCollection(
      BuildContext context, SavedCollection collection) async {
    final confirmed = await _confirm(
      context,
      title: 'Eliminar colección',
      message: 'Se eliminará «${collection.name}». Sus modelos seguirán en '
          'Todos los guardados.',
      confirmLabel: 'Eliminar',
    );
    if (!confirmed || !context.mounted) return;
    try {
      await controller.deleteCollection(collection.id);
      if (context.mounted) Navigator.of(context).pop();
    } catch (error) {
      if (context.mounted) _showError(context, error);
    }
  }

  Future<void> _modelOptions(BuildContext context, CatalogBuild build) async {
    final collection = _collection();
    final action = await showActionDialog<_ModelAction>(
      context,
      title: build.name,
      options: [
        if (collection != null)
          const ActionOption(
            value: _ModelAction.removeFromCollection,
            icon: Icons.playlist_remove,
            label: 'Quitar de esta colección',
            description: 'Seguirá en Todos los guardados',
          ),
        const ActionOption(
          value: _ModelAction.unsave,
          icon: Icons.bookmark_remove_outlined,
          label: 'Quitar de Guardados',
          description: 'También se quita de sus colecciones',
        ),
      ],
    );
    if (action == null || !context.mounted) return;
    try {
      switch (action) {
        case _ModelAction.removeFromCollection:
          await controller.setMembership(
            buildId: build.id,
            collectionId: collection!.id,
            member: false,
          );
        case _ModelAction.unsave:
          final memberships = controller.snapshot.collectionsOf(build.id);
          if (memberships.isNotEmpty) {
            final confirmed = await _confirm(
              context,
              title: 'Quitar de Guardados',
              message: memberships.length == 1
                  ? 'También se quitará de 1 colección.'
                  : 'También se quitará de ${memberships.length} '
                      'colecciones.',
              confirmLabel: 'Quitar',
            );
            if (!confirmed || !context.mounted) return;
          }
          await controller.unsave(build.id);
      }
    } catch (error) {
      if (context.mounted) _showError(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final collection = _collection();
        final isAll = collectionId == null;
        if (!isAll && collection == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Colección')),
            body: const StateMessage(
              icon: Icons.bookmarks_outlined,
              message: 'Esta colección ya no existe.',
            ),
          );
        }
        final title = isAll ? 'Todos los guardados' : collection!.name;
        final ids =
            isAll ? controller.snapshot.savedBuildIds : collection!.buildIds;
        final builds = ids.map((id) => catalog[id]).whereType<CatalogBuild>();
        return Scaffold(
          appBar: AppBar(
            title: Text(title),
            actions: [
              if (!isAll)
                IconButton(
                  tooltip: 'Eliminar colección',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => _deleteCollection(context, collection!),
                ),
            ],
          ),
          body: ids.isEmpty
              ? StateMessage(
                  icon: Icons.bookmark_border,
                  message: isAll
                      ? 'Aún no guardas modelos.'
                      : 'Esta colección está vacía.',
                )
              : ListView(
                  padding: const EdgeInsets.only(bottom: GraphiteSpacing.xxl),
                  children: [
                    PageHeading(title, subtitle: _countLabel(ids.length)),
                    FlowGrid(children: [
                      for (final build in builds)
                        Stack(
                          children: [
                            navigation.card(context, build),
                            Positioned(
                              top: 4,
                              right: 4,
                              child: IconButton(
                                tooltip: 'Opciones de ${build.name}',
                                icon: const Icon(Icons.more_horiz),
                                onPressed: () => _modelOptions(context, build),
                              ),
                            ),
                          ],
                        ),
                    ]),
                  ],
                ),
        );
      },
    );
  }
}
