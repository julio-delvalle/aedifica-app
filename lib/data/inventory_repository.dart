import 'package:supabase_flutter/supabase_flutter.dart';

/// One on-hand balance from public.user_inventory, with the catalog name and
/// image of the part when public.parts provides them.
class InventoryItem {
  final String partNumber;
  final int quantity;
  final String? name;
  final String? imagePath;

  const InventoryItem({
    required this.partNumber,
    required this.quantity,
    required this.name,
    required this.imagePath,
  });

  factory InventoryItem.fromRow(Map<String, dynamic> row) {
    final part = row['parts'] as Map<String, dynamic>?;
    final name = (part?['name'] as String?)?.trim();
    return InventoryItem(
      partNumber: row['part_number'] as String,
      quantity: (row['quantity'] as num).toInt(),
      name: (name == null || name.isEmpty) ? null : name,
      imagePath: part?['image_path'] as String?,
    );
  }
}

/// A part from public.parts that can be picked for a manual adjustment.
class CatalogPart {
  final String partNumber;
  final String? name;
  final String? imagePath;

  const CatalogPart({
    required this.partNumber,
    required this.name,
    required this.imagePath,
  });

  factory CatalogPart.fromRow(Map<String, dynamic> row) {
    final name = (row['name'] as String?)?.trim();
    return CatalogPart(
      partNumber: row['part_number'] as String,
      name: (name == null || name.isEmpty) ? null : name,
      imagePath: row['image_path'] as String?,
    );
  }
}

/// Why public.adjust_inventory did not report a result.
enum InventoryAdjustmentFailure {
  /// No valid session: the RPC requires an authenticated caller.
  signedOut,

  /// The change was zero or otherwise not a valid integer.
  invalidQuantity,

  /// The part_number does not exist in public.parts.
  unknownPart,

  /// Removing more units than the user holds.
  insufficientStock,

  /// The server answered with an error; the transaction was rolled back.
  rejected,

  /// No usable answer (network, timeout, gateway): the change may or may not
  /// have been applied, so it must never be retried automatically.
  uncertain,
}

class InventoryAdjustmentException implements Exception {
  const InventoryAdjustmentException(this.failure);

  final InventoryAdjustmentFailure failure;

  /// True when the write might already have been applied on the server.
  bool get outcomeUncertain => failure == InventoryAdjustmentFailure.uncertain;

  @override
  String toString() => 'InventoryAdjustmentException($failure)';
}

/// Access to the signed-in user's inventory. Uses the app's normal
/// (publishable-key) client, so the user_inventory_select_own RLS policy is
/// what limits rows to the caller; the explicit user_id filter only keeps the
/// query honest about whose inventory it asks for. Balances are never written
/// to the tables from here — they change only through the inventory RPCs.
class InventoryRepository {
  InventoryRepository({SupabaseClient? client})
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  static const String _inventorySelect =
      'part_number, quantity, parts(name, image_path)';

  static const int searchLimit = 20;

  /// Largest delta public.adjust_inventory's integer parameter accepts.
  static const int maxQuantityChange = 2147483647;

  /// Parts [userId] currently holds (quantity > 0), ordered by part_number.
  /// (user_id, part_number) is the primary key, so the order is stable.
  Future<List<InventoryItem>> listInventory(String userId) async {
    final rows = await _client
        .from('user_inventory')
        .select(_inventorySelect)
        .eq('user_id', userId)
        .gt('quantity', 0)
        // postgrest-dart orders descending unless told otherwise.
        .order('part_number', ascending: true);
    return rows.map(InventoryItem.fromRow).toList();
  }

  /// Catalog parts whose part_number contains [query] (case-insensitive),
  /// ordered by part_number. Reads public.parts directly, so parts without a
  /// detector class are included too. A blank query returns no parts.
  Future<List<CatalogPart>> searchParts(String query) async {
    final pattern = _containsPattern(query);
    if (pattern == null) return const [];
    final rows = await _client
        .from('parts')
        .select('part_number, name, image_path')
        .ilike('part_number', pattern)
        .order('part_number', ascending: true)
        .limit(searchLimit);
    return rows.map(CatalogPart.fromRow).toList();
  }

  /// Applies [quantityChange] (positive adds, negative removes) to the
  /// caller's balance of [partNumber] through public.adjust_inventory, and
  /// returns the new balance (null if the answer did not include it). The
  /// RPC takes the user from auth.uid(), so no user id is sent. Throws
  /// [InventoryAdjustmentException] on failure.
  Future<int?> adjustInventory(String partNumber, int quantityChange) async {
    if (quantityChange == 0 || quantityChange.abs() > maxQuantityChange) {
      throw const InventoryAdjustmentException(
        InventoryAdjustmentFailure.invalidQuantity,
      );
    }
    final Object? result;
    try {
      result = await _client.rpc(
        'adjust_inventory',
        params: {
          'p_part_number': partNumber,
          'p_quantity_change': quantityChange,
        },
      );
    } catch (error) {
      throw InventoryAdjustmentException(_classify(error));
    }
    // The RPC answered, so the change is applied; the returned balance is
    // informational (the inventory is re-read from the server afterwards).
    return _newQuantity(result);
  }

  static int? _newQuantity(Object? result) {
    final row = result is List && result.isNotEmpty ? result.first : result;
    if (row is Map && row['new_quantity'] is num) {
      return (row['new_quantity'] as num).toInt();
    }
    return null;
  }

  static InventoryAdjustmentFailure _classify(Object error) {
    if (error is AuthException) return InventoryAdjustmentFailure.signedOut;
    if (error is! PostgrestException) {
      return InventoryAdjustmentFailure.uncertain;
    }

    final code = error.code ?? '';
    // Non-JSON error bodies (e.g. a gateway timeout) carry only the HTTP
    // status as code: the database may still have committed the change.
    if (RegExp(r'^\d{3}$').hasMatch(code)) {
      return code == '401' || code == '403'
          ? InventoryAdjustmentFailure.signedOut
          : InventoryAdjustmentFailure.uncertain;
    }

    // PostgREST reported the error itself, so the transaction rolled back.
    // Messages match the exceptions raised by public.adjust_inventory.
    final message = error.message;
    if (message.contains('authentication required') ||
        code == '42501' ||
        code.startsWith('PGRST3')) {
      return InventoryAdjustmentFailure.signedOut;
    }
    if (message.contains('insufficient inventory')) {
      return InventoryAdjustmentFailure.insufficientStock;
    }
    if (message.contains('unknown part_number') ||
        message.contains('part_number is required')) {
      return InventoryAdjustmentFailure.unknownPart;
    }
    if (message.contains('quantity_change must be')) {
      return InventoryAdjustmentFailure.invalidQuantity;
    }
    return InventoryAdjustmentFailure.rejected;
  }

  /// An ILIKE "contains" pattern for [query], with LIKE wildcards escaped so
  /// they match literally. PostgREST also treats `*` as a wildcard, and no
  /// part number uses it, so it is dropped.
  static String? _containsPattern(String query) {
    final trimmed = query.trim().replaceAll('*', '');
    if (trimmed.isEmpty) return null;
    final escaped = trimmed.replaceAllMapped(
      RegExp(r'[\\%_]'),
      (match) => '\\${match[0]}',
    );
    return '%$escaped%';
  }
}
