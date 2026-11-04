import 'dart:async';

import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/saved_models_repository.dart';
import 'package:flutter/widgets.dart';

/// A saved-models write finished after the session it started in ended.
/// Nothing more is done with it; whether it reached the server for that
/// earlier session is not known by the app.
class StaleSessionException extends SavedModelsException {
  const StaleSessionException()
      : super('La sesión cambió mientras se completaba la operación. Revisa '
            'tus guardados.');
}

enum SavedModelsStatus { signedOut, loading, ready, unavailable, error }

/// The signed-in user's saved models and collections, shared by the model
/// detail and the «Guardados» tab. Like the other controllers, every answer
/// is tagged with the session it was requested for and dropped after a
/// sign-out or an account switch.
///
/// Each write is its own operation and re-reads the snapshot afterwards; a
/// failed organisation never undoes an earlier successful save.
class SavedModelsController extends ChangeNotifier {
  SavedModelsController({
    required SavedModelsRepository repository,
    required AuthUserSource authUserSource,
  })  : _repository = repository,
        _authUserSource = authUserSource;

  final SavedModelsRepository _repository;
  final AuthUserSource _authUserSource;

  StreamSubscription<String?>? _authSubscription;
  String? _userId;
  int _epoch = 0;
  int _requestId = 0;
  bool _disposed = false;

  SavedModelsStatus _status = SavedModelsStatus.signedOut;
  SavedModelsSnapshot _snapshot = SavedModelsSnapshot.empty;
  final Set<String> _busy = {};
  bool _refreshFailed = false;

  SavedModelsStatus get status => _status;
  SavedModelsSnapshot get snapshot => _snapshot;
  bool get isSignedIn => _userId != null;
  bool get isDemo => _repository.isDemo;
  bool get isPersistent => _repository.isPersistent;

  bool isSaved(String buildId) => _snapshot.isSaved(buildId);

  /// Advances on every change of signed-in user: a dialog or a flow that
  /// started in one session compares it to know it is still that session.
  int get sessionEpoch => _epoch;

  /// The last read after a confirmed change failed: what is shown is the
  /// earlier read plus the confirmed changes, which may not be current.
  bool get refreshFailed => _refreshFailed;

  /// A write for [key] (a build or collection id) is in flight.
  bool isBusy(String key) => _busy.contains(key);

  void start() {
    _authSubscription ??= _authUserSource.userIdChanges.listen(_switchUser);
    _switchUser(_authUserSource.currentUserId, force: true);
  }

  /// Reads the snapshot again. A failure never discards what is known: a
  /// loaded snapshot (with the confirmed changes applied to it) stays and
  /// is flagged with [refreshFailed]; only a first read that fails is an
  /// error.
  Future<void> refresh() async {
    final userId = _userId;
    if (userId == null) return;
    final epoch = _epoch;
    final requestId = ++_requestId;
    if (_status != SavedModelsStatus.ready) {
      _status = SavedModelsStatus.loading;
      _notify();
    }
    try {
      final snapshot = await _repository.load(userId);
      if (!_isCurrent(epoch, requestId)) return;
      _snapshot = snapshot;
      _status = SavedModelsStatus.ready;
      _refreshFailed = false;
    } on SavedModelsUnavailableException {
      if (!_isCurrent(epoch, requestId)) return;
      _snapshot = SavedModelsSnapshot.empty;
      _status = SavedModelsStatus.unavailable;
      _refreshFailed = false;
    } catch (_) {
      if (!_isCurrent(epoch, requestId)) return;
      if (_status == SavedModelsStatus.ready) {
        _refreshFailed = true;
      } else {
        _status = SavedModelsStatus.error;
      }
    }
    _notify();
  }

  /// Saves [buildId] in «Todos los guardados». Returns normally only when
  /// the save succeeded for the session that is still current; throws the
  /// repository's failure or a [StaleSessionException].
  Future<void> save(String buildId) => _write(
        buildId,
        (userId) => _repository.saveModel(userId, buildId),
        apply: (s) => s.savedBuildIds.contains(buildId)
            ? s
            : _snapshotWith(s, saved: [buildId, ...s.savedBuildIds]),
      );

  /// Removes [buildId] from «Todos los guardados» and from all its
  /// collections.
  Future<void> unsave(String buildId) => _write(
        buildId,
        (userId) => _repository.unsaveModel(userId, buildId),
        apply: (s) => _snapshotWith(
          s,
          saved: [
            for (final id in s.savedBuildIds)
              if (id != buildId) id
          ],
          collections: [
            for (final c in s.collections)
              _collectionWith(c, [
                for (final id in c.buildIds)
                  if (id != buildId) id
              ]),
          ],
        ),
      );

  Future<SavedCollection> createCollection(String name) async {
    late SavedCollection created;
    await _write(
      'new-collection',
      (userId) async =>
          created = await _repository.createCollection(userId, name),
      apply: (s) => s.collections.any((c) => c.id == created.id)
          ? s
          : _snapshotWith(s, collections: [...s.collections, created]),
    );
    return created;
  }

  Future<void> deleteCollection(String collectionId) => _write(
        collectionId,
        (userId) => _repository.deleteCollection(userId, collectionId),
        apply: (s) => _snapshotWith(s, collections: [
          for (final c in s.collections)
            if (c.id != collectionId) c
        ]),
      );

  Future<void> setMembership({
    required String buildId,
    required String collectionId,
    required bool member,
  }) =>
      _write(
        '$collectionId/$buildId',
        (userId) => _repository.setMembership(
          userId,
          buildId: buildId,
          collectionId: collectionId,
          member: member,
        ),
        apply: (s) => _snapshotWith(s, collections: [
          for (final c in s.collections)
            if (c.id != collectionId)
              c
            else
              _collectionWith(c, [
                if (member && !c.buildIds.contains(buildId)) buildId,
                for (final id in c.buildIds)
                  if (member || id != buildId) id,
              ]),
        ]),
      );

  /// Runs one write for the current session. Once it succeeds, its effect
  /// is applied to the snapshot right away ([apply]) and then the snapshot
  /// is read again; a failed re-read does not undo the confirmed change.
  ///
  /// If the session changes (or the controller is disposed) while the write
  /// is in flight, it ends with a [StaleSessionException]: the caller must
  /// not treat it as a success of the current session nor chain another
  /// write. Whether it reached the server for the earlier session is not
  /// known here.
  Future<void> _write(
    String key,
    Future<void> Function(String userId) operation, {
    required SavedModelsSnapshot Function(SavedModelsSnapshot) apply,
  }) async {
    final userId = _userId;
    if (userId == null) {
      throw const SavedModelsException('Inicia sesión para guardar modelos.');
    }
    if (_busy.contains(key)) {
      throw const SavedModelsException('Espera a que termine la operación.');
    }
    final epoch = _epoch;
    _busy.add(key);
    _notify();
    try {
      await operation(userId);
    } finally {
      if (epoch == _epoch) _busy.remove(key);
      _notify();
    }
    if (_disposed || epoch != _epoch) throw const StaleSessionException();
    _snapshot = apply(_snapshot);
    _notify();
    await refresh();
    // The session may also have changed while re-reading.
    if (_disposed || epoch != _epoch) throw const StaleSessionException();
  }

  static SavedModelsSnapshot _snapshotWith(
    SavedModelsSnapshot s, {
    List<String>? saved,
    List<SavedCollection>? collections,
  }) =>
      SavedModelsSnapshot(
        savedBuildIds: List.unmodifiable(saved ?? s.savedBuildIds),
        collections: List.unmodifiable(collections ?? s.collections),
      );

  static SavedCollection _collectionWith(
          SavedCollection c, List<String> buildIds) =>
      SavedCollection(
          id: c.id, name: c.name, buildIds: List.unmodifiable(buildIds));

  void _switchUser(String? userId, {bool force = false}) {
    if (!force && userId == _userId) return;
    _userId = userId;
    _epoch++;
    _snapshot = SavedModelsSnapshot.empty;
    _refreshFailed = false;
    _busy.clear();
    if (userId == null) {
      _status = SavedModelsStatus.signedOut;
      _notify();
    } else {
      _status = SavedModelsStatus.loading;
      refresh();
    }
  }

  bool _isCurrent(int epoch, int requestId) =>
      !_disposed && epoch == _epoch && requestId == _requestId;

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

/// Makes the app's [SavedModelsController] reachable from any tab.
class SavedModelsScope extends InheritedWidget {
  const SavedModelsScope({
    super.key,
    required this.controller,
    required super.child,
  });

  final SavedModelsController controller;

  static SavedModelsController? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<SavedModelsScope>()?.controller;

  @override
  bool updateShouldNotify(SavedModelsScope oldWidget) =>
      controller != oldWidget.controller;
}
