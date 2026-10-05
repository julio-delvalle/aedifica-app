import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/data/scan_repository.dart';
import 'package:camera_test_app/ui/scan/part_picker_page.dart';
import 'package:camera_test_app/ui/scan/scan_image_view.dart';
import 'package:camera_test_app/ui/scan/scan_review_controller.dart';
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
              backgroundColor: Theme.of(context).colorScheme.inversePrimary,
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
        // A stopped "Aceptar todas" whose re-read also failed: say both.
        final outcome = _controller.acceptAllOutcome;
        final stoppedBatch = outcome != null && !outcome.isComplete
            ? '${_acceptAllMessage(outcome)}\n\n'
            : '';
        return _message(
          context,
          '${stoppedBatch}El escaneo está guardado, pero no se pudieron '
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

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        _notice(
          context,
          'Revisar no agrega piezas a tu inventario todavía. Las piezas se '
          'incorporarán cuando confirmes el escaneo en una etapa posterior.',
        ),
        if (!editable)
          _notice(
            context,
            'Este escaneo ya no está pendiente de revisión; no se puede '
            'editar.',
          ),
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
          )
        else
          const Text(
            'La foto de este escaneo no está disponible en este dispositivo; '
            'puedes revisar la lista igualmente.',
            style: TextStyle(color: Colors.grey),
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
      case ScanWriteFailure.rejected:
        reason = 'El servidor rechazó una de las actualizaciones.';
    }
    return 'La aceptación se detuvo: se guardaron ${outcome.accepted} de '
        '${outcome.total} antes del error. $reason La operación pudo quedar '
        'aplicada solo en parte; la lista muestra el estado actual y puedes '
        'continuar revisando.';
  }

  Future<void> _correct(ScanDetection detection) async {
    final part = await Navigator.of(context).push<CatalogPart>(
      MaterialPageRoute(
        builder: (context) => PartPickerPage(
          repository: widget.inventoryRepository ?? InventoryRepository(),
          title: 'Corregir detección',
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
      case ScanWriteFailure.rejected:
        return 'No se pudo aplicar el cambio. Puedes intentarlo de nuevo.';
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
