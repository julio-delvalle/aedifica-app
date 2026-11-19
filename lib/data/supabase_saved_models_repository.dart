import 'dart:async';

import 'package:camera_test_app/data/saved_models_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Saved models and private collections stored in Supabase
/// (public.saved_builds, public.collections, public.collection_builds;
/// migration 11).
///
/// Uses the app's normal (publishable-key) client: RLS limits every row to
/// auth.uid() and composite foreign keys keep a membership's collection and
/// saved model with the same owner. The [userId] each call receives must be
/// the signed-in user; it is checked before every request, and the snapshot
/// names the user it was read for, but the server stays the authority.
///
/// Only expected failures become a [SavedModelsException] with a Spanish
/// message; server text, SQL details and tokens are never passed through.
class SupabaseSavedModelsRepository implements SavedModelsRepository {
  /// [client] defaults to `Supabase.instance.client`, read on first use so
  /// that building the repository needs no initialized Supabase.
  /// [requestTimeout] bounds each request: without it a request with no
  /// network can wait for the platform's own timeout (about a minute on
  /// iOS). A write that times out may still reach the server, so it is
  /// reported as unconfirmed, never as a success or a clean failure.
  SupabaseSavedModelsRepository({
    SupabaseClient? client,
    this.requestTimeout = defaultRequestTimeout,
  }) : _override = client;

  static const Duration defaultRequestTimeout = Duration(seconds: 15);

  final SupabaseClient? _override;
  final Duration requestTimeout;

  Future<T> _send<T>(Future<T> request) => request.timeout(requestTimeout);

  SupabaseClient get _client => _override ?? Supabase.instance.client;

  /// collections_name_length, counted like PostgreSQL's char_length (code
  /// points), not UTF-16 units.
  static const int maxCollectionNameLength = 60;

  static const _signedOut =
      SavedModelsException('Inicia sesión para guardar modelos.');
  static const _sessionChanged = SavedModelsException(
      'Tu sesión cambió o expiró. Vuelve a iniciar sesión e inténtalo de '
      'nuevo.');
  static const _uncertain = SavedModelsException(
      'No se pudo confirmar el cambio. Revisa tu conexión y tus guardados.');
  static const _rejected = SavedModelsException(
      'No se pudo completar la operación. Inténtalo de nuevo.');
  static const _unreadable =
      SavedModelsException('No se pudieron leer tus guardados.');
  static const _blankName =
      SavedModelsException('Escribe un nombre para la colección.');
  static const _longName = SavedModelsException(
      'El nombre puede tener hasta $maxCollectionNameLength caracteres.');
  static const _duplicateName =
      SavedModelsException('Ya tienes una colección con ese nombre.');
  static const _collectionGone =
      SavedModelsException('La colección ya no existe.');
  static const _notSaved = SavedModelsException('Guarda el modelo primero.');
  static const _buildGone =
      SavedModelsException('Este modelo ya no está disponible.');

  @override
  bool get isPersistent => true;

  @override
  bool get isDemo => false;

  /// One call to public.saved_models_snapshot(): a single statement, so the
  /// saved models and the collections are read from the same database
  /// snapshot, and a single jsonb value, so PostgREST's max_rows cannot cut
  /// it short.
  @override
  Future<SavedModelsSnapshot> load(String userId) async {
    _requireSession(userId);
    final Object? result;
    try {
      result = await _send(_client.rpc('saved_models_snapshot'));
    } catch (error) {
      throw _classify(error, write: false);
    }
    return _parseSnapshot(result, userId);
  }

  /// INSERT ... ON CONFLICT DO NOTHING: saving again keeps the existing row
  /// and its created_at. An empty answer (the row already existed) is only
  /// a success once the row is read back.
  @override
  Future<void> saveModel(String userId, String buildId) async {
    _requireSession(userId);
    final List<Map<String, dynamic>> rows;
    try {
      rows = await _send(_client.from('saved_builds').upsert(
        {'user_id': userId, 'build_id': buildId},
        onConflict: 'user_id,build_id',
        ignoreDuplicates: true,
      ).select('user_id, build_id'));
    } catch (error) {
      throw _classify(error, onForeignKey: (_) => _buildGone);
    }
    if (rows.isNotEmpty) {
      _expectRow(rows, {'user_id': userId, 'build_id': buildId});
      return;
    }
    await _confirmExists(
        userId, 'saved_builds', {'user_id': userId, 'build_id': buildId});
  }

  /// Deleting the saved_builds row removes its memberships in the same
  /// statement (ON DELETE CASCADE). Unsaving a model that is not saved
  /// succeeds: afterwards it is not saved either way.
  @override
  Future<void> unsaveModel(String userId, String buildId) async {
    _requireSession(userId);
    try {
      await _send(_client
          .from('saved_builds')
          .delete()
          .eq('user_id', userId)
          .eq('build_id', buildId));
    } catch (error) {
      throw _classify(error);
    }
  }

  @override
  Future<SavedCollection> createCollection(String userId, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw _blankName;
    if (trimmed.runes.length > maxCollectionNameLength) throw _longName;
    _requireSession(userId);
    final List<Map<String, dynamic>> rows;
    try {
      rows = await _send(_client.from('collections').insert(
          {'user_id': userId, 'name': trimmed}).select('id, user_id, name'));
    } catch (error) {
      throw _classify(
        error,
        onUnique: (_) => _duplicateName,
        onCheck: (message) => message.contains('collections_name_length')
            ? _longName
            : _blankName,
      );
    }
    final row = _expectRow(rows, {'user_id': userId});
    final id = row['id'];
    final storedName = row['name'];
    if (id is! String || storedName is! String) throw _uncertain;
    return SavedCollection(id: id, name: storedName, buildIds: const []);
  }

  /// Its memberships go with it (ON DELETE CASCADE); the models stay saved.
  /// Deleting a collection that no longer exists succeeds.
  @override
  Future<void> deleteCollection(String userId, String collectionId) async {
    _requireSession(userId);
    try {
      await _send(_client
          .from('collections')
          .delete()
          .eq('user_id', userId)
          .eq('id', collectionId));
    } catch (error) {
      throw _classify(error);
    }
  }

  @override
  Future<void> setMembership(
    String userId, {
    required String buildId,
    required String collectionId,
    required bool member,
  }) async {
    _requireSession(userId);
    final key = {
      'user_id': userId,
      'collection_id': collectionId,
      'build_id': buildId,
    };
    if (!member) {
      try {
        await _send(_client
            .from('collection_builds')
            .delete()
            .eq('user_id', userId)
            .eq('collection_id', collectionId)
            .eq('build_id', buildId));
      } catch (error) {
        throw _classify(error);
      }
      return;
    }
    final List<Map<String, dynamic>> rows;
    try {
      rows = await _send(_client
          .from('collection_builds')
          .upsert(
            key,
            onConflict: 'user_id,collection_id,build_id',
            ignoreDuplicates: true,
          )
          .select('user_id, collection_id, build_id'));
    } catch (error) {
      // Another user's collection fails the same composite FK as a deleted
      // one, so nothing tells the two apart.
      throw _classify(
        error,
        onForeignKey: (message) =>
            message.contains('collection_builds_saved_build_fkey')
                ? _notSaved
                : _collectionGone,
      );
    }
    if (rows.isNotEmpty) {
      _expectRow(rows, key);
      return;
    }
    await _confirmExists(userId, 'collection_builds', key);
  }

  /// The client must hold a session for [userId] before anything is sent.
  void _requireSession(String userId) {
    final current = _client.auth.currentSession?.user.id;
    if (current == null) throw _signedOut;
    if (current != userId) throw _sessionChanged;
  }

  /// The single row a write returned, carrying exactly [expected].
  static Map<String, dynamic> _expectRow(
    List<Map<String, dynamic>> rows,
    Map<String, String> expected,
  ) {
    if (rows.length != 1) throw _uncertain;
    final row = rows.single;
    for (final entry in expected.entries) {
      if (row[entry.key] != entry.value) throw _uncertain;
    }
    return row;
  }

  /// After an ignore-duplicates insert that returned nothing: success only
  /// if the caller's row is really there. The session may have changed while
  /// waiting for that answer, so it is checked again before this request.
  Future<void> _confirmExists(
    String userId,
    String table,
    Map<String, String> key,
  ) async {
    _requireSession(userId);
    final List<Map<String, dynamic>> rows;
    try {
      var query = _client.from(table).select(key.keys.join(', '));
      for (final entry in key.entries) {
        query = query.eq(entry.key, entry.value);
      }
      rows = await _send(query.limit(2));
    } catch (error) {
      throw _classify(error);
    }
    _expectRow(rows, key);
  }

  static final RegExp _uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
    r'[0-9a-fA-F]{12}$',
  );

  /// {user_id, saved: [uuid], collections: [{id, name, build_ids: [uuid]}]}
  /// for [userId] exactly; anything else is not shown as the user's data.
  static SavedModelsSnapshot _parseSnapshot(Object? result, String userId) {
    if (result is! Map) throw _unreadable;
    if (result['user_id'] != userId) throw _sessionChanged;
    final saved = _uuidList(result['saved']);
    final collections = result['collections'];
    if (collections is! List) throw _unreadable;
    return SavedModelsSnapshot(
      savedBuildIds: saved,
      collections: List.unmodifiable([
        for (final c in collections)
          if (c is Map &&
              c['id'] is String &&
              _uuid.hasMatch(c['id'] as String) &&
              c['name'] is String)
            SavedCollection(
              id: c['id'] as String,
              name: c['name'] as String,
              buildIds: _uuidList(c['build_ids']),
            )
          else
            throw _unreadable,
      ]),
    );
  }

  static List<String> _uuidList(Object? value) {
    if (value is! List) throw _unreadable;
    return List.unmodifiable([
      for (final id in value)
        if (id is String && _uuid.hasMatch(id)) id else throw _unreadable,
    ]);
  }

  /// Maps a failed request to what the user is told. A PostgREST error
  /// answer means the statement was rolled back; no usable answer (network,
  /// timeout, a gateway status) means a write may or may not have been
  /// applied, which is said as such and never as a success.
  static SavedModelsException _classify(
    Object error, {
    bool write = true,
    SavedModelsException Function(String message)? onUnique,
    SavedModelsException Function(String message)? onCheck,
    SavedModelsException Function(String message)? onForeignKey,
  }) {
    if (error is SavedModelsException) return error;
    if (error is AuthException) return _sessionChanged;
    if (error is! PostgrestException) return write ? _uncertain : _unreadable;
    final code = error.code ?? '';
    if (RegExp(r'^\d{3}$').hasMatch(code)) {
      if (code == '401' || code == '403') return _sessionChanged;
      return write ? _uncertain : _unreadable;
    }
    if (code == '42501' ||
        code.startsWith('PGRST3') ||
        error.message.contains('authentication required')) {
      return _sessionChanged;
    }
    final message = error.message;
    final mapped = switch (code) {
      '23505' => onUnique?.call(message),
      '23514' => onCheck?.call(message),
      '23503' => onForeignKey?.call(message),
      _ => null,
    };
    return mapped ?? (write ? _rejected : _unreadable);
  }
}
