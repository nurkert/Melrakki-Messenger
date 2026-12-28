// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import '../support/homeserver.dart' hide register;
import '../support/matchers.dart';
import '../support/meddler.dart';
import '../support/storage.dart';

final _values = Platform.environment;

/// Against real servers, one for each way to make an account:
/// sh tool/with_homeserver.sh sh tool/with_sign_up_servers.sh sh tool/check_app.sh
void main() {
  final accounts = <MatrixAccount>[];
  final storages = <Storage>[];

  setUpAll(loadLibrary);
  tearDown(() async {
    for (final account in accounts) {
      await account.close();
    }
    for (final storage in storages) {
      storage.delete();
    }
    accounts.clear();
    storages.clear();
  });

  Future<MatrixAccount> open({Storage? from, http.Client? line}) async {
    final storage = from ?? await Storage.temporary();
    if (from == null) storages.add(storage);
    final account = await storage.openAccount(httpClient: line);
    accounts.add(account);
    return account;
  }

  String newName() => 'new-${DateTime.now().microsecondsSinceEpoch}';

  Future<void> create(SignUp signUp, String name) =>
      signUp.create(name: name, password: testPassword, deviceName: 'Test');

  Future<SignUp> at(MatrixAccount account, String server) async =>
      (await account.beginSignUp(await account.findServer(server)))!;

  /// The account works, with the password too.
  Future<void> works(MatrixAccount account, String name, String server) async {
    expect(account.identity!.userId, '@$name:localhost');
    await account.reaches(AccountState.online);
    final answer = await http.post(
      Uri.parse('$server/_matrix/client/v3/login'),
      body: jsonEncode({
        'type': 'm.login.password',
        'identifier': {'type': 'm.id.user', 'user': name},
        'password': testPassword,
      }),
    );
    expect(answer.statusCode, 200);
  }

  group('without anything else', skip: _missing('HOMESERVER'), () {
    test('an account, its identity, and its key later', () async {
      final storage = await Storage.temporary();
      storages.add(storage);
      final account = await open(from: storage);
      final signUp = await at(account, homeserver!);
      expect(signUp.needs, isEmpty);
      final name = newName();
      await signUp.checkName(name);
      await create(signUp, name);
      await works(account, name, homeserver!);
      final own = account.ownIdentity;
      final before = await own.reaches(IdentityState.missing);
      expect(before.isNewAccount, isTrue);

      await own.setUpNew(approve: (_) async => fail('nobody is asked'));
      final done = await own.shows(
        (s) => s.isComplete && s.backup == BackupState.active,
      );
      expect(done.shownKey, ShownKey.none);
      expect(done.holdsKey, isTrue);
      expect(done.isNewAccount, isFalse);
      // Once more changes nothing.
      final (key, identity) = (own.heldKey!, await _identityOf(name));
      await own.setUpNew(approve: byPassword);
      expect(own.heldKey, key);
      expect(await _identityOf(name), identity);

      // Somebody puts it off, for as long as they like.
      await account.close();
      final again = await open(from: storage);
      expect(again.ownIdentity.heldKey, key);
      await again.ownIdentity.shows((s) => s.isComplete && s.holdsKey);
      final other = key.endsWith('x') ? 'y' : 'x';
      await expectLater(
        again.ownIdentity.keepKey('${key.substring(0, key.length - 1)}$other'),
        failsWith(AccountFailure.wrongRecoveryKey),
      );
      await again.ownIdentity.keepKey(key.replaceAll(' ', '-'));
      expect(again.ownIdentity.heldKey, isNull);
      expect(again.ownIdentity.status.holdsKey, isFalse);
      await again.close();
      final rest = await storage.dump();
      expect(rest, isNot(contains(key)));
      expect(rest, isNot(contains(testPassword)));

      // And it is the key: another device is confirmed with it.
      final second = await open();
      await second.signInAs(name);
      await second.ownIdentity.reaches(IdentityState.unconfirmed);
      expect(second.ownIdentity.status.isNewAccount, isFalse);
      await expectLater(
        second.ownIdentity.setUpNew(approve: byPassword),
        failsWith(AccountFailure.wrongState),
      );
      await second.ownIdentity.confirmWithKey(key);
      await second.ownIdentity.shows((s) => s.isComplete);
    });

    test('a key that nobody has kept is not lost without a word', () async {
      final storage = await Storage.temporary();
      storages.add(storage);
      final account = await open(from: storage);
      final name = newName();
      await create(await at(account, homeserver!), name);
      final own = account.ownIdentity;
      await own.reaches(IdentityState.missing);
      await own.setUpNew(approve: byPassword);
      final key = own.heldKey!;
      await own.shows((s) => s.isComplete && s.backup == BackupState.active);
      await expectLater(
        account.signOut(),
        failsWith(AccountFailure.keysNotBackedUp),
      );
      expect(own.heldKey, key);

      // A session that was ended from elsewhere takes it along, as all keys.
      final other = await http.post(
        Uri.parse('$homeserver/_matrix/client/v3/login'),
        body: jsonEncode({
          'type': 'm.login.password',
          'identifier': {'type': 'm.id.user', 'user': name},
          'password': testPassword,
        }),
      );
      final token = (jsonDecode(other.body) as Map)['access_token'];
      await http.post(
        Uri.parse('$homeserver/_matrix/client/v3/logout/all'),
        headers: {'authorization': 'Bearer $token'},
      );
      await account.reaches(AccountState.ended);
      await account.close();
      expect(await storage.dump(), isNot(contains(key)));
    });

    test('an existing identity is never replaced', () async {
      final account = await open();
      final name = newName();
      await create(await at(account, homeserver!), name);
      await account.ownIdentity.shows(
        (s) => s.state == IdentityState.missing && s.isNewAccount,
      );
      // Somebody else was faster.
      final other = await open();
      await other.signInAs(name);
      await other.createIdentity();
      final key = await _identityOf(name);
      await expectLater(
        account.ownIdentity.setUpNew(approve: byPassword),
        throwsA(isA<AccountException>()),
      );
      expect(await _identityOf(name), key);
      await account.ownIdentity.shows(
        (s) => s.state == IdentityState.unconfirmed && !s.isNewAccount,
      );
      expect(account.ownIdentity.heldKey, isNull);
    });

    test('an identity that was cut off goes on without a question', () async {
      for (final cut in [
        // Before, in and after what is stored for the key.
        'secret_storage.key',
        'device_signing/upload',
        'cross_signing.user_signing',
        'megolm_backup',
      ]) {
        final storage = await Storage.temporary();
        storages.add(storage);
        final line = Meddler();
        final account = await open(from: storage, line: line);
        final name = newName();
        await create(await at(account, homeserver!), name);
        await account.ownIdentity.reaches(IdentityState.missing);
        line.cutsAfter = (request) =>
            request.method != 'GET' && request.path.contains(cut);
        await expectLater(
          account.ownIdentity.setUpNew(approve: byPassword),
          throwsA(isA<AccountException>()),
          reason: cut,
        );
        expect(line.isCut, isTrue, reason: cut);
        await account.close();
        final again = await open(from: storage);
        await again.reaches(AccountState.online);
        final status = await again.ownIdentity.shows(
          (s) => s.state != IdentityState.unknown,
        );
        final before = await _identityOf(name);
        if (status.isNewAccount) {
          await again.ownIdentity.setUpNew(approve: byPassword);
          await again.ownIdentity.shows((s) => s.isComplete && s.holdsKey);
          if (before != null) expect(await _identityOf(name), before);
        } else {
          // Then the user is asked, as with every other account.
          expect(
            status.state,
            anyOf(IdentityState.incomplete, IdentityState.confirmed),
            reason: cut,
          );
        }
        printOnFailure('$cut: ${status.state} ${status.isNewAccount}');
      }
    });

    test('after a lost answer there is one account and one device', () async {
      final line = Meddler();
      final account = await open(line: line);
      final signUp = await at(account, homeserver!);
      final name = newName();
      line.cutsAfter = (request) => request.path == '/register';
      await expectLater(
        create(signUp, name),
        failsWith(AccountFailure.unreachable),
      );
      line
        ..cutsAfter = ((_) => false)
        ..isCut = false;
      await expectLater(
        signUp.checkName(name),
        failsBecause(RefusalReason.nameTaken),
      );
      await create(signUp, name);
      await works(account, name, homeserver!);
      // The other one is from the question above.
      final devices = await account.ownIdentity.devices();
      expect(devices, hasLength(2));
    });

    test('refuses a name in words of its own', () async {
      final account = await open();
      final signUp = await at(account, homeserver!);
      final name = newName();
      await create(signUp, name);
      final other = await open();
      final second = await at(other, homeserver!);
      await expectLater(
        second.checkName(name),
        failsBecause(RefusalReason.nameTaken),
      );
      await expectLater(
        create(second, name),
        failsBecause(RefusalReason.nameTaken),
      );
      expect(other.state, AccountState.signedOut);
    });

    test('tokens from a password are renewed', () async {
      final account = await open();
      await create(await at(account, homeserver!), newName());
      await account.reaches(AccountState.online);
      final client = account.sdkClient!;
      final before = client.accessToken;
      expect(client.accessTokenExpiresAt, isNotNull);
      await client.refreshAccessToken();
      expect(client.accessToken, isNot(before));
      await account.ownIdentity.refresh();
      await account.signOut(loseKeys: true);
      final answer = await http.get(
        Uri.parse('$homeserver/_matrix/client/v3/account/whoami'),
        headers: {'authorization': 'Bearer $before'},
      );
      expect(answer.statusCode, 401);
    });
  });

  group('with', skip: _missing('SIGN_UP_CODE'), () {
    test('an invitation code', () async {
      final server = _values['SIGN_UP_CODE']!;
      final account = await open();
      final signUp = await at(account, server);
      expect(signUp.needs, [SignUpNeed.code]);
      await expectLater(
        signUp.takeCode('invented'),
        failsBecause(RefusalReason.wrongCode),
      );
      final code = await _invite(server);
      await signUp.takeCode(code);
      final name = newName();
      await create(signUp, name);
      await works(account, name, server);

      // It was for one person.
      final late = await open();
      await expectLater(
        (await at(late, server)).takeCode(code),
        failsBecause(RefusalReason.wrongCode),
      );
    });

    test('a code that somebody else uses in between', () async {
      final server = _values['SIGN_UP_CODE']!;
      final code = await _invite(server);
      final slow = await at(await open(), server);
      await slow.takeCode(code);
      final quick = await at(await open(), server);
      await quick.takeCode(code);
      await create(quick, newName());
      await expectLater(
        create(slow, newName()),
        failsBecause(RefusalReason.wrongCode),
      );
    });

    test('terms', () async {
      final server = _values['SIGN_UP_TERMS']!;
      final account = await open();
      final signUp = await at(account, server);
      expect(signUp.needs, [SignUpNeed.terms]);
      final terms = signUp.terms('de').single;
      expect(terms.name, 'Invented terms');
      expect((await http.get(terms.page)).body, contains('Invented terms.'));
      final name = newName();
      await expectLater(
        create(signUp, name),
        failsWith(AccountFailure.wrongState),
      );
      signUp.acceptsTerms = true;
      await create(signUp, name);
      await works(account, name, server);
    });

    test('an email address, after a lock', () async {
      final server = _values['SIGN_UP_MAIL']!;
      final storage = await Storage.temporary();
      storages.add(storage);
      final account = await open(from: storage);
      final signUp = await at(account, server);
      expect(signUp.needs, [SignUpNeed.mail]);
      final name = newName();
      await signUp.sendMail('$name@example.test');
      await expectLater(
        create(signUp, name),
        failsBecause(RefusalReason.mailNotConfirmed),
      );
      // Somebody leaves the app to read the mail.
      await account.close();
      await _openLinkFor('$name@example.test');
      final again = await open(from: storage);
      expect(again.begunSignUp!.mail, '$name@example.test');
      final next = (await again.resumeSignUp())!;
      await create(next, name);
      await works(again, name, server);

      // The address belongs to that account now, and signs in to it.
      final other = await open();
      await other.signIn(
        await other.findServer(server),
        user: '$name@example.test',
        password: testPassword,
        deviceName: 'Test',
      );
      expect(other.identity!.userId, '@$name:localhost');
    });

    test('all of it, whatever comes first', () async {
      final server = _values['SIGN_UP_ALL']!;
      final account = await open();
      final signUp = await at(account, server);
      expect(signUp.needs, SignUpNeed.values);
      final name = newName();
      // The wrong way round, and each of them missing once.
      await signUp.sendMail('$name@example.test');
      await expectLater(
        create(signUp, name),
        failsWith(AccountFailure.wrongState),
      );
      signUp.acceptsTerms = true;
      await expectLater(
        create(signUp, name),
        failsWith(AccountFailure.wrongState),
      );
      await signUp.takeCode(await _invite(server));
      await expectLater(
        create(signUp, name),
        failsBecause(RefusalReason.mailNotConfirmed),
      );
      await _openLinkFor('$name@example.test');
      await create(signUp, name);
      await works(account, name, server);
    });

    test('a captcha leads out of the app', () async {
      final account = await open();
      final server = await account.findServer(_values['SIGN_UP_CAPTCHA']!);
      expect(await account.beginSignUp(server), isNull);
      expect(account.state, AccountState.signedOut);
    });
  });

  group(
    'a server with a page of its own',
    skip: _missing('SIGN_IN_SERVER'),
    () {
      test('takes a password, and no new account from an app', () async {
        final account = await open();
        final server = await account.findServer(_values['SIGN_IN_SERVER']!);
        expect(server.usesOAuth, isTrue);
        expect(server.methods, SignInMethod.values.toSet());
        expect(await account.beginSignUp(server), isNull);
        final begun = await account.beginInBrowser(
          server,
          returnTo: Uri.parse('http://127.0.0.1:9/signed-in'),
          app: AppIntroduction(
            name: 'Test',
            website: Uri.parse('https://messenger.example.invalid/'),
            deviceName: 'Test',
          ),
          isNewAccount: true,
        );
        expect(begun.page.queryParameters['prompt'], 'create');
        await account.cancelInBrowser();

        Future<void> signIn(String user, String password) => account.signIn(
          server,
          user: user,
          password: password,
          deviceName: 'Test',
        );
        await expectLater(
          signIn('greta', 'wrong'),
          failsWith(AccountFailure.wrongCredentials),
        );
        await signIn('greta', testPassword);
        await account.reaches(AccountState.online);
        expect(account.identity!.userId, '@greta:localhost');
        await account.signOut(loseKeys: true);
      });
    },
  );
}

String? _missing(String name) =>
    _values[name] == null ? '$name is not set' : null;

/// What the server names as the identity of somebody.
Future<String?> _identityOf(String name) async {
  final user = await RawUser.signIn(name);
  final answer = await user.call('POST', '/keys/query', {
    'device_keys': {user.id: <Object?>[]},
  });
  final keys = (answer['master_keys'] as Map?)?[user.id] as Map?;
  return keys == null ? null : jsonEncode(keys['keys']);
}

/// Makes a code for one person, as server/README.md says.
Future<String> _invite(String server) async {
  final signedIn = await http.post(
    Uri.parse('$server/_matrix/client/v3/login'),
    body: jsonEncode({
      'type': 'm.login.password',
      'identifier': {'type': 'm.id.user', 'user': 'admin'},
      'password': testPassword,
    }),
  );
  final token = (jsonDecode(signedIn.body) as Map)['access_token'];
  final made = await http.post(
    Uri.parse('$server/_synapse/admin/v1/registration_tokens/new'),
    headers: {'authorization': 'Bearer $token'},
    body: jsonEncode({'uses_allowed': 1}),
  );
  expect(made.statusCode, 200);
  return (jsonDecode(made.body) as Map)['token'] as String;
}

/// Presses the link in the last mail to [address].
Future<void> _openLinkFor(String address) async {
  final link = await eventually('the mail', () async {
    final mails = await Process.run('sh', ['-c', _values['SIGN_UP_MAILS']!]);
    final text = '${mails.stdout}';
    final at = text.lastIndexOf('To: $address');
    if (at < 0) return null;
    // The first part is the one without markup.
    final part = RegExp(r'base64\r?\n\r?\n([A-Za-z0-9+/=\r\n]+)')
        .firstMatch(text.substring(at))![1]!;
    final words = utf8.decode(
      base64.decode(part.replaceAll(RegExp(r'\s'), '')),
    );
    return RegExp(r'http://\S+submit_token\?\S+').firstMatch(words)?[0];
  });
  final page = await http.get(Uri.parse(link));
  expect(page.statusCode, 200);
}
