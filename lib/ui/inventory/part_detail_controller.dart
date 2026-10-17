import 'dart:async';

import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:flutter/foundation.dart';

enum PartDetailStatus {
  signedOut,

  /// The account changed: this part's data was dropped.
  discarded,
  loading,
  ready,
  error,
}

/// The addition an undo was requested for. Fixed before the first attempt:
/// a manual retry always sends this same id, even if a newer addition has
/// appeared since.
class ReversalTarget {
  const ReversalTarget({
    required this.transactionId,
    required this.quantity,
    required this.source,
    required this.createdAt,
  });

  factory ReversalTarget.of(InventoryMovement movement) => ReversalTarget(
        transactionId: movement.id,
        quantity: movement.quantityChange,
        source: movement.source,
        createdAt: movement.createdAt,
      );

  final String transactionId;
  final int quantity;
  final String source;
  final DateTime createdAt;
}

/// State of the part detail: the balance and history of one part, read from
/// the server, and the undo of its latest addition.
///
/// Reads are tagged with the session (and, for pages, the history load) they
/// started in; results arriving after a sign-out, an account switch or a
/// newer refresh are dropped. Only one write (the reversal) runs at a time.
class PartDetailController extends ChangeNotifier {
  PartDetailController({
    required InventoryRepository repository,
    required AuthUserSource authUserSource,
    required InventoryItem item,
  })  : _repository = repository,
        _authUserSource = authUserSource,
        partNumber = item.partNumber,
        _listItem = item;

  final InventoryRepository _repository;
  final AuthUserSource _authUserSource;
  final String partNumber;

  /// The row the detail was opened from: name and image only. The quantity
  /// shown always comes from the server.
  final InventoryItem _listItem;

  StreamSubscription<String?>? _authSubscription;
  String? _userId;
  int _epoch = 0;
  int _historyGeneration = 0;
  bool _disposed = false;

  PartDetailStatus _status = PartDetailStatus.signedOut;
  int? _quantity;
  List<InventoryMovement> _movements = const [];
  MovementCursor? _next;
  InventoryMovement? _latestAddition;
  bool _isRefreshing = false;
  bool _refreshFailed = false;
  bool _isLoadingMore = false;
  bool _loadMoreFailed = false;

  bool _isReversing = false;
  ReversalTarget? _pendingTarget;
  ReversalTarget? _reversedTarget;
  ReversalResult? _reversal;
  ReversalFailure? _reversalFailure;
  bool _resolvedByRead = false;

  PartDetailStatus get status => _status;
  String? get name => _listItem.name;
  String? get imagePath => _listItem.imagePath;

  /// Server balance; null until read. A part without a balance row is 0.
  int? get quantity => _quantity;
  List<InventoryMovement> get movements => _movements;
  bool get hasMore => _next != null;
  bool get isRefreshing => _isRefreshing;
  bool get refreshFailed => _refreshFailed;
  bool get isLoadingMore => _isLoadingMore;
  bool get loadMoreFailed => _loadMoreFailed;

  /// The only addition the server would accept to undo, decided over the
  /// whole history (not the loaded pages). Null when there is none.
  InventoryMovement? get latestAddition => _latestAddition;

  bool get isSignedIn => _userId != null;
  bool get isReversing => _isReversing;

  /// Changes on every sign-out, sign-in or account switch (A → sign-out →
  /// A included). An action begun under one generation (an open undo
  /// dialog, the adjustment screen) must not act under another.
  int get sessionGeneration => _epoch;

  /// A write is in flight: leaving, adjusting and other writes wait.
  bool get isBusy => _isReversing;

  /// An undo whose outcome is not settled (uncertain or rejected): any retry
  /// must target exactly this movement.
  ReversalTarget? get pendingTarget => _pendingTarget;
  ReversalResult? get reversal => _reversal;
  ReversalTarget? get reversedTarget => _reversedTarget;
  ReversalFailure? get reversalFailure => _reversalFailure;

  /// A read showed the pending target already reversed.
  bool get resolvedByRead => _resolvedByRead;

  bool get canUndoLatest =>
      _status == PartDetailStatus.ready &&
      _latestAddition != null &&
      _pendingTarget == null &&
      !isBusy;

  void start() {
    _authSubscription ??= _authUserSource.userIdChanges.listen(_onUserChanged);
    _userId = _authUserSource.currentUserId;
    if (_userId == null) {
      _discard();
    } else {
      refresh();
    }
  }

  // Reads -------------------------------------------------------------------

  /// Re-reads balance, first history page and the eligible addition (and,
  /// after an uncertain undo, whether its target got reversed). Restarts the
  /// history pagination.
  ///
  /// Does nothing while an undo is in flight (its own re-read follows it),
  /// once the screen was discarded by a session change, or when
  /// [sessionGeneration] — the generation the caller started under — is no
  /// longer current.
  Future<void> refresh({int? sessionGeneration}) async {
    if (_isReversing || _status == PartDetailStatus.discarded) return;
    if (sessionGeneration != null && sessionGeneration != _epoch) return;
    final userId = _sessionUser();
    if (userId == null) return;

    final epoch = _epoch;
    final generation = ++_historyGeneration;
    if (_status == PartDetailStatus.ready) {
      _isRefreshing = true;
    } else {
      _status = PartDetailStatus.loading;
    }
    _refreshFailed = false;
    _isLoadingMore = false;
    _loadMoreFailed = false;
    _notify();

    final checkTarget =
        _reversalFailure == ReversalFailure.uncertain ? _pendingTarget : null;
    try {
      final results = await Future.wait([
        _repository.getInventoryItem(userId, partNumber),
        _repository.listMovements(userId, partNumber),
        _repository.findLatestReversibleAddition(userId, partNumber),
        if (checkTarget != null)
          _repository.findReversalOf(userId, checkTarget.transactionId),
      ]);
      if (!_isCurrent(epoch, generation)) return;

      final item = results[0] as InventoryItem?;
      final page = results[1] as MovementPage;
      _quantity = item?.quantity ?? 0;
      _movements = page.movements;
      _next = page.next;
      _latestAddition = results[2] as InventoryMovement?;
      if (checkTarget != null && results[3] != null) {
        // Settled by a read: no amounts are invented, nothing is resent.
        _reversalFailure = null;
        _pendingTarget = null;
        _resolvedByRead = true;
      }
      _status = PartDetailStatus.ready;
    } catch (_) {
      if (!_isCurrent(epoch, generation)) return;
      if (_status == PartDetailStatus.ready) {
        _refreshFailed = true;
      } else {
        _status = PartDetailStatus.error;
      }
    }
    _isRefreshing = false;
    _notify();
  }

  /// Appends the next history page. Dropped if a refresh restarted the
  /// history meanwhile.
  Future<void> loadMore() async {
    final userId = _sessionUser();
    final after = _next;
    if (userId == null ||
        after == null ||
        _isLoadingMore ||
        _isReversing ||
        _status != PartDetailStatus.ready) {
      return;
    }

    final epoch = _epoch;
    final generation = _historyGeneration;
    _isLoadingMore = true;
    _loadMoreFailed = false;
    _notify();
    try {
      final page = await _repository.listMovements(
        userId,
        partNumber,
        after: after,
      );
      if (!_isCurrent(epoch, generation)) return;
      _movements = List.unmodifiable([..._movements, ...page.movements]);
      _next = page.next;
    } catch (_) {
      if (!_isCurrent(epoch, generation)) return;
      _loadMoreFailed = true;
    }
    _isLoadingMore = false;
    _notify();
  }

  // Undo ----------------------------------------------------------------------

  /// Sends reverse_inventory_transaction once for [target] (call only after
  /// the user confirmed it). Never retries on its own; a retry is another
  /// explicit call with the same [pendingTarget].
  ///
  /// [sessionGeneration] is the generation the confirmation was opened
  /// under: if the session changed since (even A → sign-out → A), or the
  /// screen was discarded, nothing is sent.
  Future<void> reverse(
    ReversalTarget target, {
    required int sessionGeneration,
  }) async {
    if (_isReversing) return;
    if (sessionGeneration != _epoch || _status != PartDetailStatus.ready) {
      return;
    }
    final pending = _pendingTarget;
    if (pending != null && pending.transactionId != target.transactionId) {
      // A settled-pending undo must be retried with its own target only.
      return;
    }
    final userId = _sessionUser();
    if (userId == null) {
      _discard();
      return;
    }

    final epoch = _epoch;
    // Reads already in flight describe the state before this write.
    _historyGeneration++;
    _isRefreshing = false;
    _isLoadingMore = false;
    _pendingTarget = target;
    _isReversing = true;
    _reversal = null;
    _reversedTarget = null;
    _reversalFailure = null;
    _resolvedByRead = false;
    _notify();

    ReversalResult? result;
    try {
      result = await _repository.reverseTransaction(target.transactionId);
      if (!_isCurrent(epoch, null)) return;
      _reversal = result;
      _reversedTarget = target;
      _pendingTarget = null;
      // Server-reported balance right away; the re-read refreshes the rest.
      _quantity = result.currentQuantity;
      _latestAddition = null;
    } on ReversalException catch (error) {
      if (!_isCurrent(epoch, null)) return;
      _reversalFailure = error.failure;
      if (error.failure != ReversalFailure.uncertain &&
          error.failure != ReversalFailure.rejected) {
        // Definitive refusal: nothing was applied and there is nothing to
        // retry with this target.
        _pendingTarget = null;
      }
    } catch (_) {
      // After the request went out: it may have been applied.
      if (!_isCurrent(epoch, null)) return;
      _reversalFailure = ReversalFailure.uncertain;
    } finally {
      if (_isCurrent(epoch, null)) _isReversing = false;
    }
    _notify();

    final failure = _reversalFailure;
    if (result != null ||
        failure == ReversalFailure.newerAddition ||
        failure == ReversalFailure.insufficientStock ||
        failure == ReversalFailure.notReversible ||
        failure == ReversalFailure.notFound) {
      await refresh();
    }
  }

  /// Drops the undo notice once a later operation (e.g. a confirmed
  /// adjustment) made the balance it reported out of date.
  void clearReversalNotice() {
    if (_reversal == null && !_resolvedByRead) return;
    _reversal = null;
    _reversedTarget = null;
    _resolvedByRead = false;
    _notify();
  }

  // Session -------------------------------------------------------------------

  String? _sessionUser() {
    final current = _authUserSource.currentUserId;
    return current != null && current == _userId ? current : null;
  }

  void _onUserChanged(String? userId) {
    if (userId == _userId) return;
    _userId = userId;
    // Another account must not see this part's data; it can reopen it.
    _discard(switched: userId != null);
  }

  /// Drops everything loaded for the previous session and invalidates what
  /// is still in flight for it. A request already sent may still complete
  /// on the server; its answer is ignored here.
  void _discard({bool switched = false}) {
    _epoch++;
    _historyGeneration++;
    _quantity = null;
    _movements = const [];
    _next = null;
    _latestAddition = null;
    _isRefreshing = false;
    _refreshFailed = false;
    _isLoadingMore = false;
    _loadMoreFailed = false;
    _isReversing = false;
    _pendingTarget = null;
    _reversedTarget = null;
    _reversal = null;
    _reversalFailure = null;
    _resolvedByRead = false;
    _status =
        switched ? PartDetailStatus.discarded : PartDetailStatus.signedOut;
    _notify();
  }

  bool _isCurrent(int epoch, int? generation) =>
      !_disposed &&
      epoch == _epoch &&
      (generation == null || generation == _historyGeneration);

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
