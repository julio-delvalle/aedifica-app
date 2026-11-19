import 'package:camera_test_app/data/supabase_saved_models_repository.dart';
import 'package:uuid/uuid.dart';

/// A personal collection of saved models. «Todos los guardados» is not one of these: it is
/// the set of every saved model, see [SavedModelsSnapshot.savedBuildIds].
class SavedCollection {
  const SavedCollection({
    required this.id,
    required this.name,
    required this.buildIds,
  });

  final String id;
  final String name;

  /// builds.id of its members, each also in [SavedModelsSnapshot.savedBuildIds].
  final List<String> buildIds;
}

/// Everything one user has saved: the models in «Todos los guardados» (most recent first)
/// and their personal collections.
class SavedModelsSnapshot {
  const SavedModelsSnapshot({
    required this.savedBuildIds,
    required this.collections,
  });

  static const empty = SavedModelsSnapshot(savedBuildIds: [], collections: []);

  final List<String> savedBuildIds;
  final List<SavedCollection> collections;

  bool isSaved(String buildId) => savedBuildIds.contains(buildId);

  Set<String> collectionsOf(String buildId) => {
        for (final collection in collections)
          if (collection.buildIds.contains(buildId)) collection.id,
      };
}

/// The backend for saved models and collections is not connected yet.
class SavedModelsUnavailableException implements Exception {
  const SavedModelsUnavailableException();

  String get message =>
      'Guardados todavía no está conectado a tu cuenta. No se guardó nada.';

  @override
  String toString() => 'SavedModelsUnavailableException';
}

/// A user-facing failure of a saved-models operation.
class SavedModelsException implements Exception {
  const SavedModelsException(this.message);
  final String message;

  @override
  String toString() => 'SavedModelsException($message)';
}

/// Saved models («Todos los guardados») and personal collections of the signed-in user.
///
/// Contract (see docs/ui-backend-handoff.md): every operation is scoped to
/// [userId]; saving is idempotent (one row per user/model); a model can be
/// in several collections; membership requires the model to be saved;
/// unsaving removes its memberships; deleting a collection keeps its models
/// saved. Collections are private: nothing is ever published.
abstract class SavedModelsRepository {
  /// False when nothing is written to the user's account (unconnected or
  /// explicit demo), so the UI never presents it as persisted.
  bool get isPersistent;

  /// True for the explicit, in-memory demonstration mode.
  bool get isDemo;

  Future<SavedModelsSnapshot> load(String userId);

  /// Adds [buildId] to «Todos los guardados». Saving an already saved model succeeds.
  Future<void> saveModel(String userId, String buildId);

  /// Removes [buildId] from «Todos los guardados» and from every collection.
  Future<void> unsaveModel(String userId, String buildId);

  /// [name] is trimmed and must not be blank.
  Future<SavedCollection> createCollection(String userId, String name);

  /// Deletes the collection; its models stay saved.
  Future<void> deleteCollection(String userId, String collectionId);

  /// Adds or removes a saved [buildId] from a collection.
  Future<void> setMembership(
    String userId, {
    required String buildId,
    required String collectionId,
    required bool member,
  });

  /// The repository the app uses: the user's account in Supabase, unless
  /// the explicit demo is enabled with --dart-define=AEDIFICA_SAVED_DEMO=true.
  factory SavedModelsRepository.fromEnvironment() {
    const demo = bool.fromEnvironment('AEDIFICA_SAVED_DEMO');
    return demo
        ? InMemorySavedModelsRepository(demo: true)
        : SupabaseSavedModelsRepository();
  }
}

/// A backend that is not connected: every call fails with
/// [SavedModelsUnavailableException], so nothing is ever shown as saved.
/// The app no longer uses it (see [SavedModelsRepository.fromEnvironment]);
/// it keeps the «no conectado» state of the UI testable.
class UnconnectedSavedModelsRepository implements SavedModelsRepository {
  const UnconnectedSavedModelsRepository();

  @override
  bool get isPersistent => false;

  @override
  bool get isDemo => false;

  Never _unavailable() => throw const SavedModelsUnavailableException();

  @override
  Future<SavedModelsSnapshot> load(String userId) async => _unavailable();

  @override
  Future<void> saveModel(String userId, String buildId) async => _unavailable();

  @override
  Future<void> unsaveModel(String userId, String buildId) async =>
      _unavailable();

  @override
  Future<SavedCollection> createCollection(String userId, String name) async =>
      _unavailable();

  @override
  Future<void> deleteCollection(String userId, String collectionId) async =>
      _unavailable();

  @override
  Future<void> setMembership(
    String userId, {
    required String buildId,
    required String collectionId,
    required bool member,
  }) async =>
      _unavailable();
}

/// Follows the contract in memory. Only for tests and the explicit demo
/// mode ([demo] true): it is lost when the app closes and never reaches the
/// user's account.
class InMemorySavedModelsRepository implements SavedModelsRepository {
  InMemorySavedModelsRepository({this.demo = false});

  final bool demo;
  final Map<String, List<String>> _saved = {};
  final Map<String, List<_MutableCollection>> _collections = {};

  @override
  bool get isPersistent => false;

  @override
  bool get isDemo => demo;

  @override
  Future<SavedModelsSnapshot> load(String userId) async {
    return SavedModelsSnapshot(
      savedBuildIds: List.unmodifiable(_saved[userId] ?? const []),
      collections: List.unmodifiable([
        for (final c in _collections[userId] ?? const <_MutableCollection>[])
          SavedCollection(
            id: c.id,
            name: c.name,
            buildIds: List.unmodifiable(c.buildIds),
          ),
      ]),
    );
  }

  @override
  Future<void> saveModel(String userId, String buildId) async {
    final saved = _saved.putIfAbsent(userId, () => []);
    if (!saved.contains(buildId)) saved.insert(0, buildId);
  }

  @override
  Future<void> unsaveModel(String userId, String buildId) async {
    _saved[userId]?.remove(buildId);
    for (final c in _collections[userId] ?? const <_MutableCollection>[]) {
      c.buildIds.remove(buildId);
    }
  }

  @override
  Future<SavedCollection> createCollection(String userId, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) {
      throw const SavedModelsException('Escribe un nombre para la colección.');
    }
    final list = _collections.putIfAbsent(userId, () => []);
    if (list.any((c) => c.name.toLowerCase() == trimmed.toLowerCase())) {
      throw const SavedModelsException(
          'Ya tienes una colección con ese nombre.');
    }
    final created = _MutableCollection(const Uuid().v4(), trimmed);
    list.add(created);
    return SavedCollection(id: created.id, name: created.name, buildIds: []);
  }

  @override
  Future<void> deleteCollection(String userId, String collectionId) async {
    _collections[userId]?.removeWhere((c) => c.id == collectionId);
  }

  @override
  Future<void> setMembership(
    String userId, {
    required String buildId,
    required String collectionId,
    required bool member,
  }) async {
    final collection = (_collections[userId] ?? const <_MutableCollection>[])
        .where((c) => c.id == collectionId)
        .firstOrNull;
    if (collection == null) {
      throw const SavedModelsException('La colección ya no existe.');
    }
    if (member) {
      if (!(_saved[userId]?.contains(buildId) ?? false)) {
        throw const SavedModelsException('Guarda el modelo primero.');
      }
      if (!collection.buildIds.contains(buildId)) {
        collection.buildIds.insert(0, buildId);
      }
    } else {
      collection.buildIds.remove(buildId);
    }
  }
}

class _MutableCollection {
  _MutableCollection(this.id, this.name);
  final String id;
  final String name;
  final List<String> buildIds = [];
}
