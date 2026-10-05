import 'dart:async';

import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/data/scan_repository.dart';
import 'package:camera_test_app/ui/scan/scan_review_page.dart';
import 'package:flutter/material.dart';

enum PendingScansStatus { signedOut, loading, ready, error }

/// The signed-in user's saved scans still in pending_review. Loads are tagged
/// with the user they were issued for; late results for another session are
/// dropped.
class PendingScansController extends ChangeNotifier {
  PendingScansController({
    required ScanRepository repository,
    required AuthUserSource authUserSource,
  })  : _repository = repository,
        _authUserSource = authUserSource;

  final ScanRepository _repository;
  final AuthUserSource _authUserSource;

  StreamSubscription<String?>? _authSubscription;
  String? _userId;
  int _requestId = 0;
  bool _disposed = false;

  PendingScansStatus _status = PendingScansStatus.signedOut;
  List<ScanRecord> _scans = const [];

  PendingScansStatus get status => _status;
  List<ScanRecord> get scans => _scans;

  void start() {
    _authSubscription ??= _authUserSource.userIdChanges.listen(_onUserChanged);
    _switchUser(_authUserSource.currentUserId, force: true);
  }

  Future<void> refresh() async {
    final userId = _userId;
    if (userId == null) return;
    final requestId = ++_requestId;
    _status = PendingScansStatus.loading;
    _notify();
    try {
      final scans = await _repository.listPendingScans(userId);
      if (!_isCurrent(requestId, userId)) return;
      _scans = List.unmodifiable(scans);
      _status = PendingScansStatus.ready;
    } catch (_) {
      if (!_isCurrent(requestId, userId)) return;
      _scans = const [];
      _status = PendingScansStatus.error;
    }
    _notify();
  }

  void _onUserChanged(String? userId) => _switchUser(userId);

  void _switchUser(String? userId, {bool force = false}) {
    if (!force && userId == _userId) return;
    _userId = userId;
    _requestId++;
    _scans = const [];
    if (userId == null) {
      _status = PendingScansStatus.signedOut;
      _notify();
    } else {
      refresh();
    }
  }

  bool _isCurrent(int requestId, String userId) =>
      !_disposed && requestId == _requestId && userId == _userId;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _authSubscription?.cancel();
    super.dispose();
  }
}

/// Lists pending scans and reopens one for review (without its photo).
class PendingScansPage extends StatefulWidget {
  const PendingScansPage({
    super.key,
    this.scanRepository,
    this.inventoryRepository,
    this.authUserSource,
  });

  final ScanRepository? scanRepository;
  final InventoryRepository? inventoryRepository;
  final AuthUserSource? authUserSource;

  @override
  State<PendingScansPage> createState() => _PendingScansPageState();
}

class _PendingScansPageState extends State<PendingScansPage> {
  late final ScanRepository _repository;
  late final AuthUserSource _authUserSource;
  late final PendingScansController _controller;

  @override
  void initState() {
    super.initState();
    _repository = widget.scanRepository ?? ScanRepository();
    _authUserSource = widget.authUserSource ?? AuthUserSource();
    _controller = PendingScansController(
      repository: _repository,
      authUserSource: _authUserSource,
    )..start();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _open(ScanRecord scan) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => ScanReviewPage(
          scanId: scan.id,
          scanRepository: _repository,
          inventoryRepository: widget.inventoryRepository,
          authUserSource: _authUserSource,
        ),
      ),
    );
    if (!mounted) return;
    await _controller.refresh();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: const Text('Escaneos pendientes'),
          backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        ),
        body: _buildBody(context),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    switch (_controller.status) {
      case PendingScansStatus.signedOut:
        return _message(
          'Inicia sesión para ver tus escaneos pendientes.',
          action: ElevatedButton(
            onPressed: () =>
                Navigator.of(context, rootNavigator: true).pushNamed('/login'),
            child: const Text('Iniciar sesión'),
          ),
        );
      case PendingScansStatus.loading:
        return const Center(child: CircularProgressIndicator());
      case PendingScansStatus.error:
        return _message(
          'No se pudieron cargar tus escaneos pendientes.',
          action: ElevatedButton(
            onPressed: _controller.refresh,
            child: const Text('Reintentar'),
          ),
        );
      case PendingScansStatus.ready:
        final scans = _controller.scans;
        if (scans.isEmpty) {
          return _message('No tienes escaneos pendientes de revisión.');
        }
        return ListView.separated(
          itemCount: scans.length,
          separatorBuilder: (context, index) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final scan = scans[index];
            return ListTile(
              leading: Icon(
                scan.source == 'gallery'
                    ? Icons.photo_library
                    : Icons.camera_alt,
              ),
              title: Text(_formatDate(scan.createdAt)),
              subtitle: Text('${scan.detectionCount} detecciones'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open(scan),
            );
          },
        );
    }
  }

  static String _formatDate(DateTime value) {
    final local = value.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return 'Escaneo del ${two(local.day)}/${two(local.month)}/${local.year} '
        '${two(local.hour)}:${two(local.minute)}';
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
