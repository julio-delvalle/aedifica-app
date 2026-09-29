import 'dart:async';

import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:flutter/foundation.dart';

enum InventoryStatus { signedOut, loading, ready, error }

/// Holds the inventory screen's state for whoever is signed in right now.
///
/// Every load is tagged with the user it was issued for and a request id;
/// a result that arrives after a sign-out, an account switch or a newer
/// request is dropped, so one user's parts are never shown to another.
class InventoryController extends ChangeNotifier {
  InventoryController({
    required InventoryRepository repository,
    required AuthUserSource authUserSource,
  })  : _repository = repository,
        _authUserSource = authUserSource;

  final InventoryRepository _repository;
  final AuthUserSource _authUserSource;

  StreamSubscription<String?>? _authSubscription;
  String? _userId;
  int _requestId = 0;
  bool _disposed = false;

  InventoryStatus _status = InventoryStatus.signedOut;
  List<InventoryItem> _items = const [];
  bool _isRefreshing = false;
  bool _refreshFailed = false;

  InventoryStatus get status => _status;
  List<InventoryItem> get items => _items;
  bool get isRefreshing => _isRefreshing;

  /// True when a refresh failed but the previously loaded items are kept.
  bool get refreshFailed => _refreshFailed;

  bool get isSignedIn => _userId != null;

  /// Starts following the auth session and loads the current user's items.
  void start() {
    _authSubscription ??= _authUserSource.userIdChanges.listen(_onUserChanged);
    _switchUser(_authUserSource.currentUserId, force: true);
  }

  /// Reloads the current user's inventory (pull-to-refresh, retry, button).
  Future<void> refresh() async {
    final userId = _userId;
    if (userId == null) return;

    final requestId = ++_requestId;
    if (_status == InventoryStatus.ready) {
      _isRefreshing = true;
    } else {
      _status = InventoryStatus.loading;
    }
    _refreshFailed = false;
    _notify();

    try {
      final items = await _repository.listInventory(userId);
      if (!_isCurrent(requestId, userId)) return;
      _items = List.unmodifiable(items);
      _status = InventoryStatus.ready;
    } catch (_) {
      if (!_isCurrent(requestId, userId)) return;
      if (_status == InventoryStatus.ready) {
        _refreshFailed = true;
      } else {
        _items = const [];
        _status = InventoryStatus.error;
      }
    }
    _isRefreshing = false;
    _notify();
  }

  void _onUserChanged(String? userId) => _switchUser(userId);

  void _switchUser(String? userId, {bool force = false}) {
    if (!force && userId == _userId) return;

    _userId = userId;
    // Drop anything belonging to the previous session before rendering again
    // and invalidate any request still in flight for it.
    _requestId++;
    _items = const [];
    _isRefreshing = false;
    _refreshFailed = false;

    if (userId == null) {
      _status = InventoryStatus.signedOut;
      _notify();
    } else {
      _status = InventoryStatus.loading;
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
