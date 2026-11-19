// SupabaseSavedModelsRepository against a LOCAL Supabase with real,
// signed-in users (publishable key + user JWTs, never the service role).
// Skipped unless configured. Run it on the isolated aedifica-saved stack
// (docs/ui-backend-handoff.md §2 «Pruebas»), which sets the variables below
// without printing the key:
//
//   bash supabase/tests/saved_local_stack.sh integration
//
// Variables: AEDIFICA_IT_SUPABASE_URL (local API), AEDIFICA_IT_SUPABASE_KEY
// (local publishable key) and, optionally, AEDIFICA_IT_DB_CONTAINER.
//
// With AEDIFICA_IT_DB_CONTAINER, the database container is used as the
// table owner only for fixtures (a 1100-model snapshot) and to delete the
// throwaway users at the end; every assertion goes through the API.

import 'dart:io';
import 'dart:math';

import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/saved_models_repository.dart';
import 'package:camera_test_app/data/supabase_saved_models_repository.dart';
import 'package:camera_test_app/ui/saved/saved_models_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

final _env = Platform.environment;
final _url = _env['AEDIFICA_IT_SUPABASE_URL'] ?? '';
final _key = _env['AEDIFICA_IT_SUPABASE_KEY'] ?? '';
final _container = _env['AEDIFICA_IT_DB_CONTAINER'] ?? '';

/// Null when the test may run; otherwise why it is skipped.
String? get _skip {
  if (_url.isEmpty || _key.isEmpty) {
    return 'set AEDIFICA_IT_SUPABASE_URL and AEDIFICA_IT_SUPABASE_KEY';
  }
  final host = Uri.parse(_url).host;
  if (host != '127.0.0.1' && host != 'localhost') {
    return 'only a local Supabase is accepted';
  }
  return null;
}

SupabaseClient newClient() => SupabaseClient(_url, _key,
    authOptions: const AuthClientOptions(
        autoRefreshToken: false, authFlowType: AuthFlowType.implicit));

Future<ProcessResult> psql(String sql) async {
  final result = await Process.run('docker', [
    'exec', '-i', _container, //
    'psql', '-U', 'postgres', '-d', 'postgres', '-At', '-q',
    '-v', 'ON_ERROR_STOP=1', '-c', sql,
  ]);
  if (result.exitCode != 0) {
    throw StateError('psql failed (exit ${result.exitCode})');
  }
  return result;
}

Future<String> messageOf(Future<Object?> future) async {
  try {
    await future;
  } on SavedModelsException catch (error) {
    return error.message;
  }
  fail('expected a SavedModelsException');
}

/// Waits until [controller] is in [status] (auth events are asynchronous).
Future<void> until(
    SavedModelsController controller, bool Function() done) async {
  for (var i = 0; i < 100 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
  expect(done(), isTrue, reason: 'controller status ${controller.status}');
}

void main() {
  final run = Random.secure().nextInt(1 << 32).toRadixString(16);
  final password = 'pw-${Random.secure().nextInt(1 << 32)}-$run';
  final emailA = 'saved-it-a-$run@example.test';
  final emailB = 'saved-it-b-$run@example.test';

  late SupabaseClient clientA;
  late SupabaseClient clientB;
  late String userA;
  late String userB;
  late List<String> builds;
  final toDispose = <SupabaseClient>[];

  Future<SupabaseClient> signedIn(String email) async {
    final client = newClient();
    toDispose.add(client);
    await client.auth.signInWithPassword(email: email, password: password);
    return client;
  }

  setUpAll(() async {
    if (_skip != null) return;
    clientA = newClient();
    clientB = newClient();
    toDispose.addAll([clientA, clientB]);
    userA =
        (await clientA.auth.signUp(email: emailA, password: password)).user!.id;
    userB =
        (await clientB.auth.signUp(email: emailB, password: password)).user!.id;
    expect(clientA.auth.currentSession, isNotNull,
        reason: 'local sign-up must not require e-mail confirmation');
    final rows = await clientA
        .from('builds')
        .select('id')
        .not('legacy_id', 'is', null)
        .order('legacy_id', ascending: true)
        .limit(4);
    builds = [for (final row in rows) row['id'] as String];
    expect(builds, hasLength(4));
  });

  tearDownAll(() async {
    if (_skip != null) return;
    for (final client in toDispose) {
      await client.dispose();
    }
    if (_container.isNotEmpty) {
      await psql(
          "delete from auth.users where email in ('$emailA', '$emailB');");
    }
  });

  test('saved models and collections persist per account', () async {
    final a = SupabaseSavedModelsRepository(client: clientA);
    final b = SupabaseSavedModelsRepository(client: clientB);
    final [b1, b2, b3, _] = builds;

    expect((await a.load(userA)).savedBuildIds, isEmpty);

    // Saving: newest first, idempotent, created_at kept.
    await a.saveModel(userA, b1);
    await a.saveModel(userA, b2);
    await a.saveModel(userA, b1);
    expect((await a.load(userA)).savedBuildIds, [b2, b1],
        reason: 'saving b1 again neither duplicates nor reorders it');

    // Collections.
    final casa = await a.createCollection(userA, '  Casa ');
    expect(casa.name, 'Casa');
    final jardin = await a.createCollection(userA, 'Jardín');
    expect(await messageOf(a.createCollection(userA, 'CASA')),
        'Ya tienes una colección con ese nombre.');
    expect(await messageOf(a.createCollection(userA, 'JARDÍN')),
        'Ya tienes una colección con ese nombre.');
    expect(await messageOf(a.createCollection(userA, '   ')),
        'Escribe un nombre para la colección.');
    final long = await a.createCollection(userA, 'ñ' * 60);
    expect(long.name.runes.length, 60);

    // Memberships, several per model, idempotent.
    await a.setMembership(userA,
        buildId: b1, collectionId: casa.id, member: true);
    await a.setMembership(userA,
        buildId: b1, collectionId: jardin.id, member: true);
    await a.setMembership(userA,
        buildId: b1, collectionId: casa.id, member: true);
    await a.setMembership(userA,
        buildId: b2, collectionId: casa.id, member: true);
    expect(
        await messageOf(a.setMembership(userA,
            buildId: b3, collectionId: casa.id, member: true)),
        'Guarda el modelo primero.');

    var snapshot = await a.load(userA);
    expect(
        snapshot.collections.map((c) => c.name), ['Casa', 'Jardín', 'ñ' * 60]);
    expect(snapshot.collections[0].buildIds, [b2, b1]);
    expect(snapshot.collections[1].buildIds, [b1]);
    expect(snapshot.collectionsOf(b1), {casa.id, jardin.id});

    // B sees nothing of A and cannot touch it, even knowing the ids.
    expect((await b.load(userB)).savedBuildIds, isEmpty);
    expect((await b.load(userB)).collections, isEmpty);
    await b.saveModel(userB, b1);
    expect(
        await messageOf(b.setMembership(userB,
            buildId: b1, collectionId: casa.id, member: true)),
        'La colección ya no existe.');
    await b.deleteCollection(userB, casa.id);
    await b.unsaveModel(userB, b2);
    await b.setMembership(userB,
        buildId: b1, collectionId: casa.id, member: false);
    final bCasa = await b.createCollection(userB, 'Casa');
    expect(bCasa.id, isNot(casa.id));
    // A repository for one user refuses to send for another.
    expect(await messageOf(b.load(userA)), contains('Tu sesión cambió'));
    expect(
        await messageOf(b.saveModel(userA, b3)), contains('Tu sesión cambió'));

    // A, from a brand-new client and session: everything is still there.
    final a2 = SupabaseSavedModelsRepository(client: await signedIn(emailA));
    snapshot = await a2.load(userA);
    expect(snapshot.savedBuildIds, [b2, b1]);
    expect(
        snapshot.collections.map((c) => c.id), [casa.id, jardin.id, long.id]);
    expect(snapshot.collections[0].buildIds, [b2, b1]);

    // Unsaving removes its memberships; the collections stay.
    await a2.unsaveModel(userA, b1);
    snapshot = await a2.load(userA);
    expect(snapshot.savedBuildIds, [b2]);
    expect(snapshot.collections[0].buildIds, [b2]);
    expect(snapshot.collections[1].buildIds, isEmpty);

    // Deleting a collection keeps its models saved.
    await a2.deleteCollection(userA, casa.id);
    snapshot = await a2.load(userA);
    expect(snapshot.collections.map((c) => c.id), [jardin.id, long.id]);
    expect(snapshot.savedBuildIds, [b2]);
    await a2.deleteCollection(userA, casa.id); // already gone: still fine

    // B's data was never affected by A.
    final bSnapshot = await b.load(userB);
    expect(bSnapshot.savedBuildIds, [b1]);
    expect(bSnapshot.collections.single.id, bCasa.id);
  }, skip: _skip);

  test('organising can fail without undoing the save', () async {
    final a = SupabaseSavedModelsRepository(client: clientA);
    final [_, _, b3, _] = builds;
    final temp = await a.createCollection(userA, 'Temporal');
    await a.deleteCollection(userA, temp.id);
    await a.saveModel(userA, b3);
    expect(
        await messageOf(a.setMembership(userA,
            buildId: b3, collectionId: temp.id, member: true)),
        'La colección ya no existe.');
    final reread =
        SupabaseSavedModelsRepository(client: await signedIn(emailA));
    expect((await reread.load(userA)).isSaved(b3), isTrue);
  }, skip: _skip);

  test('the controller follows the account and drops the other one', () async {
    final client = await signedIn(emailA);
    final controller = SavedModelsController(
      repository: SupabaseSavedModelsRepository(client: client),
      authUserSource: AuthUserSource(client: client),
    )..start();
    addTearDown(controller.dispose);
    await until(controller, () => controller.status == SavedModelsStatus.ready);
    final [_, _, _, b4] = builds;
    expect(controller.isPersistent, isTrue);
    expect(controller.isDemo, isFalse);

    await controller.save(b4);
    expect(controller.isSaved(b4), isTrue);
    expect(controller.refreshFailed, isFalse);

    // A write in flight while the account changes ends stale and is never
    // shown for the new account.
    final pending = controller.save(builds[0]);
    final switched = client.auth.signOut().then((_) =>
        client.auth.signInWithPassword(email: emailB, password: password));
    await expectLater(pending, throwsA(isA<SavedModelsException>()));
    await switched;
    await until(
        controller,
        () =>
            controller.status == SavedModelsStatus.ready &&
            client.auth.currentUser?.id == userB);
    expect(controller.isSaved(b4), isFalse, reason: 'A\'s b4 is not B\'s');
    expect(controller.snapshot.collections.map((c) => c.name), ['Casa']);

    await client.auth.signOut();
    await until(
        controller, () => controller.status == SavedModelsStatus.signedOut);
    expect(controller.snapshot.savedBuildIds, isEmpty);

    // Back as A, from the server.
    await client.auth.signInWithPassword(email: emailA, password: password);
    await until(controller, () => controller.status == SavedModelsStatus.ready);
    expect(controller.isSaved(b4), isTrue);
  }, skip: _skip);

  test('a large snapshot is complete (beyond PostgREST max_rows)', () async {
    const count = 1100;
    final prefix = 'saved-it-$run-';
    await psql('''
      insert into public.builds (name)
      select '$prefix' || lpad(g::text, 5, '0') from generate_series(1, $count) g;
      insert into public.saved_builds (user_id, build_id, created_at)
      select '$userA', id, now() + make_interval(secs => row_number() over (order by name))
      from public.builds where name like '$prefix%';
    ''');
    try {
      final a = SupabaseSavedModelsRepository(client: clientA);
      final saved = (await a.load(userA)).savedBuildIds;
      final expected = await psql(
          "select count(*) from public.saved_builds where user_id = '$userA';");
      expect(saved, hasLength(int.parse((expected.stdout as String).trim())));
      expect(saved.length, greaterThan(count));
      expect(saved.toSet(), hasLength(saved.length));
      final newest = await psql(
          "select id from public.builds where name = '$prefix${'$count'.padLeft(5, '0')}';");
      expect(saved.first, (newest.stdout as String).trim());
    } finally {
      await psql("delete from public.builds where name like '$prefix%';");
    }
  },
      skip: _skip ??
          (_container.isEmpty
              ? 'set AEDIFICA_IT_DB_CONTAINER for fixtures'
              : null));
}
