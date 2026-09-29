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

/// Read-only access to the signed-in user's inventory. Uses the app's normal
/// (publishable-key) client, so the user_inventory_select_own RLS policy is
/// what limits rows to the caller; the explicit user_id filter only keeps the
/// query honest about whose inventory it asks for. Balances are never written
/// from here — they change only through the inventory RPCs.
class InventoryRepository {
  InventoryRepository({SupabaseClient? client})
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  static const String _inventorySelect =
      'part_number, quantity, parts(name, image_path)';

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
}
