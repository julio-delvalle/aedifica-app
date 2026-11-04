import 'dart:async';

import 'package:camera_test_app/config/app_config.dart';
import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/data/saved_models_repository.dart';
import 'package:camera_test_app/ui/inventory/build_compatibility_controller.dart';
import 'package:camera_test_app/ui/inventory/build_compatibility_page.dart'
    show catalogBuildCover;
import 'package:camera_test_app/ui/inventory/inventory_page.dart'
    show PartImageBuilder, catalogPartImage;
import 'package:camera_test_app/ui/models/lego_build_model.dart';
import 'package:camera_test_app/ui/saved/save_to_collection_dialog.dart';
import 'package:camera_test_app/ui/saved/saved_models_controller.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
import 'package:camera_test_app/ui/widgets/coverage_indicator.dart';
import 'package:camera_test_app/ui/widgets/graphite_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_cached_pdfview/flutter_cached_pdfview.dart';

enum _Load { idle, loading, ready, error }

/// A model's detail: image, name, description, piece count, every part it
/// needs and how the pieces at hand cover it, plus «Ver instrucciones» and
/// «Guardar».
///
/// The coverage source is explicit: with [photoPieces] it is «Con las
/// piezas de esta foto» (a quick scan: the inventory is not read); without
/// it, «Con tu inventario» (the signed-in user's saved balances).
class LegoModelDetailPage extends StatefulWidget {
  const LegoModelDetailPage({
    super.key,
    required this.legoBuild,
    this.photoPieces,
    this.catalogRepository,
    this.inventoryRepository,
    this.authUserSource,
    this.savedModels,
    this.coverImageBuilder,
    this.partImageBuilder,
  });

  final LegoBuild legoBuild;

  /// Pieces of a quick-scan photo, keyed by part_number.
  final Map<String, int>? photoPieces;

  /// Injected in tests; default to the Supabase-backed implementations and
  /// to the app's SavedModelsScope.
  final CatalogRepository? catalogRepository;
  final InventoryRepository? inventoryRepository;
  final AuthUserSource? authUserSource;
  final SavedModelsController? savedModels;
  final PartImageBuilder? coverImageBuilder;
  final PartImageBuilder? partImageBuilder;

  @override
  State<LegoModelDetailPage> createState() => _LegoModelDetailPageState();
}

class _LegoModelDetailPageState extends State<LegoModelDetailPage> {
  late final CatalogRepository _catalogRepository;
  InventoryRepository? _inventoryRepository;
  AuthUserSource? _authUserSource;
  StreamSubscription<String?>? _authSubscription;

  _Load _buildLoad = _Load.loading;
  CatalogBuild? _build;
  int _buildRequest = 0;

  // Inventory, only without photoPieces.
  String? _userId;
  _Load _inventoryLoad = _Load.idle;
  Map<String, int>? _stock;
  int _inventoryRequest = 0;

  bool _saving = false;

  bool get _fromPhoto => widget.photoPieces != null;

  @override
  void initState() {
    super.initState();
    _catalogRepository = widget.catalogRepository ?? CatalogRepository();
    _loadBuild();
    if (!_fromPhoto) {
      _inventoryRepository =
          widget.inventoryRepository ?? InventoryRepository();
      _authUserSource = widget.authUserSource ?? AuthUserSource();
      _userId = _authUserSource!.currentUserId;
      _authSubscription = _authUserSource!.userIdChanges.listen((userId) {
        if (userId == _userId) return;
        _userId = userId;
        _loadInventory();
      });
      _loadInventory();
    }
  }

  @override
  void dispose() {
    _authSubscription?.cancel();
    super.dispose();
  }

  Future<void> _loadBuild() async {
    final request = ++_buildRequest;
    setState(() => _buildLoad = _Load.loading);
    try {
      final build = await _catalogRepository.getBuildById(widget.legoBuild.id);
      if (!mounted || request != _buildRequest) return;
      setState(() {
        _build = build;
        _buildLoad = _Load.ready;
      });
    } catch (_) {
      if (!mounted || request != _buildRequest) return;
      setState(() => _buildLoad = _Load.error);
    }
  }

  Future<void> _loadInventory() async {
    final userId = _userId;
    final request = ++_inventoryRequest;
    if (userId == null) {
      setState(() {
        _stock = null;
        _inventoryLoad = _Load.idle;
      });
      return;
    }
    setState(() {
      _stock = null;
      _inventoryLoad = _Load.loading;
    });
    try {
      final items = await _inventoryRepository!.listInventory(userId);
      if (!mounted || request != _inventoryRequest || userId != _userId) {
        return;
      }
      setState(() {
        _stock = {for (final item in items) item.partNumber: item.quantity};
        _inventoryLoad = _Load.ready;
      });
    } catch (_) {
      if (!mounted || request != _inventoryRequest || userId != _userId) {
        return;
      }
      setState(() => _inventoryLoad = _Load.error);
    }
  }

  Future<void> _refresh() async {
    await Future.wait([
      _loadBuild(),
      if (!_fromPhoto) _loadInventory(),
    ]);
  }

  /// The pieces coverage is evaluated with, or null when there are none to
  /// compare against (no session, still loading or failed).
  Map<String, int>? get _available => _fromPhoto ? widget.photoPieces : _stock;

  Future<void> _openBuildUrl() async {
    final manualPath = widget.legoBuild.manualPath;
    if (manualPath == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No hay instrucciones disponibles')),
      );
      return;
    }
    final pdfUrl = AppConfig.catalogAssetUrl(manualPath);
    final background = GraphiteColors.of(context).imageBackground;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => Scaffold(
          appBar: AppBar(title: const Text('Instrucciones')),
          body: PDF(
            enableSwipe: true,
            swipeHorizontal: true,
            autoSpacing: false,
            pageFling: true,
            fitPolicy: FitPolicy.BOTH,
            backgroundColor: background,
            onError: (error) {
              debugPrint('Error loading PDF: $error');
            },
            onPageError: (page, error) {
              debugPrint('Error loading page $page: $error');
            },
          ).cachedFromUrl(pdfUrl),
        ),
      ),
    );
  }

  SavedModelsController? get _savedModels =>
      widget.savedModels ?? SavedModelsScope.maybeOf(context);

  void _showMessage(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _onSavePressed() async {
    final controller = _savedModels;
    if (controller == null) {
      _showMessage(const SavedModelsUnavailableException().message);
      return;
    }
    if (!controller.isSignedIn) {
      _showMessage('Inicia sesión para guardar modelos.');
      Navigator.of(context, rootNavigator: true).pushNamed('/login');
      return;
    }
    final buildId = widget.legoBuild.id;
    if (controller.isSaved(buildId)) {
      await showSaveToCollectionDialog(context,
          controller: controller, buildId: buildId);
      return;
    }
    if (_saving) return;
    final session = controller.sessionEpoch;
    setState(() => _saving = true);
    try {
      await controller.save(buildId);
    } on SavedModelsUnavailableException catch (error) {
      if (mounted) _showMessage(error.message);
      return;
    } on SavedModelsException catch (error) {
      if (mounted) _showMessage(error.message);
      return;
    } catch (_) {
      if (mounted) {
        _showMessage('No se pudo guardar el modelo. Inténtalo de nuevo.');
      }
      return;
    } finally {
      if (mounted) setState(() => _saving = false);
    }
    // Saved for real, in this same session: the optional organisation
    // opens right away.
    if (!mounted || controller.sessionEpoch != session) return;
    await showSaveToCollectionDialog(context,
        controller: controller, buildId: buildId);
  }

  @override
  Widget build(BuildContext context) {
    final controller = _savedModels;
    final textTheme = Theme.of(context).textTheme;
    final coverBuilder = widget.coverImageBuilder ?? catalogBuildCover;
    return Scaffold(
      appBar: AppBar(title: const Text('Detalle')),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(GraphiteSpacing.page,
              GraphiteSpacing.l, GraphiteSpacing.page, GraphiteSpacing.xl),
          children: [
            AspectRatio(
              aspectRatio: 4 / 3,
              child: ImageTile(
                radius: GraphiteRadius.card,
                padding: const EdgeInsets.all(GraphiteSpacing.l),
                child: coverBuilder(context, widget.legoBuild.coverImagePath),
              ),
            ),
            const SizedBox(height: GraphiteSpacing.l),
            Semantics(
              header: true,
              child:
                  Text(widget.legoBuild.name, style: textTheme.headlineMedium),
            ),
            const SizedBox(height: GraphiteSpacing.xs),
            Text('${widget.legoBuild.numPieces} piezas',
                style: textTheme.bodySmall),
            const SizedBox(height: GraphiteSpacing.l),
            Text('Descripción', style: textTheme.titleLarge),
            const SizedBox(height: GraphiteSpacing.xs),
            Text(
              widget.legoBuild.description.isEmpty
                  ? 'Aún no hay descripción del modelo'
                  : widget.legoBuild.description,
              style: textTheme.bodyMedium
                  ?.copyWith(color: GraphiteColors.of(context).textSecondary),
            ),
            const SizedBox(height: GraphiteSpacing.xl),
            _buildCoverage(context),
            const SizedBox(height: GraphiteSpacing.xl),
            Text('Piezas necesarias', style: textTheme.titleLarge),
            const SizedBox(height: GraphiteSpacing.xs),
            ..._buildParts(context),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(GraphiteSpacing.page,
              GraphiteSpacing.s, GraphiteSpacing.page, GraphiteSpacing.m),
          child: Row(
            children: [
              Expanded(
                child: controller == null
                    ? _saveButton(saved: false)
                    : ListenableBuilder(
                        listenable: controller,
                        builder: (context, _) => _saveButton(
                          saved: controller.isSaved(widget.legoBuild.id),
                        ),
                      ),
              ),
              const SizedBox(width: GraphiteSpacing.m),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _openBuildUrl,
                  icon: const Icon(Icons.menu_book_outlined),
                  label: const Text('Ver instrucciones'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _saveButton({required bool saved}) {
    return OutlinedButton.icon(
      key: const ValueKey('save-model'),
      onPressed: _saving ? null : _onSavePressed,
      icon: _saving
          ? const SizedBox.square(
              dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
          : Icon(saved ? Icons.bookmark : Icons.bookmark_border),
      label: Text(saved ? 'Guardado' : 'Guardar'),
    );
  }

  Widget _buildCoverage(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final g = GraphiteColors.of(context);
    final title =
        _fromPhoto ? 'Con las piezas de esta foto' : 'Con tu inventario';

    Widget body;
    if (_buildLoad == _Load.loading) {
      body = const LinearProgressIndicator();
    } else if (_buildLoad == _Load.error) {
      body = Text('No se pudo cargar la información de piezas.',
          style: textTheme.bodyMedium);
    } else if (_build == null) {
      body = Text('Este modelo ya no está en el catálogo.',
          style: textTheme.bodyMedium);
    } else if (!_fromPhoto && _userId == null) {
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Inicia sesión para comparar este modelo con tu inventario.',
              style: textTheme.bodyMedium),
          const SizedBox(height: GraphiteSpacing.s),
          OutlinedButton(
            onPressed: () =>
                Navigator.of(context, rootNavigator: true).pushNamed('/login'),
            child: const Text('Iniciar sesión'),
          ),
        ],
      );
    } else if (!_fromPhoto && _inventoryLoad == _Load.loading) {
      body = const LinearProgressIndicator();
    } else if (!_fromPhoto && _inventoryLoad == _Load.error) {
      body = Row(
        children: [
          Expanded(
            child: Text('No se pudo leer tu inventario.',
                style: textTheme.bodyMedium),
          ),
          TextButton(
              onPressed: _loadInventory, child: const Text('Reintentar')),
        ],
      );
    } else {
      final evaluation = BuildEvaluation.of(_build!, _available ?? const {});
      body = CoverageIndicator(result: evaluation.result, compact: false);
    }

    return Card(
      key: const ValueKey('detail-coverage'),
      child: Padding(
        padding: const EdgeInsets.all(GraphiteSpacing.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: textTheme.titleMedium),
            if (_fromPhoto)
              Text(
                  'Solo cuenta las piezas detectadas; tu inventario no cambia.',
                  style: textTheme.bodySmall)
            else
              Text('Cobertura de las piezas que pide el modelo.',
                  style: textTheme.bodySmall?.copyWith(color: g.textSecondary)),
            const SizedBox(height: GraphiteSpacing.m),
            body,
          ],
        ),
      ),
    );
  }

  List<Widget> _buildParts(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final imageBuilder = widget.partImageBuilder ?? catalogPartImage;
    final build = _build;
    if (_buildLoad == _Load.loading) {
      return const [
        Padding(
          padding: EdgeInsets.all(GraphiteSpacing.l),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (_buildLoad == _Load.error) {
      return [
        Text('No se pudo cargar la lista de piezas.',
            style: textTheme.bodyMedium),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton(
              onPressed: _loadBuild, child: const Text('Reintentar')),
        ),
      ];
    }
    if (build == null || build.requirements.isEmpty) {
      return [
        Text('No hay información de piezas disponible',
            style: textTheme.bodyMedium),
      ];
    }

    final available = _available;
    final evaluation = BuildEvaluation.of(build, available ?? const {});
    final availableLabel = _fromPhoto ? 'En la foto' : 'Tienes';

    // The engine rejected the data: still list what the catalog says.
    if (evaluation.category == BuildCategory.notEvaluable) {
      return [
        for (final requirement in build.requirements)
          RequiredPartTile(
            key: ValueKey('required-${requirement.partNumber}'),
            name: partDisplayName(requirement.name, requirement.partNumber),
            partNumber: requirement.partNumber,
            image: imageBuilder(context, requirement.imagePath),
            required: requirement.quantityRequired,
          ),
      ];
    }

    return [
      for (final line in evaluation.parts)
        RequiredPartTile(
          key: ValueKey('required-${line.partNumber}'),
          name: partDisplayName(line.name, line.partNumber),
          partNumber: line.partNumber,
          image: imageBuilder(context, line.imagePath),
          required: line.required,
          // The real units held, even beyond what the model needs.
          available:
              available == null ? null : (available[line.partNumber] ?? 0),
          missing: available == null ? null : line.missing,
          availableLabel: availableLabel,
        ),
    ];
  }
}
