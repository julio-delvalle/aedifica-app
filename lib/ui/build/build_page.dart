import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/build_theme_repository.dart';
import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/ui/bottom_navbar.dart';
import 'package:camera_test_app/ui/build/explore_view.dart';
import 'package:camera_test_app/ui/build/saved_view.dart';
import 'package:camera_test_app/ui/inventory/build_compatibility_controller.dart';
import 'package:camera_test_app/ui/inventory/build_compatibility_page.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart'
    show PartImageBuilder;
import 'package:camera_test_app/ui/saved/saved_models_controller.dart';
import 'package:camera_test_app/ui/widgets/graphite_widgets.dart';
import 'package:flutter/material.dart';

/// «Construir»: Explorar · Con mis piezas · Guardados.
class BuildPage extends StatefulWidget {
  const BuildPage({
    super.key,
    this.catalogRepository,
    this.inventoryRepository,
    this.authUserSource,
    this.themeRepository,
    this.savedModels,
    this.coverImageBuilder,
    this.partImageBuilder,
    this.initialSection = BuildSection.explore,
  });

  /// Injected in tests; default to the Supabase-backed implementations, the
  /// provisional themes and the app's SavedModelsScope.
  final CatalogRepository? catalogRepository;
  final InventoryRepository? inventoryRepository;
  final AuthUserSource? authUserSource;
  final BuildThemeRepository? themeRepository;
  final SavedModelsController? savedModels;
  final PartImageBuilder? coverImageBuilder;
  final PartImageBuilder? partImageBuilder;
  final BuildSection initialSection;

  @override
  State<BuildPage> createState() => _BuildPageState();
}

class _BuildPageState extends State<BuildPage>
    with SingleTickerProviderStateMixin {
  late final CatalogRepository _catalogRepository;
  late final InventoryRepository _inventoryRepository;
  late final AuthUserSource _authUserSource;
  late final BuildThemeRepository _themeRepository;
  late final BuildCompatibilityController _compatibility;
  late final TabController _tabs;
  AppShellScope? _shell;

  @override
  void initState() {
    super.initState();
    _catalogRepository = widget.catalogRepository ?? CatalogRepository();
    _inventoryRepository = widget.inventoryRepository ?? InventoryRepository();
    _authUserSource = widget.authUserSource ?? AuthUserSource();
    _themeRepository = widget.themeRepository ??
        ProvisionalBuildThemeRepository(catalog: _catalogRepository);
    // Started the first time «Con mis piezas» shows: the inventory is not
    // read just because Construir opened.
    _compatibility = BuildCompatibilityController(
      catalogRepository: _catalogRepository,
      inventoryRepository: _inventoryRepository,
      authUserSource: _authUserSource,
    );
    _tabs = TabController(
      length: BuildSection.values.length,
      vsync: this,
      initialIndex: widget.initialSection.index,
    )..addListener(_onTabIndexChanged);
    if (widget.initialSection == BuildSection.withMyPieces) {
      _showCompatibility();
    }
  }

  bool _compatibilityStarted = false;

  /// Starts «Con mis piezas» the first time; afterwards re-reads it.
  void _showCompatibility() {
    if (_compatibilityStarted) {
      _compatibility.refresh();
    } else {
      _compatibilityStarted = true;
      _compatibility.start();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final shell = AppShellScope.maybeOf(context);
    if (shell != _shell) {
      _shell?.buildSection.removeListener(_onSectionRequested);
      _shell?.selectedTab.removeListener(_onAppTabChanged);
      _shell = shell;
      _shell?.buildSection.addListener(_onSectionRequested);
      _shell?.selectedTab.addListener(_onAppTabChanged);
      if (shell != null && _tabs.index != shell.buildSection.value.index) {
        _tabs.index = shell.buildSection.value.index;
      }
    }
  }

  /// Another tab asked for a section (e.g. Inicio's «Ver más»).
  void _onSectionRequested() {
    final index = _shell!.buildSection.value.index;
    if (_tabs.index != index) _tabs.animateTo(index);
  }

  void _onTabIndexChanged() {
    if (_tabs.indexIsChanging) return;
    final section = BuildSection.values[_tabs.index];
    _shell?.buildSection.value = section;
    if (section == BuildSection.withMyPieces) _showCompatibility();
  }

  /// Back on Construir: the inventory may have changed in another tab.
  void _onAppTabChanged() {
    if (_shell?.selectedTab.value == AppTab.build &&
        _tabs.index == BuildSection.withMyPieces.index) {
      _showCompatibility();
    }
  }

  @override
  void dispose() {
    _shell?.buildSection.removeListener(_onSectionRequested);
    _shell?.selectedTab.removeListener(_onAppTabChanged);
    _tabs.dispose();
    _compatibility.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const BrandAppBar(),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const PageHeading('Construir'),
          TabBar(
            controller: _tabs,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            tabs: const [
              Tab(text: 'Explorar'),
              Tab(text: 'Con mis piezas'),
              Tab(text: 'Guardados'),
            ],
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                ExploreView(
                  catalogRepository: _catalogRepository,
                  inventoryRepository: _inventoryRepository,
                  authUserSource: _authUserSource,
                  themeRepository: _themeRepository,
                  savedModels: widget.savedModels,
                  coverImageBuilder: widget.coverImageBuilder,
                  partImageBuilder: widget.partImageBuilder,
                ),
                BuildCompatibilityView(
                  controller: _compatibility,
                  catalogRepository: _catalogRepository,
                  inventoryRepository: _inventoryRepository,
                  authUserSource: _authUserSource,
                  partImageBuilder: widget.partImageBuilder,
                  coverImageBuilder: widget.coverImageBuilder,
                  onReturn: _compatibility.refresh,
                ),
                SavedView(
                  catalogRepository: _catalogRepository,
                  inventoryRepository: _inventoryRepository,
                  authUserSource: _authUserSource,
                  savedModels: widget.savedModels,
                  coverImageBuilder: widget.coverImageBuilder,
                  partImageBuilder: widget.partImageBuilder,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
