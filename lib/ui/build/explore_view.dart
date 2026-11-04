import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/build_theme_repository.dart';
import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/ui/inventory/build_compatibility_page.dart'
    show catalogBuildCover;
import 'package:camera_test_app/ui/inventory/inventory_page.dart'
    show PartImageBuilder;
import 'package:camera_test_app/ui/legoModelDetail/lego_model_detail_page.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';
import 'package:camera_test_app/ui/saved/saved_models_controller.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
import 'package:camera_test_app/ui/widgets/graphite_widgets.dart';
import 'package:flutter/material.dart';

/// What every model grid in Construir needs to open a model's detail.
class ModelNavigation {
  const ModelNavigation({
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
  final SavedModelsController? savedModels;
  final PartImageBuilder? coverImageBuilder;
  final PartImageBuilder? partImageBuilder;

  /// The one detail of [build], with «Con tu inventario» coverage.
  Future<void> open(BuildContext context, CatalogBuild build) {
    return Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => LegoModelDetailPage(
        legoBuild: LegoBuild.fromCatalogBuild(build),
        catalogRepository: catalogRepository,
        inventoryRepository: inventoryRepository,
        authUserSource: authUserSource,
        savedModels: savedModels,
        coverImageBuilder: coverImageBuilder,
        partImageBuilder: partImageBuilder,
      ),
    ));
  }

  Widget cover(BuildContext context, String? path) =>
      (coverImageBuilder ?? catalogBuildCover)(context, path);

  Widget card(BuildContext context, CatalogBuild build) => BuildModelCard(
        key: ValueKey('model-${build.id}'),
        name: build.name,
        meta: '${build.totalPieces} piezas',
        image: cover(context, build.coverImagePath),
        onTap: () => open(context, build),
      );
}

/// «Explorar»: global search, the theme grid and every model.
class ExploreView extends StatefulWidget {
  const ExploreView({
    super.key,
    required this.catalogRepository,
    required this.inventoryRepository,
    required this.authUserSource,
    required this.themeRepository,
    this.savedModels,
    this.coverImageBuilder,
    this.partImageBuilder,
  });

  final CatalogRepository catalogRepository;
  final InventoryRepository inventoryRepository;
  final AuthUserSource authUserSource;
  final BuildThemeRepository themeRepository;
  final SavedModelsController? savedModels;
  final PartImageBuilder? coverImageBuilder;
  final PartImageBuilder? partImageBuilder;

  @override
  State<ExploreView> createState() => _ExploreViewState();
}

class _ExploreViewState extends State<ExploreView>
    with AutomaticKeepAliveClientMixin {
  bool _loading = true;
  bool _failed = false;
  List<CatalogBuild> _builds = const [];
  List<BuildTheme> _themes = const [];
  bool _themesFailed = false;
  String _query = '';
  int _request = 0;

  @override
  bool get wantKeepAlive => true;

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
    _load();
  }

  Future<void> _load() async {
    final request = ++_request;
    setState(() {
      _loading = _builds.isEmpty;
      _failed = false;
    });
    try {
      final builds = await widget.catalogRepository.listBuilds();
      List<BuildTheme> themes = const [];
      var themesFailed = false;
      try {
        themes = await widget.themeRepository.listThemes();
      } catch (_) {
        themesFailed = true;
      }
      if (!mounted || request != _request) return;
      setState(() {
        _builds = builds;
        _themes = themes;
        _themesFailed = themesFailed;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || request != _request) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  List<CatalogBuild> _buildsOf(BuildTheme theme) => [
        for (final id in theme.buildIds)
          if (_builds.where((b) => b.id == id).firstOrNull case final build?)
            build,
      ];

  void _openTheme(BuildTheme theme) {
    final builds = _buildsOf(theme);
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => ModelGridPage(
        title: theme.name,
        builds: builds,
        navigation: _navigation,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_failed) {
      return RefreshIndicator(
        onRefresh: _load,
        child: StateMessage(
          icon: Icons.cloud_off,
          message: 'No se pudo cargar el catálogo.',
          action:
              ElevatedButton(onPressed: _load, child: const Text('Reintentar')),
        ),
      );
    }

    final textTheme = Theme.of(context).textTheme;
    final query = _query.trim().toLowerCase();
    final results = query.isEmpty
        ? _builds
        : _builds.where((b) => b.name.toLowerCase().contains(query)).toList();
    // Only themes with real models are shown.
    final themes = [
      for (final theme in _themes)
        if (_buildsOf(theme).isNotEmpty) theme,
    ];

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(bottom: GraphiteSpacing.xxl),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(GraphiteSpacing.page,
                GraphiteSpacing.l, GraphiteSpacing.page, 0),
            child: TextField(
              key: const ValueKey('explore-search'),
              decoration: const InputDecoration(
                hintText: 'Buscar modelos',
                prefixIcon: Icon(Icons.search),
              ),
              textInputAction: TextInputAction.search,
              onChanged: (value) => setState(() => _query = value),
            ),
          ),
          if (query.isEmpty) ...[
            if (themes.isNotEmpty) ...[
              const SectionTitle('Temáticas'),
              const SizedBox(height: GraphiteSpacing.s),
              FlowGrid(children: [
                for (final theme in themes)
                  GroupCard(
                    key: ValueKey('theme-${theme.id}'),
                    title: theme.name,
                    meta: _countLabel(_buildsOf(theme).length),
                    image: _navigation.cover(
                        context, _buildsOf(theme).first.coverImagePath),
                    onTap: () => _openTheme(theme),
                  ),
              ]),
            ],
            if (_themesFailed)
              Padding(
                padding: const EdgeInsets.fromLTRB(GraphiteSpacing.page,
                    GraphiteSpacing.m, GraphiteSpacing.page, 0),
                child: Text('No se pudieron cargar las temáticas.',
                    style: textTheme.bodySmall),
              ),
            const SectionTitle('Todos los modelos'),
          ] else
            SectionTitle(results.isEmpty
                ? 'Sin resultados'
                : '${_countLabel(results.length)} para «${_query.trim()}»'),
          const SizedBox(height: GraphiteSpacing.s),
          if (_builds.isEmpty)
            Padding(
              padding: const EdgeInsets.all(GraphiteSpacing.page),
              child: Text('El catálogo no tiene modelos.',
                  style: textTheme.bodyMedium),
            )
          else
            FlowGrid(children: [
              for (final build in results) _navigation.card(context, build),
            ]),
        ],
      ),
    );
  }
}

String _countLabel(int count) => count == 1 ? '1 modelo' : '$count modelos';

/// A plain grid of models (a theme's).
class ModelGridPage extends StatelessWidget {
  const ModelGridPage({
    super.key,
    required this.title,
    required this.builds,
    required this.navigation,
  });

  final String title;
  final List<CatalogBuild> builds;
  final ModelNavigation navigation;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: builds.isEmpty
          ? const StateMessage(
              icon: Icons.category_outlined,
              message: 'Esta temática aún no tiene modelos.',
            )
          : ListView(
              padding: const EdgeInsets.only(bottom: GraphiteSpacing.xxl),
              children: [
                PageHeading(title, subtitle: _countLabel(builds.length)),
                FlowGrid(children: [
                  for (final build in builds) navigation.card(context, build),
                ]),
              ],
            ),
    );
  }
}
