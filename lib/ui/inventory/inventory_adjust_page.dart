import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/ui/inventory/inventory_adjust_controller.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart'
    show PartImageBuilder;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Manual inventory correction: pick a catalog part (the whole catalog is
/// listed with photos and filtered by number or name), choose
/// how many units to add or remove, review, and send it through
/// public.adjust_inventory. Pops with an [InventoryAdjustmentResult] once the
/// server confirms the change.
class InventoryAdjustPage extends StatefulWidget {
  const InventoryAdjustPage({
    super.key,
    required this.repository,
    required this.authUserSource,
    required this.partImageBuilder,
    this.initialPart,
    this.currentQuantities,
  });

  final InventoryRepository repository;
  final AuthUserSource authUserSource;
  final PartImageBuilder partImageBuilder;
  final CatalogPart? initialPart;

  /// The user's balances as last loaded, or null when they aren't known.
  final Map<String, int>? currentQuantities;

  @override
  State<InventoryAdjustPage> createState() => _InventoryAdjustPageState();
}

class _InventoryAdjustPageState extends State<InventoryAdjustPage> {
  late final InventoryAdjustController _controller;
  final _searchController = TextEditingController();
  final _amountController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _controller = InventoryAdjustController(
      repository: widget.repository,
      authUserSource: widget.authUserSource,
      initialPart: widget.initialPart,
      currentQuantities: widget.currentQuantities,
    )..start();
  }

  @override
  void dispose() {
    _controller.dispose();
    _searchController.dispose();
    _amountController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        // While the RPC is pending, leaving would make «Mi inventario»
        // re-read balances before the change lands. Blocks both the AppBar
        // back button and the system back gesture/button; the success path
        // closes the page itself with Navigator.pop once the RPC answers.
        return PopScope<InventoryAdjustmentResult>(
          canPop: !_controller.isSubmitting,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                const SnackBar(
                  content: Text('Espera a que termine el ajuste.'),
                ),
              );
          },
          child: Scaffold(
            appBar: AppBar(
              title: const Text('Ajustar inventario'),
            ),
            body: !_controller.isSignedIn
                ? _buildSignedOutView(context)
                : _controller.selectedPart == null
                    ? _buildSearch(context)
                    : _buildAdjustForm(context, _controller.selectedPart!),
          ),
        );
      },
    );
  }

  Widget _buildSignedOutView(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              '¡Para ajustar tu inventario, debes iniciar sesión!',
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

  // Search -----------------------------------------------------------------

  Widget _buildSearch(BuildContext context) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: TextField(
            controller: _searchController,
            decoration: InputDecoration(
              labelText: 'Buscar pieza',
              hintText: 'Número o nombre, por ejemplo 3001 o Brick',
              prefixIcon: const Icon(Icons.search),
              suffixIcon: _controller.query.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Borrar búsqueda',
                      icon: const Icon(Icons.clear),
                      onPressed: () {
                        _searchController.clear();
                        _controller.updateQuery('');
                      },
                    ),
              border: const OutlineInputBorder(),
            ),
            textInputAction: TextInputAction.search,
            onChanged: _controller.updateQuery,
          ),
        ),
        Expanded(child: _buildSearchResults(context)),
      ],
    );
  }

  Widget _buildSearchResults(BuildContext context) {
    switch (_controller.searchStatus) {
      case PartSearchStatus.idle:
      case PartSearchStatus.loading:
        return const Center(child: CircularProgressIndicator());
      case PartSearchStatus.error:
        return _buildHint(
          'No se pudo cargar el catálogo. Revisa tu conexión.',
          action: ElevatedButton(
            onPressed: _controller.retrySearch,
            child: const Text('Reintentar'),
          ),
        );
      case PartSearchStatus.ready:
        if (_controller.catalogIsEmpty) {
          return _buildHint('El catálogo no tiene piezas.');
        }
        final results = _controller.results;
        if (results.isEmpty) {
          return _buildHint(
            'Ninguna pieza del catálogo coincide con '
            '"${_controller.query.trim()}". Solo se pueden ajustar piezas '
            'que ya existen en el catálogo.',
          );
        }
        final truncated = _controller.catalogTruncated;
        return ListView.separated(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          itemCount: results.length + (truncated ? 1 : 0),
          separatorBuilder: (context, index) => const Divider(height: 1),
          itemBuilder: (context, index) {
            if (index == results.length) {
              return _buildHint('Se muestran las primeras '
                  '${InventoryRepository.catalogLimit} piezas del catálogo.');
            }
            final part = results[index];
            final held = _controller.heldQuantityOf(part.partNumber);
            return ListTile(
              key: ValueKey('catalog-part-${part.partNumber}'),
              leading: SizedBox(
                width: 48,
                height: 48,
                child: widget.partImageBuilder(context, part.imagePath),
              ),
              title: Text(part.name ?? 'Nombre no disponible'),
              subtitle: Text('Pieza ${part.partNumber}'),
              trailing: held == null ? null : Text('Tienes $held'),
              onTap: () => _selectPart(part),
            );
          },
        );
    }
  }

  Widget _buildHint(String message, {Widget? action}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              message,
              style: Theme.of(context).textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            if (action != null) ...[
              const SizedBox(height: 16),
              action,
            ],
          ],
        ),
      ),
    );
  }

  void _selectPart(CatalogPart part) {
    _amountController.clear();
    _controller.setAmountText('');
    _controller.selectPart(part);
  }

  // Adjustment form --------------------------------------------------------

  Widget _buildAdjustForm(BuildContext context, CatalogPart part) {
    final held = _controller.heldQuantityOfSelected;
    final submitting = _controller.isSubmitting;

    return ListView(
      padding: const EdgeInsets.all(16.0),
      children: [
        Card(
          child: ListTile(
            leading: SizedBox(
              width: 48,
              height: 48,
              child: widget.partImageBuilder(context, part.imagePath),
            ),
            title: Text(part.name ?? 'Nombre no disponible'),
            subtitle: Text(
              held == null
                  ? 'Pieza ${part.partNumber}'
                  : 'Pieza ${part.partNumber} · Tienes $held',
            ),
            trailing: TextButton(
              onPressed: submitting ? null : _controller.clearSelection,
              child: const Text('Cambiar'),
            ),
          ),
        ),
        const SizedBox(height: 16),
        SegmentedButton<AdjustDirection>(
          segments: const [
            ButtonSegment(
              value: AdjustDirection.add,
              icon: Icon(Icons.add),
              label: Text('Agregar'),
            ),
            ButtonSegment(
              value: AdjustDirection.remove,
              icon: Icon(Icons.remove),
              label: Text('Quitar'),
            ),
          ],
          selected: {_controller.direction},
          onSelectionChanged: submitting
              ? null
              : (selection) => _controller.setDirection(selection.first),
        ),
        const SizedBox(height: 16),
        TextField(
          controller: _amountController,
          enabled: !submitting,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          decoration: InputDecoration(
            labelText: 'Cantidad',
            border: const OutlineInputBorder(),
            errorText: _inputIssueMessage(held),
          ),
          onChanged: _controller.setAmountText,
        ),
        const SizedBox(height: 16),
        _buildPreview(context),
        if (_controller.submitFailure != null) ...[
          const SizedBox(height: 16),
          _buildNotice(
            context,
            _failureMessage(_controller.submitFailure!),
            isError: true,
          ),
        ],
        if (_controller.lastAttemptUncertain) ...[
          const SizedBox(height: 16),
          _buildNotice(
            context,
            'El último intento podría haberse aplicado. Revisa tu inventario '
            'antes de enviarlo de nuevo.',
            isError: false,
            action: TextButton(
              onPressed: submitting ? null : () => Navigator.of(context).pop(),
              child: const Text('Ver mi inventario'),
            ),
          ),
        ],
        const SizedBox(height: 24),
        ElevatedButton(
          onPressed: _controller.canSubmit ? _review : null,
          style: ElevatedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          child: submitting
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('Revisar cambio', style: TextStyle(fontSize: 16)),
        ),
      ],
    );
  }

  Widget _buildPreview(BuildContext context) {
    final change = _controller.quantityChange;
    if (change == null || _controller.inputIssue != null) {
      return const SizedBox.shrink();
    }
    final held = _controller.heldQuantityOfSelected;
    final projected = _controller.projectedQuantity;
    return Text(
      projected == null || held == null
          ? 'Cambio: ${formatQuantityChange(change)}'
          : 'Cambio: ${formatQuantityChange(change)} · '
              'Inventario: $held → $projected',
      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
    );
  }

  Widget _buildNotice(
    BuildContext context,
    String message, {
    required bool isError,
    Widget? action,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isError ? scheme.errorContainer : scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            message,
            style: TextStyle(
              color: isError
                  ? scheme.onErrorContainer
                  : scheme.onSecondaryContainer,
            ),
          ),
          if (action != null) action,
        ],
      ),
    );
  }

  String? _inputIssueMessage(int? held) {
    switch (_controller.inputIssue) {
      case null:
      case AdjustInputIssue.missingAmount:
        return null;
      case AdjustInputIssue.invalidAmount:
        return 'Ingresa un número entero mayor que cero.';
      case AdjustInputIssue.exceedsHeld:
        return held == 0
            ? 'No tienes unidades de esta pieza para quitar.'
            : 'Solo tienes $held unidades de esta pieza.';
    }
  }

  static String _failureMessage(InventoryAdjustmentFailure failure) {
    switch (failure) {
      case InventoryAdjustmentFailure.signedOut:
        return 'Tu sesión no está activa. Inicia sesión de nuevo para '
            'ajustar tu inventario.';
      case InventoryAdjustmentFailure.invalidQuantity:
        return 'La cantidad debe ser un número entero distinto de cero.';
      case InventoryAdjustmentFailure.unknownPart:
        return 'Esa pieza no existe en el catálogo. Solo puedes ajustar '
            'piezas registradas.';
      case InventoryAdjustmentFailure.insufficientStock:
        return 'No tienes suficientes unidades de esta pieza para quitar esa '
            'cantidad. Tu inventario no cambió.';
      case InventoryAdjustmentFailure.rejected:
        return 'No se pudo aplicar el cambio. Tu inventario no cambió; puedes '
            'intentarlo de nuevo.';
      case InventoryAdjustmentFailure.uncertain:
        return 'No pudimos confirmar el cambio por un problema de conexión.';
    }
  }

  Future<void> _review() async {
    final part = _controller.selectedPart;
    final change = _controller.quantityChange;
    if (part == null || change == null) return;
    final held = _controller.heldQuantityOfSelected;
    final projected = _controller.projectedQuantity;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Confirmar cambio'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Pieza ${part.partNumber} · '
              '${part.name ?? 'Nombre no disponible'}',
            ),
            const SizedBox(height: 8),
            Text(
              change > 0
                  ? 'Agregar ${change.abs()} (${formatQuantityChange(change)})'
                  : 'Quitar ${change.abs()} (${formatQuantityChange(change)})',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            if (held != null && projected != null) ...[
              const SizedBox(height: 8),
              Text('Inventario: $held → $projected'),
            ],
            if (_controller.lastAttemptUncertain) ...[
              const SizedBox(height: 8),
              const Text(
                'El intento anterior podría haberse aplicado. Si confirmas, '
                'se enviará un cambio nuevo.',
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Confirmar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    final result = await _controller.submit();
    if (result != null && mounted) {
      Navigator.of(context).pop(result);
    }
  }
}

/// "+3" / "−2", with a real minus sign.
String formatQuantityChange(int change) =>
    change > 0 ? '+$change' : '−${change.abs()}';

/// Opens the adjustment screen on [context]'s navigator and, once the server
/// confirmed a change, shows the usual confirmation. Shared by «Mi
/// inventario» and the part detail; callers re-read their own data after.
Future<InventoryAdjustmentResult?> openInventoryAdjustment(
  BuildContext context, {
  required InventoryRepository repository,
  required AuthUserSource authUserSource,
  required PartImageBuilder partImageBuilder,
  CatalogPart? initialPart,
  Map<String, int>? currentQuantities,
}) async {
  final result = await Navigator.of(context).push<InventoryAdjustmentResult>(
    MaterialPageRoute(
      builder: (context) => InventoryAdjustPage(
        repository: repository,
        authUserSource: authUserSource,
        partImageBuilder: partImageBuilder,
        initialPart: initialPart,
        currentQuantities: currentQuantities,
      ),
    ),
  );
  if (result != null && context.mounted) {
    final change = formatQuantityChange(result.quantityChange);
    final newQuantity = result.newQuantity;
    // Replace any leftover notice (e.g. "Espera a que termine el ajuste.")
    // instead of queueing the confirmation behind it.
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            newQuantity == null
                ? 'Inventario actualizado: pieza ${result.part.partNumber} '
                    '($change).'
                : 'Inventario actualizado: pieza ${result.part.partNumber} '
                    '($change), ahora tienes $newQuantity.',
          ),
        ),
      );
  }
  return result;
}
