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
    return completer.future;
  }

  @override
  Future<List<CatalogPart>> searchParts(String query) {
    searches.add(query);
    final completer = Completer<List<CatalogPart>>();
    pendingSearches.add(completer);
    return completer.future;
  }

  @override
  Future<int?> adjustInventory(String partNumber, int quantityChange) {
    adjustments.add(AdjustCall(partNumber, quantityChange));
    final completer = Completer<int?>();
    pendingAdjustments.add(completer);
    return completer.future;
  }
}
