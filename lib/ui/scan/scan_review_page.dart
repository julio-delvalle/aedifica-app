import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/data/scan_repository.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart';
import 'package:camera_test_app/ui/scan/part_picker_page.dart';
import 'package:camera_test_app/ui/scan/scan_image_view.dart';
import 'package:camera_test_app/ui/scan/scan_review_controller.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
import 'package:flutter/material.dart';

/// Saves a quick-scan draft (when given one) and reviews its detections:
/// accept, correct with a catalog part, or reject. Reviewing never changes
/// the inventory; that happens when a scan is confirmed (M2.5).
class ScanReviewPage extends StatefulWidget {
  const ScanReviewPage({
    super.key,
    this.draft,
    this.scanId,
    this.scanRepository,
    this.inventoryRepository,
    this.authUserSource,
    this.imageSizeResolver = resolveDecodedImageSize,
    this.partImageBuilder = catalogPartImage,
  }) : assert(draft != null || scanId != null);

  /// A new, unsaved result: it is saved when the page opens.
  final ScanDraft? draft;

  /// An already saved scan, reopened without its photo.
  final String? scanId;

  /// Injected in tests; default to the Supabase-backed implementations.
  final ScanRepository? scanRepository;
  final InventoryRepository? inventoryRepository;
  final AuthUserSource? authUserSource;
  final ImageSizeResolver imageSizeResolver;

  /// Part photos in the correction picker.
  final PartImageBuilder partImageBuilder;

  @override
  State<ScanReviewPage> createState() => _ScanReviewPageState();
}

class _ScanReviewPageState extends State<ScanReviewPage> {
  late final ScanReviewController _controller;
  ImageProvider? _image;
  int? _analyzedWidth;
  int? _analyzedHeight;

  @override
  void initState() {
    super.initState();
    final draft = widget.draft;
    // Kept outside the controller: the photo stays visible after saving,
    // but is dropped with the draft if the session changes.
    _image = draft?.image;
    _analyzedWidth = draft?.result.imageWidth;
    _analyzedHeight = draft?.result.imageHeight;
    _controller = ScanReviewController(
      repository: widget.scanRepository ?? ScanRepository(),
      authUserSource: widget.authUserSource ?? AuthUserSource(),
      draft: draft,
      scanId: widget.scanId,
    );
    // start() can notify synchronously, so the field must be set first.
    _controller
      ..addListener(_onControllerChanged)
      ..start();
  }

  void _onControllerChanged() {
    final status = _controller.status;
    if (status == ScanReviewStatus.signedOut ||
        status == ScanReviewStatus.discarded) {
      _image = null;
    }
  }

  @override
  void dispose() {
    _controller
      ..removeListener(_onControllerChanged)
      ..dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        // Saving, a review update or a cancel is in flight: leaving now
        // could re-read stale data elsewhere. Reads don't block.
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
              title: const Text('Revisar escaneo'),
            ),
            body: _buildBody(context),
          ),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context) {
    switch (_controller.status) {
      case ScanReviewStatus.signedOut:
        return _message(
          context,
          'Inicia sesión para guardar y revisar escaneos.',
          action: ElevatedButton(
            onPressed: () =>
                Navigator.of(context, rootNavigator: true).pushNamed('/login'),
            child: const Text('Iniciar sesión'),
          ),
        );
      case ScanReviewStatus.discarded:
        return _message(
          context,
          'La sesión cambió, así que esta revisión se descartó. '
          'Vuelve a escanear con tu cuenta actual.',
        );
      case ScanReviewStatus.saving:
        return _progress('Guardando escaneo…');
      case ScanReviewStatus.loading:
        return _progress('Cargando detecciones…');
      case ScanReviewStatus.saveFailed:
        return _buildSaveFailed(context);
      case ScanReviewStatus.loadFailed:
        // A stopped "Aceptar todas", or a known confirmation, whose re-read
        // then failed: keep saying what is known (a confirmation that the
        // server reported is not shown as failed).
        final outcome = _controller.acceptAllOutcome;
        final confirmation = _controller.confirmation;
        final confirmFailure = _controller.confirmFailure;
        final known = confirmation != null
            ? '${_confirmationMessage(confirmation)}\n\n'
            : confirmFailure == ScanWriteFailure.uncertain
                // Still unknown whether it was applied: keep saying so.
                ? '${_confirmFailureMessage(ScanWriteFailure.uncertain)}\n\n'
                : outcome != null && !outcome.isComplete
                    ? '${_acceptAllMessage(outcome)}\n\n'
                    : '';
        return _message(
          context,
          '${known}El escaneo está guardado, pero no se pudieron '
          'cargar sus detecciones.',
          action: ElevatedButton(
            onPressed: _controller.reload,
            child: const Text('Reintentar'),
          ),
        );
      case ScanReviewStatus.notFound:
        return _message(context, 'Este escaneo ya no está disponible.');
      case ScanReviewStatus.ready:
        return _buildReview(context);
    }
  }

  Widget _buildSaveFailed(BuildContext context) {
    final problem = _controller.saveProblem;
    final failure = _controller.saveFailure;
    final String message;
    var canRetry = true;
    if (problem == ScanSaveProblem.lookupFailed) {
      message = 'No se pudo contactar al servidor. No se guardó nada.';
    } else {
      switch (failure) {
        case ScanWriteFailure.uncertain:
          message = 'No pudimos confirmar si el escaneo se guardó. Al '
              'reintentar se usa el mismo identificador, así que no se '
              'duplicará.';
        case ScanWriteFailure.modelUnavailable:
          message = 'El modelo de detección no está disponible para guardar '
              'escaneos. No se guardó nada.';
        case ScanWriteFailure.invalidPayload:
          message = 'El servidor rechazó los datos de este escaneo. No se '
              'guardó nada.';
          canRetry = false;
        case ScanWriteFailure.conflict:
          message = 'Este borrador ya no se puede guardar porque su '
              'identificador está en uso con otro contenido.';
          canRetry = false;
        case ScanWriteFailure.signedOut:
          message = 'Tu sesión no está activa. Inicia sesión de nuevo.';
          canRetry = false;
        case ScanWriteFailure.notEditable:
        case ScanWriteFailure.pendingDetections:
        case ScanWriteFailure.rejected:
        case null:
          message = 'No se pudo guardar el escaneo. No se guardó nada.';
      }
    }
    return _message(
      context,
      '$message\nSi sales sin guardarlo, este resultado se descarta.',
      action: canRetry
          ? ElevatedButton(
              onPressed: _controller.save,
              child: const Text('Reintentar'),
            )
          : null,
    );
  }

  Widget _buildReview(BuildContext context) {
    final scan = _controller.scan!;
    final detections = _controller.detections;
    final editable = _controller.isEditable;
    final image = _image;

    final confirmation = _controller.confirmation;
    final confirmFailure = _controller.confirmFailure;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (confirmation != null)
          _notice(context, _confirmationMessage(confirmation)),
        // Also when the confirmation is only known from a re-read (the RPC
        // answer was lost): then the general "ya está confirmado" notice
        // below is shown, without quantities.
        if (confirmation != null || _controller.isConfirmed)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              icon: const Icon(Icons.inventory_2_outlined),
              label: const Text('Ver mi inventario'),
              onPressed: _openInventory,
            ),
          ),
        if (editable)
          _notice(
            context,
            'Revisar no agrega piezas a tu inventario. Para agregarlas, '
            'revisa todas las detecciones, toca «Agregar al inventario» y '
            'confirma.',
          ),
        if (!editable)
          _notice(
            context,
            scan.status == 'confirmed'
                ? 'Este escaneo ya está confirmado en tu inventario; no se '
                    'puede editar.'
                : 'Este escaneo ya no está pendiente de revisión; no se '
                    'puede editar.',
          ),
        if (confirmFailure != null) ...[
          _notice(context, _confirmFailureMessage(confirmFailure),
              isError: true),
          if (confirmFailure == ScanWriteFailure.uncertain ||
              confirmFailure == ScanWriteFailure.rejected)
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _controller.isBusy
                      ? null
                      : _controller.checkConfirmationState,
                  child: const Text('Comprobar estado'),
                ),
                TextButton(
                  onPressed:
                      _controller.canConfirm ? _confirmAddToInventory : null,
                  child: const Text('Reintentar'),
                ),
              ],
            ),
        ],
        if (_controller.actionFailure != null)
          _notice(
            context,
            _actionFailureMessage(_controller.actionFailure!),
            isError: true,
          ),
        if (_controller.acceptAllOutcome != null)
          _notice(
            context,
            _acceptAllMessage(_controller.acceptAllOutcome!),
            isError: !_controller.acceptAllOutcome!.isComplete,
          ),
        const SizedBox(height: 8),
        if (image != null && _analyzedWidth != null && _analyzedHeight != null)
          ScanImageView(
            image: image,
            analyzedWidth: _analyzedWidth!,
            analyzedHeight: _analyzedHeight!,
            detections: detections,
            sizeResolver: widget.imageSizeResolver,
            onTap: _openPhotoZoom,
          )
        else
          Text(
            'La foto de este escaneo no está disponible en este dispositivo; '
            'puedes revisar la lista igualmente.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        const SizedBox(height: 16),
        Text(
          detections.isEmpty
              ? 'No se detectaron piezas.'
              : '${detections.length} detecciones · '
                  '${_controller.pendingCount} pendientes',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (editable && detections.isNotEmpty) ...[
          const SizedBox(height: 8),
          _buildAcceptAll(context),
        ],
        const SizedBox(height: 8),
        for (var i = 0; i < detections.length; i++)
          _DetectionTile(
            key: ValueKey('detection-${detections[i].id}'),
            number: i + 1,
            detection: detections[i],
            editable: editable,
            busy: _controller.isBusy,
            updating: _controller.updatingDetectionId == detections[i].id,
            onAccept: () => _controller.accept(detections[i]),
            onCorrect: () => _correct(detections[i]),
            onReject: () => _controller.reject(detections[i]),
          ),
        if (editable) ...[
          const SizedBox(height: 24),
          _buildConfirmSection(context),
          const SizedBox(height: 16),
          TextButton(
            onPressed: _controller.isBusy ? null : () => _confirmCancel(scan),
            child: const Text('Cancelar escaneo'),
          ),
        ],
      ],
    );
  }

  Widget _buildAcceptAll(BuildContext context) {
    if (_controller.isBatchAccepting) {
      return Row(
        children: [
          const SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 8),
          Text(
            'Aceptando ${_controller.batchDone + 1} de '
            '${_controller.batchTotal}…',
          ),
        ],
      );
    }
    final count = _controller.acceptableDetections.length;
    return Align(
      alignment: Alignment.centerLeft,
      child: OutlinedButton.icon(
        icon: const Icon(Icons.done_all),
        label: Text('Aceptar todas ($count)'),
        onPressed:
            _controller.canAcceptAll ? () => _confirmAcceptAll(count) : null,
      ),
    );
  }

  Future<void> _confirmAcceptAll(int count) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Aceptar $count detecciones'),
        content: Text(
          'Se aceptarán las $count detecciones pendientes que tienen una '
          'pieza reconocida, con la pieza predicha. Las no reconocidas '
          'seguirán pendientes y las ya revisadas no cambian.\n\n'
          'Esto todavía no agrega piezas a tu inventario.\n\n'
          'Se guardan una por una: si algo falla, el cambio puede quedar '
          'aplicado solo en parte.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Aceptar todas'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _controller.acceptAllRecognised();
  }

  static String _acceptAllMessage(AcceptAllOutcome outcome) {
    if (outcome.isComplete) {
      return 'Se aceptaron ${outcome.accepted} detecciones. Todavía no se '
          'agregaron piezas a tu inventario.';
    }
    final String reason;
    switch (outcome.failure!) {
      case ScanWriteFailure.uncertain:
        reason = 'Por un problema de conexión no sabemos si la detección en '
            'curso quedó aceptada.';
      case ScanWriteFailure.notEditable:
        reason = 'El escaneo ya no admitía cambios.';
      case ScanWriteFailure.signedOut:
        reason = 'Tu sesión no está activa.';
      case ScanWriteFailure.modelUnavailable:
      case ScanWriteFailure.invalidPayload:
      case ScanWriteFailure.conflict:
      case ScanWriteFailure.pendingDetections:
      case ScanWriteFailure.rejected:
        reason = 'El servidor rechazó una de las actualizaciones.';
    }
    return 'La aceptación se detuvo: se guardaron ${outcome.accepted} de '
        '${outcome.total} antes del error. $reason La operación pudo quedar '
        'aplicada solo en parte; la lista muestra el estado actual y puedes '
        'continuar revisando.';
  }

  /// The photo full screen with pinch-to-zoom. It follows the controller,
  /// so a detection reviewed there (or here) updates both views.
  void _openPhotoZoom() {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (context) => _ScanPhotoZoomPage(
        controller: _controller,
        image: () => _image,
        analyzedWidth: _analyzedWidth!,
        analyzedHeight: _analyzedHeight!,
        sizeResolver: widget.imageSizeResolver,
        onCorrect: _correct,
      ),
    ));
  }

  Future<void> _correct(ScanDetection detection) async {
    final part = await Navigator.of(context).push<CatalogPart>(
      MaterialPageRoute(
        builder: (context) => PartPickerPage(
          repository: widget.inventoryRepository ?? InventoryRepository(),
          title: 'Corregir detección',
          partImageBuilder: widget.partImageBuilder,
        ),
      ),
    );
    if (part == null || !mounted) return;
    await _controller.correct(detection, part);
  }

  Future<void> _confirmCancel(ScanRecord scan) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Cancelar escaneo'),
        content: const Text(
          'El escaneo quedará cancelado y ya no se podrá revisar ni '
          'confirmar. No se borra nada y tu inventario no cambia.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Volver'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Cancelar escaneo'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _controller.cancelScan();
  }

  static String _actionFailureMessage(ScanWriteFailure failure) {
    switch (failure) {
      case ScanWriteFailure.notEditable:
        return 'El cambio no se aplicó: este escaneo ya no admite cambios. '
            'Se muestra su estado actual.';
      case ScanWriteFailure.signedOut:
        return 'Tu sesión no está activa. Inicia sesión de nuevo.';
      case ScanWriteFailure.uncertain:
        return 'No pudimos confirmar el cambio por un problema de conexión. '
            'Puedes intentarlo de nuevo.';
      case ScanWriteFailure.modelUnavailable:
      case ScanWriteFailure.invalidPayload:
      case ScanWriteFailure.conflict:
      case ScanWriteFailure.pendingDetections:
      case ScanWriteFailure.rejected:
        return 'No se pudo aplicar el cambio. Puedes intentarlo de nuevo.';
    }
  }

  // "Agregar al inventario" (M2.5) -------------------------------------------

  Widget _buildConfirmSection(BuildContext context) {
    if (_controller.isConfirming) {
      return const Row(
        children: [
          SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 8),
          Text('Agregando al inventario…'),
        ],
      );
    }
    final pending = _controller.pendingCount;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ElevatedButton.icon(
          icon: const Icon(Icons.inventory_2),
          label: const Text('Agregar al inventario'),
          onPressed: _controller.canConfirm ? _confirmAddToInventory : null,
        ),
        if (pending > 0)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              pending == 1
                  ? 'Revisa la detección pendiente para poder agregar las '
                      'piezas.'
                  : 'Revisa las $pending detecciones pendientes para poder '
                      'agregar las piezas.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }

  /// Re-reads the scan, shows what would be added, and confirms only after
  /// the user agrees. The server stays the authority on what is applied.
  Future<void> _confirmAddToInventory() async {
    final ready = await _controller.refreshForConfirmation();
    if (!ready || !mounted) return;
    final summary = _controller.confirmSummary;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Agregar al inventario'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (summary.lines.isEmpty)
                const Text(
                  'Todas las detecciones están rechazadas. El escaneo se '
                  'cerrará sin agregar piezas a tu inventario.',
                )
              else ...[
                for (final line in summary.lines)
                  Padding(
                    key: ValueKey('confirm-line-${line.partNumber}'),
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            line.name == null
                                ? line.partNumber
                                : '${line.partNumber} · ${line.name}',
                          ),
                        ),
                        Text(
                          '+${line.quantity}',
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                      ],
                    ),
                  ),
                const Divider(),
                Text(
                  summary.totalUnits == 1
                      ? 'Total: 1 pieza'
                      : 'Total: ${summary.totalUnits} piezas',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ],
              if (summary.rejectedCount > 0) ...[
                const SizedBox(height: 8),
                Text(
                  summary.rejectedCount == 1
                      ? '1 detección rechazada no se agregará.'
                      : '${summary.rejectedCount} detecciones rechazadas no '
                          'se agregarán.',
                ),
              ],
              const SizedBox(height: 8),
              Text(
                'Después de confirmar, este escaneo ya no se podrá modificar.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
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
    await _controller.confirm();
  }

  void _openInventory() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => InventoryPage(
          repository: widget.inventoryRepository,
          authUserSource: widget.authUserSource,
          scanRepository: widget.scanRepository,
        ),
      ),
    );
  }

  static String _confirmationMessage(ConfirmScanResult result) {
    if (result.alreadyConfirmed) {
      return 'Este escaneo ya estaba aplicado a tu inventario. No se '
          'agregaron piezas de nuevo.';
    }
    if (result.totalQuantityAdded == 0) {
      return 'El escaneo se cerró sin agregar piezas a tu inventario.';
    }
    final units = result.totalQuantityAdded == 1
        ? '1 pieza'
        : '${result.totalQuantityAdded} piezas';
    final kinds = result.appliedTransactionCount == 1
        ? '1 tipo de pieza'
        : '${result.appliedTransactionCount} tipos de pieza';
    return 'Se agregaron $units a tu inventario ($kinds).';
  }

  static String _confirmFailureMessage(ScanWriteFailure failure) {
    switch (failure) {
      case ScanWriteFailure.uncertain:
        return 'No pudimos confirmar si las piezas se agregaron: es posible '
            'que ya se hayan aplicado. Comprueba el estado o reintenta; '
            'reintentar usa este mismo escaneo y no duplica piezas.';
      case ScanWriteFailure.pendingDetections:
        return 'No se agregó nada: aún hay detecciones pendientes de '
            'revisión. Se muestra el estado actual.';
      case ScanWriteFailure.notEditable:
        return 'No se agregó nada: este escaneo ya no se puede confirmar '
            '(fue cancelado o ya no está disponible).';
      case ScanWriteFailure.signedOut:
        return 'Tu sesión no está activa. Inicia sesión de nuevo.';
      case ScanWriteFailure.modelUnavailable:
      case ScanWriteFailure.invalidPayload:
      case ScanWriteFailure.conflict:
      case ScanWriteFailure.rejected:
        return 'No se pudo agregar al inventario y no se aplicó ningún '
            'cambio. Puedes intentarlo de nuevo.';
    }
  }

  Widget _progress(String label) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          const SizedBox(height: 16),
          Text(label),
        ],
      ),
    );
  }

  Widget _message(BuildContext context, String message, {Widget? action}) {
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

  Widget _notice(BuildContext context, String message, {bool isError = false}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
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
}

/// «Foto del escaneo»: the review photo full screen. Tapping a box or its
/// label opens that detection's card, with the same Aceptar / Corregir /
/// Rechazar actions as the list (same controller, same rules).
class _ScanPhotoZoomPage extends StatelessWidget {
  const _ScanPhotoZoomPage({
    required this.controller,
    required this.image,
    required this.analyzedWidth,
    required this.analyzedHeight,
    required this.sizeResolver,
    required this.onCorrect,
  });

  final ScanReviewController controller;

  /// Read on every build: the review drops the photo with the session.
  final ImageProvider? Function() image;
  final int analyzedWidth;
  final int analyzedHeight;
  final ImageSizeResolver sizeResolver;
  final Future<void> Function(ScanDetection detection) onCorrect;

  Future<void> _openDetection(BuildContext context, String detectionId) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => ListenableBuilder(
        listenable: controller,
        builder: (sheetContext, _) {
          final detections = controller.detections;
          final index = detections.indexWhere((d) => d.id == detectionId);
          if (index < 0 || image() == null) {
            return const SizedBox(height: 96);
          }
          final detection = detections[index];
          // Each action closes the sheet; the photo behind it shows the
          // new colour and label as soon as the controller has it.
          void run(VoidCallback action) {
            Navigator.of(sheetContext).pop();
            action();
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: _DetectionTile(
                key: ValueKey('zoom-detection-${detection.id}'),
                number: index + 1,
                detection: detection,
                editable: controller.isEditable,
                busy: controller.isBusy,
                updating: controller.updatingDetectionId == detection.id,
                onAccept: () => run(() => controller.accept(detection)),
                onCorrect: () => run(() => onCorrect(detection)),
                onReject: () => run(() => controller.reject(detection)),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final g = GraphiteColors.of(context);
    final textTheme = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final photo = image();
        final failure = controller.actionFailure;
        return Scaffold(
          backgroundColor: g.imageBackground,
          appBar: AppBar(
            title: const Text('Foto del escaneo'),
            bottom: controller.isBusy
                ? const PreferredSize(
                    preferredSize: Size.fromHeight(2),
                    child: LinearProgressIndicator(minHeight: 2),
                  )
                : null,
          ),
          body: SafeArea(
            child: photo == null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'La foto ya no está disponible. Vuelve a la revisión.',
                        textAlign: TextAlign.center,
                        style: textTheme.bodyMedium,
                      ),
                    ),
                  )
                : Column(
                    children: [
                      if (failure != null)
                        Container(
                          key: const ValueKey('zoom-action-failure'),
                          width: double.infinity,
                          color: Theme.of(context).colorScheme.errorContainer,
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            _ScanReviewPageState._actionFailureMessage(failure),
                            style: TextStyle(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onErrorContainer),
                          ),
                        ),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) => InteractiveViewer(
                            key: const ValueKey('scan-photo-zoom'),
                            minScale: 1,
                            maxScale: 8,
                            child: Center(
                              child: ScanImageView(
                                image: photo,
                                analyzedWidth: analyzedWidth,
                                analyzedHeight: analyzedHeight,
                                detections: controller.detections,
                                sizeResolver: sizeResolver,
                                // Leaves room for the mismatch note, if any.
                                maxHeight:
                                    (constraints.maxHeight - 72).clamp(0, 1e6),
                                onDetectionTap: (index) => _openDetection(
                                    context, controller.detections[index].id),
                              ),
                            ),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          controller.isEditable
                              ? 'Pellizca para ampliar. Toca una etiqueta o '
                                  'caja para revisarla.'
                              : 'Pellizca para ampliar. Toca una etiqueta o '
                                  'caja para ver su detalle.',
                          textAlign: TextAlign.center,
                          style: textTheme.bodySmall
                              ?.copyWith(color: g.textSecondary),
                        ),
                      ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

class _DetectionTile extends StatelessWidget {
  const _DetectionTile({
    super.key,
    required this.number,
    required this.detection,
    required this.editable,
    required this.busy,
    required this.updating,
    required this.onAccept,
    required this.onCorrect,
    required this.onReject,
  });

  final int number;
  final ScanDetection detection;
  final bool editable;
  final bool busy;
  final bool updating;
  final VoidCallback onAccept;
  final VoidCallback onCorrect;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final color = reviewStatusColor(context, detection.reviewStatus);
    final predicted = detection.predictedPartNumber;
    final confidence = (detection.confidence * 100).toStringAsFixed(0);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 12,
                  backgroundColor: color,
                  child: Text(
                    '$number',
                    style: const TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Etiqueta "${detection.rawClass}" · $confidence %',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ),
                if (updating)
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              predicted == null
                  ? 'No reconocida: el modelo no tiene una pieza registrada '
                      'para esta clase.'
                  : 'Pieza predicha: $predicted'
                      '${detection.predictedPartName == null ? '' : ' · ${detection.predictedPartName}'}',
            ),
            const SizedBox(height: 4),
            Text(
              _reviewLabel(detection),
              style: TextStyle(color: color, fontWeight: FontWeight.w600),
            ),
            if (editable)
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: busy || predicted == null ? null : onAccept,
                    child: const Text('Aceptar'),
                  ),
                  TextButton(
                    onPressed: busy ? null : onCorrect,
                    child: const Text('Corregir'),
                  ),
                  TextButton(
                    onPressed: busy ? null : onReject,
                    child: const Text('Rechazar'),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  static String _reviewLabel(ScanDetection detection) {
    final resolved = detection.resolvedPartNumber;
    final name = detection.resolvedPartName;
    final part =
        resolved == null ? '' : (name == null ? resolved : '$resolved · $name');
    switch (detection.reviewStatus) {
      case DetectionReviewStatus.pending:
        return 'Pendiente de revisión';
      case DetectionReviewStatus.accepted:
        return 'Aceptada: $part';
      case DetectionReviewStatus.corrected:
        return 'Corregida: $part';
      case DetectionReviewStatus.rejected:
        return 'Rechazada';
    }
  }
}
