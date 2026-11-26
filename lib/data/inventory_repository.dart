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
/// The parts of [parts] whose number or name contains [query], ignoring
/// case and spaces ("brick 2x4" finds "Brick 2 x 4"). An exact part number
/// comes first, then numbers that start with the query, then the rest, each
/// group in catalog order. A blank query keeps every part.
List<CatalogPart> filterCatalogParts(List<CatalogPart> parts, String query) {
  String normalize(String text) =>
      text.toLowerCase().replaceAll(RegExp(r'\s+'), '');
  final q = normalize(query);
  if (q.isEmpty) return parts;

  final exact = <CatalogPart>[];
  final prefix = <CatalogPart>[];
  final rest = <CatalogPart>[];
  for (final part in parts) {
    final number = normalize(part.partNumber);
    final name = normalize(part.name ?? '');
    if (number == q) {
      exact.add(part);
    } else if (number.startsWith(q)) {
      prefix.add(part);
    } else if (number.contains(q) || name.contains(q)) {
      rest.add(part);
    }
  }
  return [...exact, ...prefix, ...rest];
}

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

/// One row of public.inventory_transactions for a part, with its reversal
/// relations resolved by PostgREST.
class InventoryMovement {
  final String id;
  final int quantityChange;

  /// manual, scan, sorter, reversal or system.
  final String source;
  final DateTime createdAt;

  /// The timestamp exactly as the server sent it (keyset cursor).
  final String createdAtRaw;
  final String? scanId;

  /// For a reversal row: the movement it undoes.
  final String? reversalOf;
  final int? originalQuantityChange;
  final DateTime? originalCreatedAt;

  /// For an original: the movement that undid it, if any.
  final String? reversalId;

  const InventoryMovement({
    required this.id,
    required this.quantityChange,
    required this.source,
    required this.createdAt,
    required this.createdAtRaw,
    this.scanId,
    this.reversalOf,
    this.originalQuantityChange,
    this.originalCreatedAt,
    this.reversalId,
  });

  bool get isReversed => reversalId != null;

  factory InventoryMovement.fromRow(Map<String, dynamic> row) {
    final original = row['original'];
    final reversals = row['reversals'];
    String? reversalId;
    if (reversals is List && reversals.isNotEmpty) {
      reversalId = (reversals.first as Map<String, dynamic>)['id'] as String?;
    } else if (reversals is Map) {
      reversalId = reversals['id'] as String?;
    }
    final createdAtRaw = row['created_at'] as String;
    return InventoryMovement(
      id: row['id'] as String,
      quantityChange: (row['quantity_change'] as num).toInt(),
      source: row['source'] as String,
      createdAt: DateTime.parse(createdAtRaw),
      createdAtRaw: createdAtRaw,
      scanId: row['scan_id'] as String?,
      reversalOf: row['reversal_of'] as String?,
      originalQuantityChange:
          original is Map ? (original['quantity_change'] as num).toInt() : null,
      originalCreatedAt: original is Map
          ? DateTime.parse(original['created_at'] as String)
          : null,
      reversalId: reversalId,
    );
  }
}

/// Where the next history page starts (exclusive).
class MovementCursor {
  const MovementCursor({required this.createdAt, required this.id});

  final String createdAt;
  final String id;
}

class MovementPage {
  const MovementPage({required this.movements, required this.next});

  final List<InventoryMovement> movements;

  /// Null on the last page.
  final MovementCursor? next;

  bool get hasMore => next != null;
}

/// What public.reverse_inventory_transaction reported.
class ReversalResult {
  const ReversalResult({
    required this.reversalTransactionId,
    required this.currentQuantity,
    required this.alreadyReversed,
  });

  final String reversalTransactionId;
  final int currentQuantity;
  final bool alreadyReversed;
}

enum ReversalFailure {
  signedOut,

  /// Unknown id, or not the caller's (the server does not tell which).
  notFound,

  /// Not a positive manual/scan/sorter movement (or itself a reversal).
  notReversible,

  /// A newer unreversed addition of the part has to be undone first.
  newerAddition,

  /// Undoing it would make the balance negative.
  insufficientStock,

  /// The server answered with another error; nothing was applied.
  rejected,

  /// No usable answer: the reversal may or may not have been applied.
  uncertain,
}

class ReversalException implements Exception {
  const ReversalException(this.failure);

  final ReversalFailure failure;

  @override
  String toString() => 'ReversalException($failure)';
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

  /// Most parts [listCatalogParts] reads; far above the catalog's size.
  static const int catalogLimit = 1000;

  /// Largest delta public.adjust_inventory's integer parameter accepts.
  static const int maxQuantityChange = 2147483647;

  /// Every user_inventory row of [userId], ordered by part_number — including
  /// rows whose quantity dropped to 0, so their history stays reachable
  /// (parts never held have no row and are not listed). (user_id,
  /// part_number) is the primary key, so the order is stable.
  Future<List<InventoryItem>> listInventory(String userId) async {
    final rows = await _client
        .from('user_inventory')
        .select(_inventorySelect)
        .eq('user_id', userId)
        // postgrest-dart orders descending unless told otherwise.
        .order('part_number', ascending: true);
    return rows.map(InventoryItem.fromRow).toList();
  }

  /// [userId]'s balance row for [partNumber] (with catalog name/image), or
  /// null when the user never held that part.
  Future<InventoryItem?> getInventoryItem(
    String userId,
    String partNumber,
  ) async {
    final row = await _client
        .from('user_inventory')
        .select(_inventorySelect)
        .eq('user_id', userId)
        .eq('part_number', partNumber)
        .maybeSingle();
    return row == null ? null : InventoryItem.fromRow(row);
  }

  /// Movement columns plus both directions of the reversal_of self-relation,
  /// as the local PostgREST resolves them: `original` is the reversed movement
  /// (object or null) and `reversals` the rows reversing this one (always a
  /// list). The FK-name hint is ambiguous for a self-relation, so the column
  /// hint `!reversal_of` is used.
  static const String _movementSelect =
      'id, quantity_change, source, created_at, scan_id, reversal_of, '
      'original:reversal_of(id, quantity_change, created_at), '
      'reversals:inventory_transactions!reversal_of(id)';

  static const int movementPageSize = 20;

  /// One page of [userId]'s movements for [partNumber], newest first
  /// (created_at DESC, id DESC), starting strictly after [after]. Keyset
  /// pagination: a movement added meanwhile cannot shift or repeat rows.
  Future<MovementPage> listMovements(
    String userId,
    String partNumber, {
    MovementCursor? after,
    int limit = movementPageSize,
  }) async {
    var query = _client
        .from('inventory_transactions')
        .select(_movementSelect)
        .eq('user_id', userId)
        .eq('part_number', partNumber);
    if (after != null) {
      // Values are quoted: timestamps contain ':' and '+'.
      query = query.or(
        'created_at.lt."${after.createdAt}",'
        'and(created_at.eq."${after.createdAt}",id.lt.${after.id})',
      );
    }
    final rows = await query
        .order('created_at', ascending: false)
        .order('id', ascending: false)
        // One extra row tells whether another page exists.
        .limit(limit + 1);
    final movements = rows.map(InventoryMovement.fromRow).toList();
    final hasMore = movements.length > limit;
    final page = hasMore ? movements.sublist(0, limit) : movements;
    return MovementPage(
      movements: List.unmodifiable(page),
      next: hasMore
          ? MovementCursor(createdAt: page.last.createdAtRaw, id: page.last.id)
          : null,
    );
  }

  /// The only movement reverse_inventory_transaction will accept for
  /// [partNumber]: [userId]'s latest positive manual/scan/sorter movement
  /// with no reversal, decided on the server over the whole history (an
  /// anti-join on the reversal embed), not from a loaded page. Null if none.
  Future<InventoryMovement?> findLatestReversibleAddition(
    String userId,
    String partNumber,
  ) async {
    final rows = await _client
        .from('inventory_transactions')
        .select(_movementSelect)
        .eq('user_id', userId)
        .eq('part_number', partNumber)
        .inFilter('source', const ['manual', 'scan', 'sorter'])
        .gt('quantity_change', 0)
        .isFilter('reversals', null)
        .order('created_at', ascending: false)
        .order('id', ascending: false)
        .limit(1);
    return rows.isEmpty ? null : InventoryMovement.fromRow(rows.first);
  }

  /// The id of the movement reversing [originalId], or null if none exists.
  Future<String?> findReversalOf(String userId, String originalId) async {
    final row = await _client
        .from('inventory_transactions')
        .select('id')
        .eq('user_id', userId)
        .eq('reversal_of', originalId)
        .maybeSingle();
    return row?['id'] as String?;
  }

  /// Undoes the addition [transactionId] through
  /// public.reverse_inventory_transaction — the only write of M2.6. The
  /// server checks ownership, eligibility and balance, and is idempotent per
  /// id. Throws [ReversalException]; never retries on its own.
  Future<ReversalResult> reverseTransaction(String transactionId) async {
    final Object? result;
    try {
      result = await _client.rpc(
        'reverse_inventory_transaction',
        params: {'p_transaction_id': transactionId},
      );
    } catch (error) {
      throw ReversalException(_classifyReversal(error));
    }
    return _parseReversal(result);
  }

  static final RegExp _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
    r'[0-9a-fA-F]{12}$',
  );

  /// Exactly one row: a UUID reversal id, a non-negative integer quantity and
  /// a boolean already_reversed. Anything else is uncertain: the server
  /// answered, so the reversal may have been applied.
  static ReversalResult _parseReversal(Object? result) {
    const uncertain = ReversalException(ReversalFailure.uncertain);
    if (result is! List || result.length != 1) throw uncertain;
    final row = result.single;
    if (row is! Map) throw uncertain;
    final id = row['reversal_transaction_id'];
    final quantity = row['current_quantity'];
    final already = row['already_reversed'];
    if (id is! String || !_uuid.hasMatch(id)) throw uncertain;
    if (quantity is! int || quantity < 0) throw uncertain;
    if (already is! bool) throw uncertain;
    return ReversalResult(
      reversalTransactionId: id,
      currentQuantity: quantity,
      alreadyReversed: already,
    );
  }

  static ReversalFailure _classifyReversal(Object error) {
    if (error is AuthException) return ReversalFailure.signedOut;
    if (error is! PostgrestException) return ReversalFailure.uncertain;
    final code = error.code ?? '';
    // Non-JSON error bodies (e.g. a gateway timeout) carry only the HTTP
    // status: the database may still have committed the reversal.
    if (RegExp(r'^\d{3}$').hasMatch(code)) {
      return code == '401' || code == '403'
          ? ReversalFailure.signedOut
          : ReversalFailure.uncertain;
    }
    final message = error.message;
    if (message.contains('authentication required') ||
        code == '42501' ||
        code.startsWith('PGRST3')) {
      return ReversalFailure.signedOut;
    }
    if (message.contains('transaction not found') ||
        message.contains('transaction_id is required')) {
      return ReversalFailure.notFound;
    }
    if (message.contains('transaction cannot be reversed')) {
      return ReversalFailure.notReversible;
    }
    if (message.contains('a newer addition of this part')) {
      return ReversalFailure.newerAddition;
    }
    if (message.contains('insufficient inventory to reverse')) {
      return ReversalFailure.insufficientStock;
    }
    return ReversalFailure.rejected;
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

  /// Every catalog part (public.parts), ordered by part_number, up to
  /// [catalogLimit]. The correction picker lists and filters these locally.
  Future<List<CatalogPart>> listCatalogParts() async {
    final rows = await _client
        .from('parts')
        .select('part_number, name, image_path')
        .order('part_number', ascending: true)
        .limit(catalogLimit);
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
