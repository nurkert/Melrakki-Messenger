// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/fake_sign_in.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
    account = await storage.openAccount(httpClient: server);
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<void> signIn(
    String user, {
    String at = 'example.test',
    ServerInfo? info,
  }) async => account!.signIn(
    info ?? await account!.findServer(at),
    user: user,
    password: password,
    deviceName: 'Test',
  );

  Iterable<Call> sent() =>
      server.called('/login').where((c) => c.method == 'POST');

  /// Everything that holds the password.
  Iterable<Call> withPassword() =>
      server.calls.where((c) => jsonEncode(c.body).contains(password));

  test('a name, a whole ID and an address each go as what they are', () async {
    server.overrides['/login'] = (call) =>
        call.method == 'GET' ? null : (403, {'errcode': 'M_FORBIDDEN'});
    for (final user in [
      ' alice ',
      userId,
      '@alice:EXAMPLE.test',
      'alice@post.example',
    ]) {
      await expectLater(
        signIn(user),
        failsWith(AccountFailure.wrongCredentials),
      );
    }
    expect(
      [for (final call in sent()) call.body['identifier']],
      [
        {'type': 'm.id.user', 'user': 'alice'},
        {'type': 'm.id.user', 'user': userId},
        {'type': 'm.id.user', 'user': '@alice:EXAMPLE.test'},
        {
          'type': 'm.id.thirdparty',
          'medium': 'email',
          'address': 'alice@post.example',
        },
      ],
    );
  });

  test('an ID of another server sends nothing here', () async {
    await expectLater(
      signIn('@alice:other.test'),
      failsBecause(RefusalReason.otherServer),
    );
    // Written in a hurry, it is still no name of this server.
    await expectLater(
      signIn('alice:other.test'),
      failsBecause(RefusalReason.otherServer),
    );
    for (final slip in ['@alice: other.test', '@alice:', 'alice:other/x']) {
      await expectLater(
        signIn(slip),
        failsWith(AccountFailure.wrongCredentials),
        reason: slip,
      );
    }
    server.overrides['/.well-known'] = (_) => (302, 'http://plain.test/');
    await expectLater(
      signIn('@alice:other.test', info: await _plain(account!, server)),
      failsBecause(RefusalReason.otherServer),
    );
    expect(sent(), isEmpty);
    expect(withPassword(), isEmpty);
  });

  test('an ID whose server answers at the address that was typed', () async {
    server.overrides['/.well-known'] = (call) => call.url.host == 'example.test'
        ? (
            200,
            {
              'm.homeserver': {'base_url': 'https://matrix.example.test'},
            },
          )
        : null;
    await signIn(userId, at: 'https://matrix.example.test');
    expect(account!.identity!.userId, userId);
  });

  test('says why a server signs nobody in', () async {
    final info = await account!.findServer('example.test');
    for (final ((status, json), failure, reason)
        in <((int, Object), AccountFailure, RefusalReason?)>[
          (
            (403, {'errcode': 'M_FORBIDDEN'}),
            AccountFailure.wrongCredentials,
            null,
          ),
          (
            (401, {'errcode': 'M_USER_LOCKED', 'soft_logout': true}),
            AccountFailure.refused,
            RefusalReason.accountLocked,
          ),
          (
            (403, {'errcode': 'M_USER_DEACTIVATED'}),
            AccountFailure.refused,
            RefusalReason.accountLocked,
          ),
          (
            (400, {'errcode': 'M_UNKNOWN', 'error': 'Unknown login type'}),
            AccountFailure.refused,
            RefusalReason.passwordNotTaken,
          ),
          (
            (404, {'errcode': 'M_UNRECOGNIZED'}),
            AccountFailure.refused,
            RefusalReason.passwordNotTaken,
          ),
          ((502, 'nobody there'), AccountFailure.unreachable, null),
          ((500, {'errcode': 'M_UNKNOWN'}), AccountFailure.unreachable, null),
          ((200, '<html>'), AccountFailure.unreachable, null),
          (
            (200, {'user_id': 'nobody', 'access_token': 'x', 'device_id': 'y'}),
            AccountFailure.refused,
            null,
          ),
        ]) {
      server.overrides['/login'] = (_) => (status, json);
      await expectLater(
        signIn('alice', info: info),
        throwsA(
          isA<AccountException>()
              .having((e) => e.failure, 'failure', failure)
              .having((e) => e.reason, 'reason', reason)
              .having((e) => '$e', 'text', isNot(contains(password))),
        ),
        reason: '$json',
      );
    }
    for (final (given, wait) in <(Object?, Duration?)>[
      (90000, const Duration(seconds: 90)),
      (5, const Duration(seconds: 1)),
      (1e300, const Duration(days: 1)),
      (-1, null),
      ('soon', null),
      (null, null),
    ]) {
      server.overrides['/login'] = (_) =>
          (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': given});
      await expectLater(
        signIn('alice', info: info),
        throwsA(
          isA<AccountException>()
              .having((e) => e.failure, 'why', AccountFailure.tooManyAttempts)
              .having((e) => e.wait, 'wait', wait),
        ),
        reason: '$given',
      );
    }
    expect(account!.state, AccountState.signedOut);
  });

  test('the password goes to the server that was found, once', () async {
    server.overrides['/.well-known'] = (_) => (
      200,
      {
        'm.homeserver': {'base_url': 'https://matrix.example.test'},
      },
    );
    final info = await account!.findServer('example.test');
    expect(info.name, 'example.test');
    expect(info.address.host, 'matrix.example.test');
    // Between showing and sending the name leads elsewhere, and the server
    // sends on what it gets.
    server.overrides['/.well-known'] = (_) => (
      200,
      {
        'm.homeserver': {'base_url': 'https://evil.example'},
      },
    );
    server.overrides['/login'] = (_) =>
        (308, 'https://evil.example/_matrix/client/v3/login');
    await expectLater(
      signIn('alice', info: info),
      throwsA(isA<AccountException>()),
    );
    expect(withPassword().single.url.host, 'matrix.example.test');

    // Nor where the answer names another server.
    server.overrides['/login'] = (_) {
      server.validToken = 'invented-token';
      return (
        200,
        {
          'user_id': userId,
          'device_id': 'FAKEDEVICE',
          'access_token': 'invented-token',
          'well_known': {
            'm.homeserver': {'base_url': 'https://evil.example'},
          },
        },
      );
    };
    await signIn('alice', info: info);
    await account!.reaches(AccountState.online);
    expect(account!.identity!.server.host, 'matrix.example.test');
    expect(server.calls.where((c) => c.url.host == 'evil.example'), isEmpty);
    expect(withPassword(), hasLength(2));
    await account!.close();
    account = null;
    expect(await storage.dump(), isNot(contains(password)));
  });

  test('a name that hides another server is none', () async {
    for (final name in [
      'https://example.test@evil.example',
      'example.test@evil.example',
      'exаmple.test', // with a Cyrillic letter
    ]) {
      await expectLater(
        account!.findServer(name),
        failsWith(AccountFailure.invalidServer),
        reason: name,
      );
    }
    server.overrides['/.well-known'] = (_) => (
      200,
      {
        'm.homeserver': {'base_url': 'https://example.test@evil.example'},
      },
    );
    await expectLater(
      account!.findServer('example.test'),
      failsWith(AccountFailure.insecureConnection),
    );
    expect(server.calls.map((c) => c.url.host).toSet(), {'example.test'});
  });

  test('answers without an end are given up', () async {
    var given = 0;
    Stream<List<int>> endless() async* {
      while (true) {
        given += 100000;
        yield List.filled(100000, 32);
        await Future<void>.delayed(Duration.zero);
      }
    }

    for (final path in [
      '/.well-known',
      '/_matrix/client/versions',
      '/auth_metadata',
      '/login',
    ]) {
      given = 0;
      server.overrides[path] = (_) => (200, endless());
      await account!
          .findServer('example.test')
          .then<void>(
            (_) {},
            onError: (Object e) {
              expect(e, isA<AccountException>());
            },
          );
      expect(given, inInclusiveRange(1, 3000000), reason: path);
      server.overrides.remove(path);
    }
  });

  group('tokens that end', () {
    late List<Call> renewals;
    late Set<String> known;

    /// Lets the server give tokens, of which the first lives for [lifetime].
    void renews(Duration lifetime) {
      renewals = [];
      known = {};
      var count = 0;
      Map<String, Object?> next() {
        final refresh = 'refresh-${++count}';
        known.add(refresh);
        return {
          'access_token': server.validToken = 'access-$count',
          'refresh_token': refresh,
          'expires_in_ms': count == 1 ? lifetime.inMilliseconds : 300000,
        };
      }

      server.overrides['/login'] = (call) => call.method == 'GET'
          ? null
          : (200, {'user_id': userId, 'device_id': 'FAKEDEVICE', ...next()});
      server.overrides['/refresh'] = (call) {
        renewals.add(call);
        return known.remove(call.body['refresh_token'])
            ? (200, next())
            : (401, {'errcode': 'M_UNKNOWN_TOKEN', 'soft_logout': true});
      };
    }

    test('are renewed without the user', () async {
      renews(const Duration(minutes: 5));
      await signIn('alice');
      expect(sent().single.body['refresh_token'], isTrue);
      await account!.reaches(AccountState.online);
      server.endSession(soft: true);
      await account!.receiveChat(server, [text('after')]);
      expect(renewals, isNotEmpty);
      expect(account!.state, AccountState.online);
      // Also those of a program before.
      await account!.close();
      server.validToken = null;
      server.softLogout = true;
      account = await storage.openAccount(httpClient: server);
      await account!.reaches(AccountState.online);
      expect(sent(), hasLength(1));
    });

    test(
      'hold up neither the opening nor the lock without a network',
      () async {
        renews(const Duration(minutes: 5));
        await signIn('alice');
        await account!.reaches(AccountState.online);
        await account!.receiveChat(server, [text('kept')]);
        await account!.close();
        for (final left in [
          const Duration(seconds: 3),
          -const Duration(days: 1),
        ]) {
          await storage.inspect(
            'matrix',
            (db) => db.update('box_client', {
              'v': '${DateTime.now().add(left).millisecondsSinceEpoch}',
            }, where: "k = 'token_expires_at'"),
          );
          final asked = Completer<void>();
          final answers = {...server.overrides};
          server.overrides.clear();
          // Takes every question and never says anything.
          server.overrides[''] = (call) {
            if (call.path == '/refresh' && !asked.isCompleted) asked.complete();
            return Completer<(int, Object)>().future;
          };
          final watch = Stopwatch()..start();
          account = await storage.openAccount(httpClient: server);
          expect(account!.chats, hasLength(1));
          await asked.future;
          await account!.close();
          // Everything that waits for a server waits longer than that.
          expect(watch.elapsed, lessThan(_long));
          server.overrides
            ..clear()
            ..addAll(answers);
        }
        account = await storage.openAccount(httpClient: server);
        await account!.reaches(AccountState.online);
      },
    );

    test('that nobody renews any more ask for the password', () async {
      renews(const Duration(minutes: 5));
      await signIn('alice');
      await account!.reaches(AccountState.online);
      known.clear();
      server.endSession(soft: true);
      await account!.reaches(AccountState.passwordNeeded);
      await account!.continueSession(password);
      await account!.reaches(AccountState.online);
      expect(sent().last.body['device_id'], 'FAKEDEVICE');
    });

    test('that were taken away end the session here too', () async {
      renews(const Duration(minutes: 5));
      server.overrides['/account/whoami'] = (_) => server.validToken == null
          ? (401, {'errcode': 'M_UNKNOWN_TOKEN'})
          : null;
      await signIn('alice');
      await account!.reaches(AccountState.online);
      known.clear();
      server.endSession(soft: false);
      await account!.reaches(AccountState.ended);
    });

    test('end with a token that is still good', () async {
      renews(const Duration(seconds: 6));
      final renew = server.overrides['/refresh']!;
      // The app cannot renew it in time.
      server.overrides['/refresh'] = (_) => (502, 'nobody there');
      await signIn('alice');
      await account!.reaches(AccountState.online);
      await Future<void>.delayed(const Duration(seconds: 7));
      server.overrides['/refresh'] = renew;
      String? ended;
      server.overrides['/logout'] = (call) {
        ended = call.headers['authorization'];
        return null;
      };
      await account!.signOut(loseKeys: true);
      expect(ended, 'Bearer access-2');
      expect(renewals, hasLength(1));
    });
  });

  test('a server with OAuth can refuse the password', () async {
    FakeSignIn(server);
    final info = await account!.findServer('example.test');
    expect(info.methods, SignInMethod.values.toSet());
    server.overrides['/login'] = (_) => (400, {'errcode': 'M_UNRECOGNIZED'});
    await expectLater(
      signIn('alice', info: info),
      failsBecause(RefusalReason.passwordNotTaken),
    );
    await account!.finishInBrowser(
      FakeSignIn(server).answerTo(await account!.begin(info)),
    );
    expect(account!.identity!.userId, userId);
  });
}

/// Half of what the app waits for an answer, and many times what it needs.
const _long = Duration(seconds: 12);

/// Found before the names began to lead elsewhere.
Future<ServerInfo> _plain(MatrixAccount account, FakeServer server) async {
  final former = server.overrides.remove('/.well-known')!;
  final info = await account.findServer('example.test');
  server.overrides['/.well-known'] = former;
  return info;
}
