// Offline fakes shared by the inventory tests. They never touch Supabase.

import 'dart:async';

import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/inventory_repository.dart';

class FakeAuthUserSource implements AuthUserSource {
  FakeAuthUserSource(this.currentUserId);

  final _controller = StreamController<String?>.broadcast();

  @override
  String? currentUserId;

  @override
  Stream<String?> get userIdChanges => _controller.stream;

  void emit(String? userId) {
    currentUserId = userId;
    _controller.add(userId);
  }

  /// Whether anything is still subscribed to [userIdChanges].
  bool get hasListeners => _controller.hasListener;
}

/// One recorded adjust_inventory call.
class AdjustCall {
  const AdjustCall(this.partNumber, this.quantityChange);

  final String partNumber;
  final int quantityChange;

  @override
  bool operator ==(Object other) =>
      other is AdjustCall &&
      other.partNumber == partNumber &&
      other.quantityChange == quantityChange;

  @override
  int get hashCode => Object.hash(partNumber, quantityChange);

  @override
  String toString() => 'AdjustCall($partNumber, $quantityChange)';
}

/// Every call gets its own completer, so tests decide when (and how) each
/// request finishes.
class FakeInventoryRepository implements InventoryRepository {
  final List<String> calls = [];
  final List<Completer<List<InventoryItem>>> pending = [];

  final List<String> searches = [];
  final List<Completer<List<CatalogPart>>> pendingSearches = [];

  final List<AdjustCall> adjustments = [];
  final List<Completer<int?>> pendingAdjustments = [];

  @override
  Future<List<InventoryItem>> listInventory(String userId) {
    calls.add(userId);
    final completer = Completer<List<InventoryItem>>();
    pending.add(completer);
    // Whatever a test answers becomes the server's balances for the detail.
    return completer.future.then((items) {
      for (final item in items) {
        _lastListed[item.partNumber] = item;
      }
      return items;
    });
  }

  @override
  Future<List<CatalogPart>> searchParts(String query) {
    searches.add(query);
    final completer = Completer<List<CatalogPart>>();
    pendingSearches.add(completer);
    return completer.future;
  }

  /// What listCatalogParts answers, unless [catalogHandler] is set.
  List<CatalogPart> catalog = const [];
  int catalogCalls = 0;
  Future<List<CatalogPart>> Function()? catalogHandler;

  @override
  Future<List<CatalogPart>> listCatalogParts() {
    catalogCalls++;
    return catalogHandler?.call() ?? Future.value(catalog);
  }

  @override
  Future<int?> adjustInventory(String partNumber, int quantityChange) {
    adjustments.add(AdjustCall(partNumber, quantityChange));
    final completer = Completer<int?>();
    pendingAdjustments.add(completer);
    return completer.future;
  }

  // Part detail and history (M2.6) -------------------------------------------
  //
  // By default these behave like a small server: balances default to the
  // items of the last completed listInventory, history comes from
  // [movements] (newest first), and reversals follow the server's rules.
  // Tests override a handler to hold a call open or make it fail.

  final Map<String, InventoryItem> _lastListed = {};

  /// Balance rows "on the server" by part; overrides [_lastListed].
  final Map<String, InventoryItem> balances = {};

  /// History by part, newest first.
  final Map<String, List<InventoryMovement>> movements = {};

  final List<String> itemCalls = [];
  Future<InventoryItem?> Function(String partNumber)? itemHandler;

  final List<(String, MovementCursor?)> historyCalls = [];
  Future<MovementPage> Function(String partNumber, MovementCursor? after)?
      historyHandler;
  int pageSize = 20;

  final List<String> latestCalls = [];
  Future<InventoryMovement?> Function(String partNumber)? latestHandler;

  final List<String> reversalLookups = [];

  final List<String> reverseCalls = [];
  Future<ReversalResult> Function(String transactionId)? reverseHandler;
  int _reversalSeq = 0;

  InventoryItem? balanceOf(String partNumber) =>
      balances[partNumber] ?? _lastListed[partNumber];

  @override
  Future<InventoryItem?> getInventoryItem(String userId, String partNumber) {
    itemCalls.add(partNumber);
    return itemHandler?.call(partNumber) ?? Future.value(balanceOf(partNumber));
  }

  @override
  Future<MovementPage> listMovements(
    String userId,
    String partNumber, {
    MovementCursor? after,
    int limit = InventoryRepository.movementPageSize,
  }) {
    historyCalls.add((partNumber, after));
    return historyHandler?.call(partNumber, after) ??
        Future.value(serverPage(partNumber, after));
  }

  MovementPage serverPage(String partNumber, MovementCursor? after) {
    final all = movements[partNumber] ?? const <InventoryMovement>[];
    var start = 0;
    if (after != null) {
      start = all.indexWhere((m) => m.id == after.id) + 1;
    }
    final rest = all.skip(start).toList();
    final page = rest.take(pageSize).toList();
    final hasMore = rest.length > pageSize;
    return MovementPage(
      movements: page,
      next: hasMore
          ? MovementCursor(createdAt: page.last.createdAtRaw, id: page.last.id)
          : null,
    );
  }

  @override
  Future<InventoryMovement?> findLatestReversibleAddition(
    String userId,
    String partNumber,
  ) {
    latestCalls.add(partNumber);
    return latestHandler?.call(partNumber) ??
        Future.value(serverLatest(partNumber));
  }

  InventoryMovement? serverLatest(String partNumber) {
    for (final m in movements[partNumber] ?? const <InventoryMovement>[]) {
      if (m.quantityChange > 0 &&
          const ['manual', 'scan', 'sorter'].contains(m.source) &&
          !m.isReversed) {
        return m;
      }
    }
    return null;
  }

  @override
  Future<String?> findReversalOf(String userId, String originalId) {
    reversalLookups.add(originalId);
    for (final list in movements.values) {
      for (final m in list) {
        if (m.id == originalId) return Future.value(m.reversalId);
      }
    }
    return Future.value(null);
  }

  @override
  Future<ReversalResult> reverseTransaction(String transactionId) {
    reverseCalls.add(transactionId);
    return reverseHandler?.call(transactionId) ??
        Future.sync(() => serverReverse(transactionId));
  }

  /// What reverse_inventory_transaction does, on [movements] and balances.
  ReversalResult serverReverse(String transactionId) {
    for (final entry in movements.entries) {
      final list = entry.value;
      final index = list.indexWhere((m) => m.id == transactionId);
      if (index < 0) continue;
      final original = list[index];
      final balance = balanceOf(entry.key);
      final quantity = balance?.quantity ?? 0;
      if (original.isReversed) {
        return ReversalResult(
          reversalTransactionId: original.reversalId!,
          currentQuantity: quantity,
          alreadyReversed: true,
        );
      }
      if (original.quantityChange <= 0 ||
          !const ['manual', 'scan', 'sorter'].contains(original.source)) {
        throw const ReversalException(ReversalFailure.notReversible);
      }
      if (serverLatest(entry.key)?.id != original.id) {
        throw const ReversalException(ReversalFailure.newerAddition);
      }
      if (quantity - original.quantityChange < 0) {
        throw const ReversalException(ReversalFailure.insufficientStock);
      }
      final reversalId =
          'aaaaaaaa-0000-4000-8000-${(++_reversalSeq).toString().padLeft(12, '0')}';
      final newQuantity = quantity - original.quantityChange;
      balances[entry.key] = InventoryItem(
        partNumber: entry.key,
        quantity: newQuantity,
        name: balance?.name,
        imagePath: balance?.imagePath,
      );
      list[index] = movement(
        id: original.id,
        quantityChange: original.quantityChange,
        source: original.source,
        minute: original.createdAt.minute,
        reversalId: reversalId,
      );
      list.insert(
        0,
        movement(
          id: reversalId,
          quantityChange: -original.quantityChange,
          source: 'reversal',
          minute: 59,
          reversalOf: original.id,
          originalQuantityChange: original.quantityChange,
          originalCreatedAt: original.createdAt,
        ),
      );
      return ReversalResult(
        reversalTransactionId: reversalId,
        currentQuantity: newQuantity,
        alreadyReversed: false,
      );
    }
    throw const ReversalException(ReversalFailure.notFound);
  }
}

/// A movement at 2026-10-15 10:[minute] UTC.
InventoryMovement movement({
  required String id,
  required int quantityChange,
  String source = 'manual',
  required int minute,
  String? reversalOf,
  int? originalQuantityChange,
  DateTime? originalCreatedAt,
  String? reversalId,
}) {
  final createdAt = DateTime.utc(2026, 10, 15, 10, minute);
  return InventoryMovement(
    id: id,
    quantityChange: quantityChange,
    source: source,
    createdAt: createdAt,
    createdAtRaw: createdAt.toIso8601String(),
    reversalOf: reversalOf,
    originalQuantityChange: originalQuantityChange,
    originalCreatedAt: originalCreatedAt,
    reversalId: reversalId,
  );
}
