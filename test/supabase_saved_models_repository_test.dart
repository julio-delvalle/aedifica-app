// SupabaseSavedModelsRepository over a fake HTTP server: the requests it
// sends, how it reads answers and how it reports failures. These tests do
// not prove persistence or RLS; that is the job of
// supabase/tests/saved_collections_test.sql and
// test/integration/saved_models_supabase_test.dart (local Supabase).

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/saved_models_repository.dart';
import 'package:camera_test_app/data/supabase_saved_models_repository.dart';
import 'package:camera_test_app/ui/saved/saved_models_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const userA = 'aaaaaaaa-0000-4000-8000-000000000001';
const userB = 'bbbbbbbb-0000-4000-8000-000000000002';
const build1 = '11111111-0000-4000-8000-000000000001';
const build2 = '11111111-0000-4000-8000-000000000002';
const coll1 = 'cccccccc-0000-4000-8000-000000000001';

typedef Handler = Future<http.Response> Function(http.Request request);

/// A publishable-key client whose HTTP traffic is served by [handler]
/// (token auto-refresh off, see inventory_adjust_test.dart).
SupabaseClient fakeClient(Handler handler) => SupabaseClient(
      'https://example.supabase.co',
      'test-publishable-key',
      httpClient: MockClient(handler),
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

/// Puts a session for [userId] on [client] without any network call.
Future<void> signIn(SupabaseClient client, String userId) {
  String part(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  final exp = DateTime.now().add(const Duration(hours: 1));
  final token = '${part({'alg': 'HS256', 'typ': 'JWT'})}.'
      '${part({
        'sub': userId,
        'role': 'authenticated',
        'exp': exp.millisecondsSinceEpoch ~/ 1000,
      })}.signature';
  return client.auth.setInitialSession(jsonEncode({
    'access_token': token,
    'token_type': 'bearer',
    'expires_in': 3600,
    'refresh_token': 'refresh',
    'user': {
      'id': userId,
      'aud': 'authenticated',
      'app_metadata': {},
      'user_metadata': {},
      'created_at': '2026-11-17T00:00:00Z',
    },
  }));
}

/// The user whose access token authorised [request].
String subOf(http.Request request) {
  final token = request.headers['Authorization']!.substring('Bearer '.length);
  final payload = base64Url.normalize(token.split('.')[1]);
  return (jsonDecode(utf8.decode(base64Url.decode(payload))) as Map)['sub']
      as String;
}

http.Response json(http.Request request, Object? body, {int status = 200}) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json; charset=utf-8'},
        request: request);

http.Response pgError(http.Request request, String code, String message,
        {int status = 400}) =>
    json(request, {'code': code, 'message': message, 'details': null},
        status: status);

String snapshotOf(String userId,
        {List<String> saved = const [],
        List<Map<String, Object>> collections = const []}) =>
    jsonEncode({'user_id': userId, 'saved': saved, 'collections': collections});

class Recorder {
  Recorder(this.respond);

  Handler respond;
  final List<http.Request> requests = [];

  Future<http.Response> call(http.Request request) {
    requests.add(request);
    return respond(request);
  }

  List<http.Request> get rest =>
      requests.where((r) => r.url.path.startsWith('/rest/')).toList();
}

Future<SavedModelsException> failure(Future<Object?> future) async {
  try {
    await future;
  } on SavedModelsException catch (error) {
    return error;
  }
  fail('expected a SavedModelsException');
}

void main() {
  late Recorder server;
  late SupabaseClient client;
  late SupabaseSavedModelsRepository repository;

  setUp(() async {
    server = Recorder((r) async => json(r, []));
    client = fakeClient(server.call);
    repository = SupabaseSavedModelsRepository(client: client);
    await signIn(client, userA);
  });

  tearDown(() => client.dispose());

  test('is persistent and not a demo', () {
    expect(repository.isPersistent, isTrue);
    expect(repository.isDemo, isFalse);
  });

  group('load', () {
    test('one RPC call, parsed in the server order', () async {
      server.respond = (r) async => http.Response(
          snapshotOf(userA, saved: [
            build2,
            build1
          ], collections: [
            {
              'id': coll1,
              'name': 'Casa',
              'build_ids': [build1]
            },
          ]),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
          request: r);
      final snapshot = await repository.load(userA);
      expect(server.rest, hasLength(1));
      expect(server.rest.single.url.path, '/rest/v1/rpc/saved_models_snapshot');
      expect(server.rest.single.method, 'POST');
      expect(
          server.rest.single.headers['Authorization'], startsWith('Bearer '));
      expect(snapshot.savedBuildIds, [build2, build1]);
      expect(snapshot.collections.single.id, coll1);
      expect(snapshot.collections.single.name, 'Casa');
      expect(snapshot.collections.single.buildIds, [build1]);
    });

    test('a snapshot of another user is never returned', () async {
      server.respond = (r) async => http.Response(
          snapshotOf(userB, saved: [build1]), 200,
          headers: {'content-type': 'application/json; charset=utf-8'},
          request: r);
      final error = await failure(repository.load(userA));
      expect(error.message, contains('Tu sesión cambió'));
    });

    test('malformed answers are failures, not an empty snapshot', () async {
      for (final body in [
        'null',
        '[]',
        jsonEncode({'user_id': userA}),
        jsonEncode({'user_id': userA, 'saved': [], 'collections': null}),
        jsonEncode({
          'user_id': userA,
          'saved': ['not-a-uuid'],
          'collections': []
        }),
        jsonEncode({
          'user_id': userA,
          'saved': [],
          'collections': [
            {'id': coll1, 'build_ids': []}
          ]
        }),
      ]) {
        server.respond = (r) async => http.Response(body, 200,
            headers: {'content-type': 'application/json; charset=utf-8'},
            request: r);
        final error = await failure(repository.load(userA));
        expect(error.message, 'No se pudieron leer tus guardados.',
            reason: body);
      }
    });

    test('nothing is sent without a session or for another user', () async {
      expect((await failure(repository.load(userB))).message,
          contains('Tu sesión cambió'));
      await client.auth.signOut();
      expect((await failure(repository.load(userA))).message,
          'Inicia sesión para guardar modelos.');
      expect(server.rest, isEmpty);
    });

    test('server and network failures do not leak details', () async {
      for (final respond in <Handler>[
        (r) async => pgError(r, '42501', 'authentication required'),
        (r) async => pgError(r, 'XX000', 'secret internal detail'),
        (r) async => http.Response('<html>gateway</html>', 504, request: r),
        (r) async => throw const SocketException('offline'),
      ]) {
        server.respond = respond;
        final error = await failure(repository.load(userA));
        expect(error.message, isNot(contains('secret')));
        expect(error.message, isNot(contains('42501')));
        expect(error.message, isNot(contains('gateway')));
      }
    });
  });

  group('saveModel', () {
    test('an ignore-duplicates insert of user and build only', () async {
      server.respond = (r) async => json(r, [
            {'user_id': userA, 'build_id': build1}
          ]);
      await repository.saveModel(userA, build1);
      final request = server.rest.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/rest/v1/saved_builds');
      expect(request.url.queryParameters['on_conflict'], 'user_id,build_id');
      expect(
          request.headers['Prefer'], contains('resolution=ignore-duplicates'));
      expect(request.headers['Prefer'], contains('return=representation'));
      expect(jsonDecode(request.body), {'user_id': userA, 'build_id': build1});
    });

    test('an empty answer (already saved) is confirmed by reading the row',
        () async {
      server.respond = (r) async => r.method == 'POST'
          ? json(r, [])
          : json(r, [
              {'user_id': userA, 'build_id': build1}
            ]);
      await repository.saveModel(userA, build1);
      expect(server.rest.map((r) => r.method), ['POST', 'GET']);
      expect(server.rest.last.url.queryParameters,
          containsPair('user_id', 'eq.$userA'));
      expect(server.rest.last.url.queryParameters,
          containsPair('build_id', 'eq.$build1'));
    });

    test('an empty answer that cannot be confirmed is not a success', () async {
      server.respond = (r) async => json(r, []);
      final error = await failure(repository.saveModel(userA, build1));
      expect(error.message, contains('No se pudo confirmar'));
    });

    test('a row for anything else is not a success', () async {
      server.respond = (r) async => json(r, [
            {'user_id': userB, 'build_id': build1}
          ]);
      expect((await failure(repository.saveModel(userA, build1))).message,
          contains('No se pudo confirmar'));
    });

    test('a model that no longer exists', () async {
      server.respond = (r) async => pgError(
          r,
          '23503',
          'insert or update on table "saved_builds" violates foreign key '
              'constraint "saved_builds_build_id_fkey"',
          status: 409);
      expect((await failure(repository.saveModel(userA, build1))).message,
          'Este modelo ya no está disponible.');
    });

    test('no answer: the save may or may not have happened', () async {
      server.respond = (r) async => throw const SocketException('offline');
      expect(
          (await failure(repository.saveModel(userA, build1))).message,
          'No se pudo confirmar el cambio. Revisa tu conexión y tus '
          'guardados.');
      server.respond = (r) async => http.Response('', 502, request: r);
      expect((await failure(repository.saveModel(userA, build1))).message,
          contains('No se pudo confirmar'));
    });

    test('an expired or rejected session', () async {
      server.respond = (r) async => pgError(r, '42501',
          'new row violates row-level security policy for table "saved_builds"',
          status: 403);
      expect((await failure(repository.saveModel(userA, build1))).message,
          contains('Tu sesión cambió o expiró'));
      server.respond =
          (r) async => pgError(r, 'PGRST301', 'JWT expired', status: 401);
      expect((await failure(repository.saveModel(userA, build1))).message,
          contains('Tu sesión cambió o expiró'));
    });

    test('is never sent for a user other than the session', () async {
      await failure(repository.saveModel(userB, build1));
      expect(server.rest, isEmpty);
    });
  });

  // G1: the empty answer of an ignore-duplicates insert is held until the
  // session has changed; the confirming read must then not be sent.
  group('a session change before the confirming read', () {
    final switches = <String, Future<void> Function(SupabaseClient)>{
      'A → B': (client) => signIn(client, userB),
      'A → signed out': (client) => client.auth.signOut(),
    };
    final writes =
        <String, Future<void> Function(SupabaseSavedModelsRepository)>{
      'saveModel': (repository) => repository.saveModel(userA, build1),
      'setMembership': (repository) => repository.setMembership(userA,
          buildId: build1, collectionId: coll1, member: true),
    };
    for (final write in writes.entries) {
      for (final change in switches.entries) {
        test('${write.key}, ${change.key}: rejected, no GET is sent', () async {
          final release = Completer<void>();
          final posted = Completer<void>();
          server.respond = (r) async {
            if (r.url.path.startsWith('/rest/') && r.method == 'POST') {
              posted.complete();
              await release.future;
            }
            return json(r, []);
          };
          final result = failure(write.value(repository));
          await posted.future;
          await change.value(client);
          release.complete();
          final error = await result;
          expect(error.message,
              anyOf(contains('Tu sesión cambió'), contains('Inicia sesión')));
          expect(error.message, isNot(contains('No se pudo confirmar')));
          expect(server.rest.map((r) => r.method), ['POST'],
              reason: 'no confirming GET after the session changed');
        });
      }
    }
  });

  group('unsaveModel and deleteCollection', () {
    test('delete only the caller\'s row', () async {
      await repository.unsaveModel(userA, build1);
      await repository.deleteCollection(userA, coll1);
      expect(server.rest.map((r) => '${r.method} ${r.url.path}'), [
        'DELETE /rest/v1/saved_builds',
        'DELETE /rest/v1/collections',
      ]);
      expect(server.rest[0].url.queryParameters,
          {'user_id': 'eq.$userA', 'build_id': 'eq.$build1'});
      expect(server.rest[1].url.queryParameters,
          {'user_id': 'eq.$userA', 'id': 'eq.$coll1'});
    });

    test('a failure is reported, never a success', () async {
      server.respond = (r) async => throw TimeoutException('slow');
      expect((await failure(repository.unsaveModel(userA, build1))).message,
          contains('No se pudo confirmar'));
      expect((await failure(repository.deleteCollection(userA, coll1))).message,
          contains('No se pudo confirmar'));
    });
  });

  group('createCollection', () {
    test('sends the trimmed name and returns the stored row', () async {
      server.respond = (r) async => json(r, [
            {'id': coll1, 'user_id': userA, 'name': 'Casa de campo'}
          ]);
      final created =
          await repository.createCollection(userA, '  Casa de campo \t');
      expect(jsonDecode(server.rest.single.body),
          {'user_id': userA, 'name': 'Casa de campo'});
      expect(created.id, coll1);
      expect(created.name, 'Casa de campo');
      expect(created.buildIds, isEmpty);
    });

    test('blank and too long names are refused before any request', () async {
      expect(
          (await failure(repository.createCollection(userA, ' \n '))).message,
          'Escribe un nombre para la colección.');
      expect(
          (await failure(repository.createCollection(userA, 'a' * 61))).message,
          'El nombre puede tener hasta 60 caracteres.');
      // 60 code points that are 120 UTF-16 units still fit.
      server.respond = (r) async => json(r, [
            {'id': coll1, 'user_id': userA, 'name': '😀' * 60}
          ]);
      await repository.createCollection(userA, '😀' * 60);
      expect(server.rest, hasLength(1));
    });

    test('the server decides on duplicates and limits', () async {
      server.respond = (r) async => pgError(
          r,
          '23505',
          'duplicate key value violates unique constraint '
              '"collections_user_name_ci_key"',
          status: 409);
      expect(
          (await failure(repository.createCollection(userA, 'casa'))).message,
          'Ya tienes una colección con ese nombre.');
      server.respond = (r) async => pgError(
          r,
          '23514',
          'new row for relation "collections" violates check constraint '
              '"collections_name_length"');
      expect((await failure(repository.createCollection(userA, 'x'))).message,
          'El nombre puede tener hasta 60 caracteres.');
      server.respond = (r) async => pgError(
          r,
          '23514',
          'new row for relation "collections" violates check constraint '
              '"collections_name_trimmed"');
      expect((await failure(repository.createCollection(userA, 'x'))).message,
          'Escribe un nombre para la colección.');
    });

    test('an answer without the created row is not a success', () async {
      server.respond = (r) async => json(r, []);
      expect(
          (await failure(repository.createCollection(userA, 'Casa'))).message,
          contains('No se pudo confirmar'));
    });
  });

  group('setMembership', () {
    test('adding is an ignore-duplicates insert keyed by the owner', () async {
      server.respond = (r) async => json(r, [
            {'user_id': userA, 'collection_id': coll1, 'build_id': build1}
          ]);
      await repository.setMembership(userA,
          buildId: build1, collectionId: coll1, member: true);
      final request = server.rest.single;
      expect(request.url.path, '/rest/v1/collection_builds');
      expect(request.url.queryParameters['on_conflict'],
          'user_id,collection_id,build_id');
      expect(
          request.headers['Prefer'], contains('resolution=ignore-duplicates'));
      expect(jsonDecode(request.body),
          {'user_id': userA, 'collection_id': coll1, 'build_id': build1});
    });

    test('adding again is confirmed by reading the row', () async {
      server.respond = (r) async => r.method == 'POST'
          ? json(r, [])
          : json(r, [
              {'user_id': userA, 'collection_id': coll1, 'build_id': build1}
            ]);
      await repository.setMembership(userA,
          buildId: build1, collectionId: coll1, member: true);
      expect(server.rest.map((r) => r.method), ['POST', 'GET']);
    });

    test('removing deletes the caller\'s row', () async {
      await repository.setMembership(userA,
          buildId: build1, collectionId: coll1, member: false);
      expect(server.rest.single.method, 'DELETE');
      expect(server.rest.single.url.queryParameters, {
        'user_id': 'eq.$userA',
        'collection_id': 'eq.$coll1',
        'build_id': 'eq.$build1',
      });
    });

    test('unsaved model and missing or foreign collection', () async {
      server.respond = (r) async => pgError(
          r,
          '23503',
          'insert or update on table "collection_builds" violates foreign key '
              'constraint "collection_builds_saved_build_fkey"',
          status: 409);
      expect(
          (await failure(repository.setMembership(userA,
                  buildId: build1, collectionId: coll1, member: true)))
              .message,
          'Guarda el modelo primero.');
      server.respond = (r) async => pgError(
          r,
          '23503',
          'insert or update on table "collection_builds" violates foreign key '
              'constraint "collection_builds_collection_fkey"',
          status: 409);
      expect(
          (await failure(repository.setMembership(userA,
                  buildId: build1, collectionId: coll1, member: true)))
              .message,
          'La colección ya no existe.');
    });
  });

  group('request timeout', () {
    late SupabaseSavedModelsRepository bounded;
    late Completer<void> never;

    setUp(() {
      // A request with no network: the answer never arrives.
      never = Completer<void>();
      server.respond = (r) async {
        await never.future;
        return json(r, []);
      };
      bounded = SupabaseSavedModelsRepository(
          client: client, requestTimeout: const Duration(milliseconds: 50));
    });

    test('defaults to 15 s', () {
      expect(repository.requestTimeout, const Duration(seconds: 15));
    });

    test('a read gives up with the read error', () async {
      final error = await failure(bounded.load(userA));
      expect(error.message, 'No se pudieron leer tus guardados.');
    });

    test('a write that times out is unconfirmed, never a success', () async {
      for (final write in <Future<Object?> Function()>[
        () => bounded.saveModel(userA, build1),
        () => bounded.unsaveModel(userA, build1),
        () => bounded.createCollection(userA, 'Casa'),
        () => bounded.deleteCollection(userA, coll1),
        () => bounded.setMembership(userA,
            buildId: build1, collectionId: coll1, member: true),
        () => bounded.setMembership(userA,
            buildId: build1, collectionId: coll1, member: false),
      ]) {
        final error = await failure(write());
        expect(error.message, startsWith('No se pudo confirmar el cambio.'));
      }
      expect(server.rest, hasLength(6));
    });
  });

  group('with SavedModelsController', () {
    late SavedModelsController controller;

    setUp(() {
      controller = SavedModelsController(
        repository: repository,
        authUserSource: AuthUserSource(client: client),
      );
    });

    tearDown(() => controller.dispose());

    Future<void> settle() => Future<void>.delayed(Duration.zero);

    test('a save whose answer arrives after an account switch is stale',
        () async {
      final saveAnswer = Completer<void>();
      var saved = false;
      server.respond = (r) async {
        if (r.url.path.endsWith('/rpc/saved_models_snapshot')) {
          return http.Response(
              subOf(r) == userB
                  ? snapshotOf(userB)
                  : snapshotOf(userA, saved: saved ? [build1] : []),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
              request: r);
        }
        saved = true;
        await saveAnswer.future;
        return json(
            r,
            [
              {'user_id': userA, 'build_id': build1}
            ],
            status: 201);
      };
      controller.start();
      await settle();
      expect(controller.status, SavedModelsStatus.ready);

      final save = controller.save(build1);
      await settle();
      await signIn(client, userB); // emits the auth change
      await settle();
      saveAnswer.complete();
      await expectLater(save, throwsA(isA<StaleSessionException>()));
      await settle();
      expect(controller.isSaved(build1), isFalse,
          reason: 'A\'s save is never shown in B\'s session');
      expect(controller.snapshot.savedBuildIds, isEmpty);
    });

    test('a confirmed save survives a failed re-read', () async {
      var reads = 0;
      server.respond = (r) async {
        if (r.url.path.endsWith('/rpc/saved_models_snapshot')) {
          reads++;
          if (reads > 1) throw const SocketException('offline');
          return http.Response(snapshotOf(userA), 200,
              headers: {'content-type': 'application/json; charset=utf-8'},
              request: r);
        }
        return json(r, [
          {'user_id': userA, 'build_id': build1}
        ]);
      };
      controller.start();
      await settle();
      await controller.save(build1);
      expect(controller.isSaved(build1), isTrue);
      expect(controller.refreshFailed, isTrue);
    });

    test('a save that was not confirmed is not shown as saved', () async {
      server.respond = (r) async {
        if (r.url.path.endsWith('/rpc/saved_models_snapshot')) {
          return http.Response(snapshotOf(userA), 200,
              headers: {'content-type': 'application/json; charset=utf-8'},
              request: r);
        }
        return json(r, []); // and the confirming read finds nothing
      };
      controller.start();
      await settle();
      await expectLater(
          controller.save(build1), throwsA(isA<SavedModelsException>()));
      expect(controller.isSaved(build1), isFalse);
    });

    test('a double tap sends one save', () async {
      final answer = Completer<void>();
      server.respond = (r) async {
        if (r.url.path.endsWith('/rpc/saved_models_snapshot')) {
          return http.Response(snapshotOf(userA), 200,
              headers: {'content-type': 'application/json; charset=utf-8'},
              request: r);
        }
        await answer.future;
        return json(
            r,
            [
              {'user_id': userA, 'build_id': build1}
            ],
            status: 201);
      };
      controller.start();
      await settle();
      final first = controller.save(build1);
      await expectLater(
          controller.save(build1), throwsA(isA<SavedModelsException>()));
      answer.complete();
      await first;
      expect(server.rest.where((r) => r.url.path == '/rest/v1/saved_builds'),
          hasLength(1));
    });
  });
}
