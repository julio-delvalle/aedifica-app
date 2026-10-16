import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/ui/inventory/inventory_adjust_page.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart'
    show PartImageBuilder;
import 'package:camera_test_app/ui/inventory/part_detail_controller.dart';
import 'package:flutter/material.dart';

/// One part of «Mi inventario»: its server balance, its movement history and
/// the undo of its latest addition (public.reverse_inventory_transaction).
class PartDetailPage extends StatefulWidget {
  const PartDetailPage({
    super.key,
    required this.item,
    required this.repository,
    required this.authUserSource,
    required this.partImageBuilder,
  });

  /// The row this was opened from (name and image; the quantity shown is
  /// always re-read from the server).
  final InventoryItem item;
  final InventoryRepository repository;
  final AuthUserSource authUserSource;
  final PartImageBuilder partImageBuilder;

  @override
  State<PartDetailPage> createState() => _PartDetailPageState();
}

class _PartDetailPageState extends State<PartDetailPage> {
  late final PartDetailController _controller;

  @override
  void initState() {
    super.initState();
    _controller = PartDetailController(
      repository: widget.repository,
      authUserSource: widget.authUserSource,
      item: widget.item,
    );
    _controller.start();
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
            !_controller.isBusy &&
            _controller.status != PartDetailStatus.loading &&
            _controller.status != PartDetailStatus.discarded &&
            !_controller.isRefreshing;
        // An undo in flight: leaving (or adjusting) waits for it.
        return PopScope<Object?>(
          canPop: !_controller.isBusy,
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) return;
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                const SnackBar(
                  content: Text('Espera a que termine la operación.'),
                ),
              );
          },
          child: Scaffold(
            appBar: AppBar(
              title: Text('Pieza ${_controller.partNumber}'),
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
          ),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context) {
    switch (_controller.status) {
      case PartDetailStatus.signedOut:
        return _message(
          '¡Para ver el historial de tus piezas, debes iniciar sesión!',
          action: ElevatedButton(
            onPressed: () =>
                Navigator.of(context, rootNavigator: true).pushNamed('/login'),
            child: const Text('Iniciar sesión'),
          ),
        );
      case PartDetailStatus.discarded:
        return _message(
          'La sesión cambió, así que se ocultaron los datos de esta pieza. '
          'Vuelve a abrirla desde «Mi inventario».',
        );
      case PartDetailStatus.loading:
        return const Center(child: CircularProgressIndicator());
      case PartDetailStatus.error:
        return _message(
          'No se pudo cargar esta pieza.',
          action: ElevatedButton(
            onPressed: _controller.refresh,
            child: const Text('Reintentar'),
          ),
        );
      case PartDetailStatus.ready:
        return RefreshIndicator(
          onRefresh: _controller.refresh,
          // No pull-to-refresh while an undo is in flight (its own re-read
          // follows it).
          notificationPredicate: (notification) =>
              !_controller.isBusy && notification.depth == 0,
          child: _buildDetail(context),
        );
    }
  }

  Widget _buildDetail(BuildContext context) {
    final quantity = _controller.quantity ?? 0;
    final movements = _controller.movements;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      children: [
        Row(
          children: [
            SizedBox(
              width: 64,
              height: 64,
              child: widget.partImageBuilder(context, _controller.imagePath),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _controller.name ?? 'Nombre no disponible',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text('Pieza ${_controller.partNumber}'),
                  const SizedBox(height: 4),
                  Text(
                    quantity > 0 ? 'Existencias: $quantity' : 'Sin existencias',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        if (_controller.refreshFailed)
          _notice(
            'No se pudo actualizar. Lo que ves puede no estar al día; '
            'desliza hacia abajo o toca «Actualizar».',
            isError: true,
          ),
        ..._buildReversalNotices(context),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          icon: const Icon(Icons.edit),
          label: const Text('Ajustar cantidad'),
          onPressed: _controller.isBusy ? null : _openAdjust,
        ),
        const SizedBox(height: 12),
        _buildUndoCard(context, quantity),
        const SizedBox(height: 16),
        Text('Historial', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        if (movements.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 8),
            child: Text(
              'Sin movimientos registrados para esta pieza.',
              style: TextStyle(color: Colors.grey),
            ),
          )
        else ...[
          for (final movement in movements)
            _MovementTile(
              key: ValueKey('movement-${movement.id}'),
              movement: movement,
              // The controller's server-side candidate (never derived from
              // the visible page). Not shown while another undo is pending,
              // so no other movement is suggested meanwhile.
              isLatestAddition: _controller.pendingTarget == null &&
                  movement.id == _controller.latestAddition?.id,
              isPendingTarget:
                  movement.id == _controller.pendingTarget?.transactionId,
            ),
          _buildHistoryFooter(),
        ],
      ],
    );
  }

  Widget _buildHistoryFooter() {
    if (_controller.isLoadingMore) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }
    if (_controller.hasMore) {
      return Column(
        children: [
          if (_controller.loadMoreFailed)
            const Text(
              'No se pudieron cargar más movimientos.',
              style: TextStyle(color: Colors.grey),
            ),
          TextButton(
            onPressed: _controller.isBusy ? null : _controller.loadMore,
            child: const Text('Cargar más'),
          ),
        ],
      );
    }
    return const Padding(
      padding: EdgeInsets.all(12),
      child: Text(
        'No hay más movimientos.',
        textAlign: TextAlign.center,
        style: TextStyle(color: Colors.grey),
      ),
    );
  }

  Widget _buildUndoCard(BuildContext context, int quantity) {
    if (_controller.isReversing) {
      return const Row(
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 8),
          Text('Deshaciendo la incorporación…'),
        ],
      );
    }
    const explanation = Padding(
      padding: EdgeInsets.only(top: 4),
      child: Text(
        'Puedes deshacer incorporaciones positivas. Las salidas de '
        'inventario se corrigen desde Ajustar cantidad.',
        style: TextStyle(color: Colors.grey),
      ),
    );

    // While an undo is unsettled, the card keeps describing that same
    // movement (retried from the notice above); no other one is suggested.
    final pending = _controller.pendingTarget;
    if (pending != null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Deshacer pendiente de confirmar: '
                '${formatQuantityChange(pending.quantity)} · '
                '${sourceLabel(pending.source)} · '
                '${formatMovementDate(pending.createdAt)}',
              ),
              const Padding(
                padding: EdgeInsets.only(top: 4),
                child: Text(
                  'Comprueba el estado o reintenta esta misma incorporación '
                  'antes de deshacer otra.',
                  style: TextStyle(color: Colors.grey),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // The candidate comes from the server-side query, so it is described
    // here even when its row is not in the loaded history pages.
    final latest = _controller.latestAddition;
    if (latest == null) {
      return const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'No hay incorporaciones que se puedan deshacer.',
            style: TextStyle(color: Colors.grey),
          ),
          explanation,
        ],
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Última incorporación sin deshacer: '
              '${formatQuantityChange(latest.quantityChange)} · '
              '${sourceLabel(latest.source)} · '
              '${formatMovementDate(latest.createdAt)}',
            ),
            explanation,
            if (quantity < latest.quantityChange)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  'Ahora tienes $quantity: puede que no alcance para '
                  'deshacerla completa. El servidor lo confirmará.',
                  style: const TextStyle(color: Colors.grey),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                icon: const Icon(Icons.undo),
                label: const Text('Deshacer incorporación'),
                onPressed: _controller.canUndoLatest
                    ? () => _confirmUndo(ReversalTarget.of(latest))
                    : null,
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _buildReversalNotices(BuildContext context) {
    final reversal = _controller.reversal;
    final reversed = _controller.reversedTarget;
    final failure = _controller.reversalFailure;
    final pending = _controller.pendingTarget;
    return [
      // The balance in these notices is what the server reported at that
      // moment, not the current one (shown in the header from the last
      // read).
      if (reversal != null && reversed != null)
        _notice(
          reversal.alreadyReversed
              ? 'Esa incorporación ya estaba deshecha; no se descontó nada '
                  'más. Saldo informado en ese momento: '
                  '${reversal.currentQuantity}.'
              : 'Se descontaron ${reversed.quantity} unidades (incorporación '
                  'del ${formatMovementDate(reversed.createdAt)}). Saldo '
                  'informado al deshacer: ${reversal.currentQuantity}. La '
                  'incorporación y su reversión quedan en el historial.',
        ),
      if (_controller.resolvedByRead)
        _notice('La incorporación ya está deshecha.'),
      if (failure != null) ...[
        _notice(_failureMessage(failure), isError: true),
        if (pending != null)
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: _controller.isBusy ? null : _controller.refresh,
                child: const Text('Comprobar estado'),
              ),
              TextButton(
                onPressed:
                    _controller.isBusy ? null : () => _confirmUndo(pending),
                child: const Text('Reintentar'),
              ),
            ],
          ),
      ],
    ];
  }

  static String _failureMessage(ReversalFailure failure) {
    switch (failure) {
      case ReversalFailure.signedOut:
        return 'Tu sesión no está activa. Inicia sesión de nuevo.';
      case ReversalFailure.notFound:
        return 'No se encontró ese movimiento. No se descontó nada.';
      case ReversalFailure.notReversible:
        return 'Ese movimiento no se puede deshacer. No se descontó nada.';
      case ReversalFailure.newerAddition:
        return 'Hay una incorporación más reciente de esta pieza: deshazla '
            'primero. No se descontó nada.';
      case ReversalFailure.insufficientStock:
        return 'No tienes suficientes unidades para deshacer esa '
            'incorporación completa. No se descontó nada.';
      case ReversalFailure.rejected:
        return 'No se pudo deshacer la incorporación y no se descontó nada. '
            'Puedes intentarlo de nuevo.';
      case ReversalFailure.uncertain:
        return 'No pudimos confirmar si la incorporación se deshizo: es '
            'posible que ya se haya aplicado. Comprueba el estado o '
            'reintenta; se reintentará la misma incorporación.';
    }
  }

  Future<void> _confirmUndo(ReversalTarget target) async {
    // The confirmation belongs to the session it was opened in.
    final generation = _controller.sessionGeneration;
    final retry = _controller.pendingTarget != null;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Deshacer incorporación'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Pieza ${_controller.partNumber}'
              '${_controller.name == null ? '' : ' · ${_controller.name}'}',
            ),
            const SizedBox(height: 8),
            Text(
              'Se descontarán ${target.quantity} unidades de tu inventario '
              '(incorporación ${sourceLabel(target.source).toLowerCase()} '
              'del ${formatMovementDate(target.createdAt)}).',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 8),
            const Text(
              'La incorporación original y su reversión quedarán en el '
              'historial.',
            ),
            if (retry) ...[
              const SizedBox(height: 8),
              const Text(
                'Se reintentará exactamente la misma incorporación.',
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
            child: const Text('Deshacer'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    // Refused by the controller if the session changed while it was open.
    await _controller.reverse(target, sessionGeneration: generation);
  }

  /// The M2.3 adjustment screen for this part; balance and history are
  /// re-read on return, unless the session changed meanwhile.
  Future<void> _openAdjust() async {
    final generation = _controller.sessionGeneration;
    final result = await openInventoryAdjustment(
      context,
      repository: widget.repository,
      authUserSource: widget.authUserSource,
      partImageBuilder: widget.partImageBuilder,
      initialPart: CatalogPart(
        partNumber: _controller.partNumber,
        name: _controller.name,
        imagePath: _controller.imagePath,
      ),
      currentQuantities: {_controller.partNumber: _controller.quantity ?? 0},
    );
    if (!mounted || generation != _controller.sessionGeneration) return;
    // A confirmed adjustment makes an earlier undo notice's balance stale.
    if (result != null) _controller.clearReversalNotice();
    await _controller.refresh(sessionGeneration: generation);
  }

  Widget _notice(String message, {bool isError = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isError ? scheme.errorContainer : scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        message,
        style: TextStyle(
          color:
              isError ? scheme.onErrorContainer : scheme.onSecondaryContainer,
        ),
      ),
    );
  }

  Widget _message(String message, {Widget? action}) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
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
    );
  }
}

class _MovementTile extends StatelessWidget {
  const _MovementTile({
    super.key,
    required this.movement,
    required this.isLatestAddition,
    required this.isPendingTarget,
  });

  final InventoryMovement movement;

  /// The server-side undo candidate: highlighted. It does not mean the
  /// balance is enough; the card and the server still decide that.
  final bool isLatestAddition;

  /// The movement of an unsettled (uncertain) undo.
  final bool isPendingTarget;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final details = <String>[
      formatMovementDate(movement.createdAt),
      if (movement.reversalOf != null)
        movement.originalQuantityChange != null &&
                movement.originalCreatedAt != null
            ? 'Deshace la incorporación '
                '${formatQuantityChange(movement.originalQuantityChange!)} del '
                '${formatMovementDate(movement.originalCreatedAt!)}'
            : 'Deshace un movimiento anterior',
      if (movement.isReversed) 'Deshecha',
      if (isLatestAddition) 'Última incorporación sin deshacer',
      if (isPendingTarget) 'Deshacer pendiente de confirmar',
    ];
    final highlighted = isLatestAddition || isPendingTarget;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 8),
      // Discreet highlight of the candidate row.
      tileColor:
          highlighted ? scheme.secondaryContainer.withValues(alpha: 0.5) : null,
      shape: highlighted
          ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(8))
          : null,
      leading: Icon(_icon(movement.source)),
      title: Text(
        '${formatQuantityChange(movement.quantityChange)} · '
        '${sourceLabel(movement.source)}',
        style: TextStyle(
          decoration: movement.isReversed ? TextDecoration.lineThrough : null,
        ),
      ),
      subtitle: Text(details.join(' · ')),
    );
  }

  static IconData _icon(String source) {
    switch (source) {
      case 'scan':
        return Icons.camera_alt;
      case 'sorter':
        return Icons.precision_manufacturing;
      case 'reversal':
        return Icons.undo;
      case 'system':
        return Icons.settings;
      default:
        return Icons.edit;
    }
  }
}

/// Spanish label for an inventory_transactions.source.
String sourceLabel(String source) {
  switch (source) {
    case 'manual':
      return 'Manual';
    case 'scan':
      return 'Escaneo';
    case 'sorter':
      return 'Clasificador';
    case 'reversal':
      return 'Reversión';
    case 'system':
      return 'Sistema';
  }
  return 'Otro';
}

/// Local date and time, e.g. "15/10/2026 22:11".
String formatMovementDate(DateTime value) {
  final local = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(local.day)}/${two(local.month)}/${local.year} '
      '${two(local.hour)}:${two(local.minute)}';
}
