import 'package:supabase_flutter/supabase_flutter.dart';

/// Who is signed in right now, and when that changes. Kept as a tiny seam so
/// user-scoped screens can be tested without initializing Supabase.
class AuthUserSource {
  AuthUserSource({SupabaseClient? client})
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  /// The signed-in user's id (auth.users.id), or null without a session.
  String? get currentUserId => _client.auth.currentUser?.id;

  /// Emits the signed-in user's id (null after sign-out) on every auth event.
  Stream<String?> get userIdChanges =>
      _client.auth.onAuthStateChange.map((state) => state.session?.user.id);
}
