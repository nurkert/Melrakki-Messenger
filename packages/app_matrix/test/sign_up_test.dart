// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/fake_sign_in.dart';
import 'support/fake_sign_up.dart';
import 'support/matchers.dart';
import 'support/storage.dart';

const secret = 'an invented password';

void main() {
  late FakeServer server;
  late FakeSignUp desk;
  late Storage storage;
  late DateTime now;
  MatrixAccount? account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    desk = FakeSignUp(server);
    storage = await Storage.temporary();
    now = DateTime.now();
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<MatrixAccount> open() async =>
      account = await storage.openAccount(httpClient: server, now: () => now);

  Future<void> close() async {
    await account?.close();
    account = null;
  }

  Future<SignUp?> begin() async {
    final open = account!;
    return open.beginSignUp(await open.findServer('example.test'));
  }

  Future<void> create(SignUp signUp, {String name = 'anna'}) =>
      signUp.create(name: name, password: secret, deviceName: 'Test');

  void wants(List<List<String>> flows, {Map<String, Object?>? terms}) {
    desk
      ..flows = [
        for (final flow in flows) {'stages': flow},
      ]
      ..params = {
        'm.login.terms': {
          'policies':
              terms ??
              {
                'privacy': {
                  'version': '1',
                  'en': {'name': 'Privacy', 'url': 'https://example.test/en'},
                  'de': {
                    'name': 'Datenschutz',
                    'url': 'https://example.test/de',
                  },
                },
              },
        },
      };
  }

  Iterable<Call> asked() =>
      server.called('/register').where((c) => c.path == '/register');

  group('what a server wants', () {
    test('nothing but a name and a password', () async {
      await open();
      final signUp = (await begin())!;
      expect(signUp.needs, isEmpty);
      // Finding out makes nothing, and tells nothing.
      expect(asked().single.body, {'inhibit_login': true});
      await create(signUp);
      expect(account!.state, isNot(AccountState.signedOut));
      expect(account!.identity!.userId, '@anna:example.test');
      expect(desk.accounts['anna'], secret);
      expect(account!.begunSignUp, isNull);
      await account!.ownIdentity.shows((s) => s.isNewAccount);
    });

    test('of several ways the one that costs the user least', () async {
      const code = 'm.login.registration_token';
      const mail = 'm.login.email.identity';
      const terms = 'm.login.terms';
      await open();
      for (final (flows, needs) in [
        (
          [
            [mail],
            ['m.login.dummy'],
          ],
          <SignUpNeed>[],
        ),
        (
          [
            [code],
            [mail],
          ],
          [SignUpNeed.mail],
        ),
        (
          [
            [mail, terms],
            [terms],
          ],
          [SignUpNeed.terms],
        ),
        (
          [
            ['m.login.recaptcha', terms],
            [code, terms],
          ],
          [SignUpNeed.code, SignUpNeed.terms],
        ),
        (
          [
            [code, mail, terms],
          ],
          [SignUpNeed.code, SignUpNeed.terms, SignUpNeed.mail],
        ),
      ]) {
        wants(flows);
        expect((await begin())!.needs, needs, reason: '$flows');
      }
    });

    test('something unknown leads out of the app', () async {
      await open();
      for (final flows in [
        [
          ['m.login.recaptcha'],
        ],
        [
          ['m.login.dummy', 'org.example.quiz'],
        ],
        [<String>[]],
        [
          ['m.login.dummy', 'm.login.dummy'],
        ],
        <List<String>>[],
      ]) {
        wants(flows);
        expect(await begin(), isNull, reason: '$flows');
      }
      for (final (status, body) in <(int, Object)>[
        (403, {'errcode': 'M_FORBIDDEN'}),
        (404, {'errcode': 'M_UNRECOGNIZED'}),
        (404, 'a page'),
        (200, {'user_id': '@surprise:example.test'}),
        (401, {'flows': 'none', 'params': 7, 'session': <Object?>[]}),
        (
          401,
          {
            'flows': [
              7,
              {'stages': 'all'},
              {
                'stages': ['m.login.dummy', 7],
              },
            ],
          },
        ),
        (302, 'https://evil.example/register'),
      ]) {
        desk.instead = (status, body);
        expect(await begin(), isNull, reason: '$status $body');
      }
      expect(server.calls.map((c) => c.url.host).toSet(), {'example.test'});
      // A fault is no answer.
      desk.instead = (502, 'nobody there');
      await expectLater(begin(), failsWith(AccountFailure.unreachable));
    });

    test('an answer without an end is given up', () async {
      await open();
      var given = 0;
      Stream<List<int>> endless() async* {
        while (true) {
          given += 100000;
          yield List.filled(100000, 32);
          await Future<void>.delayed(Duration.zero);
        }
      }

      desk.instead = (401, endless());
      await expectLater(begin(), throwsA(isA<AccountException>()));
      expect(given, lessThan(3000000));
      desk.instead = (
        401,
        {
          'flows': [
            for (var i = 0; i < 20000; i++)
              {
                'stages': ['org.example.$i'],
              },
            {
              'stages': ['m.login.dummy'],
            },
          ],
        },
      );
      expect(await begin(), isNull);
    });
  });

  group('terms', () {
    test('come in the language of the user, and have to be accepted', () async {
      await open();
      wants([
        ['m.login.terms'],
      ]);
      final signUp = (await begin())!;
      expect(signUp.terms('de').single.name, 'Datenschutz');
      expect(signUp.terms('fr').single.page, Uri.https('example.test', '/en'));
      await expectLater(create(signUp), failsWith(AccountFailure.wrongState));
      expect(asked(), hasLength(1));
      signUp.acceptsTerms = true;
      await create(signUp);
      expect(account!.identity!.userId, '@anna:example.test');
    });

    test('that cannot be read safely are none', () async {
      await open();
      Map<String, Object?> at(String url) => {
        'privacy': {
          'version': '1',
          'en': {'name': 'Privacy', 'url': url},
        },
      };
      for (final terms in [
        at('http://example.test/terms'),
        at('javascript:alert(1)'),
        at('file:///etc/passwd'),
        at('https://example.org@evil.example/'),
        at('https:///nowhere'),
        at('https://example.test/${'x' * 3000}'),
        <String, Object?>{},
        {'privacy': 'all of it'},
        {
          for (var i = 0; i < 11; i++) ...{
            '$i': at('https://a.test').values.single,
          },
        },
        // One that can be read does not make up for one that cannot.
        {
          ...at('https://example.test/terms'),
          'other': {
            'en': {'name': 'Other', 'url': 'http://example.test'},
          },
        },
      ]) {
        wants([
          ['m.login.terms'],
        ], terms: terms);
        expect(await begin(), isNull, reason: '$terms');
      }
      // A name that hides something is cleaned.
      wants(
        [
          ['m.login.terms'],
        ],
        terms: {
          'a': {
            'en': {'name': 'Terms\u202Egnp', 'url': 'https://example.test'},
          },
        },
      );
      expect((await begin())!.terms('en').single.name, 'Termsgnp');
    });
  });

  group('an invitation code', () {
    test('is asked about before anything else', () async {
      await open();
      wants([
        ['m.login.registration_token'],
      ]);
      final signUp = (await begin())!;
      for (final wrong in ['', 'enemy', 'a b', 'x' * 65, '../../logout']) {
        await expectLater(
          signUp.takeCode(wrong),
          failsBecause(RefusalReason.wrongCode),
          reason: wrong,
        );
      }
      // Only what can be one goes out.
      expect(server.called('/register/m.login'), hasLength(1));
      await expectLater(create(signUp), failsWith(AccountFailure.wrongState));
      await signUp.takeCode(' friend-of-anna ');
      expect(signUp.code, 'friend-of-anna');
      await create(signUp);
      expect(desk.accounts, contains('anna'));
    });

    test('that was used up meanwhile has to be given again', () async {
      await open();
      wants([
        ['m.login.registration_token'],
      ]);
      final signUp = (await begin())!;
      await signUp.takeCode('friend-of-anna');
      desk.codes.clear();
      await expectLater(create(signUp), failsBecause(RefusalReason.wrongCode));
      expect(signUp.code, isNull);
      expect(account!.begunSignUp!.name, isNull);
    });

    test('a server that cannot tell is asked at the end', () async {
      await open();
      wants([
        ['m.login.registration_token'],
      ]);
      final signUp = (await begin())!;
      server.overrides['/register/m.login'] = (_) =>
          (404, {'errcode': 'M_UNRECOGNIZED'});
      server.overrides.remove('/register/m.login.registration_token/validity');
      final register = server.overrides.remove('/register')!;
      server.overrides['/register'] = register;
      await signUp.takeCode('friend-of-anna');
      await create(signUp);
      expect(desk.accounts, contains('anna'));
    });
  });

  group('an email address', () {
    test('is confirmed by a link, sent again or to another one', () async {
      await open();
      wants([
        ['m.login.email.identity'],
      ]);
      final signUp = (await begin())!;
      for (final wrong in ['', 'anna', 'anna@', 'a b@example.test']) {
        await expectLater(
          signUp.sendMail(wrong),
          failsBecause(RefusalReason.mailNotAllowed),
        );
      }
      await signUp.sendMail('anna@example.test');
      await signUp.sendMail(' anna@example.test ');
      await signUp.sendMail('berta@example.test');
      final sent = [
        for (final call in server.called('/register/email')) call.body,
      ];
      expect([for (final s in sent) s['send_attempt']], [1, 2, 1]);
      expect(sent[0]['client_secret'], sent[1]['client_secret']);
      // The first link must not confirm the second address.
      expect(sent[0]['client_secret'], isNot(sent[2]['client_secret']));
      expect(
        sent[0]['client_secret'],
        matches(RegExp(r'^[0-9a-zA-Z.=_-]{40,}$')),
      );

      await expectLater(
        create(signUp),
        failsBecause(RefusalReason.mailNotConfirmed),
      );
      expect(desk.accounts, isNot(contains('anna')));
      desk.isConfirmed = true;
      await create(signUp);
      expect(desk.accounts, contains('anna'));
    });

    test('outlives a lock, and the password does not', () async {
      await open();
      wants([
        ['m.login.email.identity', 'm.login.terms'],
      ]);
      final signUp = (await begin())!..acceptsTerms = true;
      await signUp.sendMail('anna@example.test');
      await expectLater(
        create(signUp),
        failsBecause(RefusalReason.mailNotConfirmed),
      );
      await close();
      expect(await storage.dump(), isNot(contains(secret)));

      await open();
      expect(account!.begunSignUp!.server, 'example.test');
      expect(account!.begunSignUp!.mail, 'anna@example.test');
      expect(account!.begunSignUp!.name, isNull);
      desk.isConfirmed = true;
      final again = (await account!.resumeSignUp())!;
      expect(again.mail, 'anna@example.test');
      expect(again.acceptsTerms, isTrue);
      await create(again);
      expect(account!.identity!.userId, '@anna:example.test');
      expect(server.called('/register/email'), hasLength(1));
    });

    test('is forgotten after a day, or at once', () async {
      await open();
      wants([
        ['m.login.email.identity'],
      ]);
      await (await begin())!.sendMail('anna@example.test');
      expect(account!.begunSignUp, isNotNull);
      now = now.add(const Duration(hours: 25));
      expect(account!.begunSignUp, isNull);
      // Not only hidden: it is gone with the next opening.
      await close();
      await open();
      await close();
      expect(await storage.dump(), isNot(contains('anna@example.test')));
      await open();
      await (await begin())!.sendMail('anna@example.test');
      await account!.forgetSignUp();
      expect(account!.begunSignUp, isNull);
      await close();
      expect(await storage.dump(), isNot(contains('anna@example.test')));
    });

    test('belongs to the server that sent it', () async {
      await open();
      wants([
        ['m.login.email.identity'],
      ]);
      await (await begin())!.sendMail('anna@example.test');
      final other = await account!.beginSignUp(
        await account!.findServer('other.test'),
      );
      expect(other!.mail, isNull);
      // The same name leads to another address by now.
      server.overrides['/.well-known'] = (_) => (
        200,
        {
          'm.homeserver': {'base_url': 'https://evil.example/'},
        },
      );
      expect((await begin())!.mail, isNull);
      expect((await account!.resumeSignUp())!.mail, 'anna@example.test');
      expect(server.calls.last.url.host, 'example.test');
    });
  });

  group('a name', () {
    test('is asked for only if it can be one', () async {
      await open();
      final signUp = (await begin())!;
      await signUp.checkName('anna');
      await expectLater(
        signUp.checkName('taken'),
        failsBecause(RefusalReason.nameTaken),
      );
      for (final wrong in ['', 'Ann a', '@anna:example.test', '12']) {
        await expectLater(
          signUp.checkName(wrong),
          failsBecause(RefusalReason.nameNotAllowed),
        );
        await expectLater(
          create(signUp, name: wrong),
          failsBecause(RefusalReason.nameNotAllowed),
        );
      }
      expect(server.called('/register/available'), hasLength(2));
      expect(asked(), hasLength(1));
    });

    test('and everything else that a server refuses says why', () async {
      await open();
      final signUp = (await begin())!;
      await expectLater(
        signUp.create(name: 'anna', password: 'short', deviceName: 'Test'),
        failsBecause(RefusalReason.weakPassword),
      );
      for (final (code, reason) in [
        ('M_USER_IN_USE', RefusalReason.nameTaken),
        ('M_INVALID_USERNAME', RefusalReason.nameNotAllowed),
        ('M_EXCLUSIVE', RefusalReason.nameNotAllowed),
        ('M_WEAK_PASSWORD', RefusalReason.weakPassword),
        ('M_PASSWORD_TOO_SHORT', RefusalReason.weakPassword),
        ('M_PASSWORD_NO_DIGIT', RefusalReason.weakPassword),
        ('M_THREEPID_IN_USE', RefusalReason.mailTaken),
        ('M_THREEPID_DENIED', RefusalReason.mailNotAllowed),
        ('M_FORBIDDEN', RefusalReason.notAllowed),
      ]) {
        desk.instead = (400, {'errcode': code, 'error': secret});
        await expectLater(create(signUp), failsBecause(reason));
        expect(account!.begunSignUp!.name, isNull, reason: code);
      }
      desk.instead = (
        429,
        {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 120000},
      );
      await expectLater(
        create(signUp),
        throwsA(
          isA<AccountException>()
              .having((e) => e.failure, 'why', AccountFailure.tooManyAttempts)
              .having((e) => e.wait, 'wait', const Duration(minutes: 2)),
        ),
      );
      expect(account!.state, AccountState.signedOut);
      await create(signUp);
      expect(account!.identity!.userId, '@anna:example.test');
    });

    test('an account that waits for approval stays known', () async {
      await open();
      final signUp = (await begin())!;
      desk.instead = (403, {'errcode': 'M_USER_AWAITING_APPROVAL'});
      await expectLater(
        create(signUp),
        failsBecause(RefusalReason.awaitsApproval),
      );
      expect(account!.begunSignUp!.name, 'anna');
    });
  });

  group('after a lost answer', () {
    Future<SignUp> lost({bool isForgotten = false}) async {
      await open();
      final signUp = (await begin())!;
      desk.lost = 1;
      await expectLater(create(signUp), failsWith(AccountFailure.unreachable));
      expect(desk.accounts, contains('anna'));
      expect(account!.state, AccountState.signedOut);
      expect(account!.begunSignUp!.name, 'anna');
      desk.forgets = isForgotten;
      return signUp;
    }

    void expectOne() {
      expect(desk.accounts, hasLength(2));
      expect(account!.identity!.userId, '@anna:example.test');
      final devices = {
        for (final call in [...asked(), ...server.called('/login')])
          ?call.body['device_id'],
      };
      expect(devices, hasLength(1));
      expect(account!.begunSignUp, isNull);
    }

    test('the same question finds the account', () async {
      await create(await lost());
      expectOne();
      await account!.ownIdentity.shows((s) => s.isNewAccount);
    });

    test('also where the server has forgotten the first', () async {
      await create(await lost(isForgotten: true));
      expectOne();
    });

    test('also with another name', () async {
      await create(await lost(isForgotten: true), name: 'anna2');
      expectOne();
    });

    test('also after the app was closed', () async {
      await lost();
      await close();
      expect(await storage.dump(), isNot(contains(secret)));
      await open();
      expect(account!.begunSignUp!.name, 'anna');
      await create((await account!.resumeSignUp())!);
      expect(desk.accounts, hasLength(2));
      expect(account!.identity!.userId, '@anna:example.test');
    });

    test('a name of somebody else is no account of the user', () async {
      await open();
      final signUp = (await begin())!;
      // It got lost on the way there.
      desk.instead = (502, 'nobody there');
      await expectLater(create(signUp), failsWith(AccountFailure.unreachable));
      desk.accounts['anna'] = 'of somebody else';
      await expectLater(create(signUp), failsBecause(RefusalReason.nameTaken));
      expect(account!.begunSignUp!.name, isNull);
      expect(account!.state, AccountState.signedOut);
    });

    test('a pause in between says nothing about the account', () async {
      final signUp = await lost();
      desk.instead = (429, {'errcode': 'M_LIMIT_EXCEEDED'});
      await expectLater(
        create(signUp),
        failsWith(AccountFailure.tooManyAttempts),
      );
      expect(account!.begunSignUp!.name, 'anna');
      await create(signUp);
      expectOne();
    });

    test('nobody is asked twice at once', () async {
      await open();
      final signUp = (await begin())!;
      final first = create(signUp);
      await expectLater(create(signUp), failsWith(AccountFailure.wrongState));
      await first;
      expectOne();
    });
  });

  test('a lock in the middle leaves the name, and no session', () async {
    await open();
    final signUp = (await begin())!;
    final asks = Completer<void>();
    final answers = Completer<void>();
    final usual = server.overrides['/register']!;
    server.overrides['/register'] = (call) async {
      final answer = await usual(call);
      asks.complete();
      await answers.future;
      return answer;
    };
    unawaited(expectLater(create(signUp), throwsA(isA<AccountException>())));
    await asks.future;
    final closed = close();
    answers.complete();
    await closed;
    expect(server.called('/logout'), hasLength(1));
    final rest = await storage.dump();
    expect(rest, isNot(contains(secret)));
    expect(rest, isNot(contains('invented-token')));
    server.overrides['/register'] = usual;
    await open();
    expect(account!.state, AccountState.signedOut);
    expect(account!.begunSignUp!.name, 'anna');
  });

  test('goes on with another account behind it, and asks nobody', () async {
    await open();
    wants([
      ['m.login.registration_token'],
    ]);
    final before = (await begin())!;
    await before.takeCode('friend-of-anna');
    // A phone closes the vault when the app is left, and opens it again.
    await close();
    await open();
    final asked = server.calls.length;
    final signUp = account!.continueSignUp(before)!;
    expect(server.calls, hasLength(asked));
    expect(signUp.code, 'friend-of-anna');
    await create(signUp);
    expect(account!.identity!.userId, '@anna:example.test');
    // The one from before is of no use any more.
    await expectLater(create(before), throwsA(isA<AccountException>()));
    expect(account!.continueSignUp(before), isNull);
  });

  test('a server that signs nobody in is asked with the password', () async {
    await open();
    desk.signsIn = false;
    await create((await begin())!);
    expect(account!.identity!.userId, '@anna:example.test');
    expect(
      server.called('/login').where((c) => c.method == 'POST'),
      hasLength(1),
    );
  });

  test('stages without an end are refused', () async {
    await open();
    final signUp = (await begin())!;
    var count = 0;
    server.overrides['/register'] = (_) => (
      401,
      {
        'flows': [
          {
            'stages': ['m.login.dummy'],
          },
        ],
        'session': 'another-${count++}',
        'completed': ['m.login.dummy'],
      },
    );
    await expectLater(create(signUp), failsWith(AccountFailure.refused));
    expect(count, lessThan(5));
    // One that wants something else than it said.
    server.overrides['/register'] = (_) => (
      401,
      {
        'flows': [
          {
            'stages': ['m.login.terms', 'org.example.quiz'],
          },
        ],
      },
    );
    await expectLater(create(signUp), failsBecause(RefusalReason.notSupported));
  });

  test('nothing goes anywhere but to the server that was found', () async {
    await open();
    server.overrides['/register'] = (call) => call.body.containsKey('auth')
        ? (307, 'https://evil.example/_matrix/client/v3/register')
        : (401, {'flows': desk.flows, 'session': 's'});
    final signUp = (await begin())!;
    server.overrides['/.well-known'] = (_) => (
      200,
      {
        'm.homeserver': {'base_url': 'https://evil.example/'},
      },
    );
    await expectLater(create(signUp), throwsA(isA<AccountException>()));
    expect(server.calls.map((c) => c.url.host).toSet(), {'example.test'});
  });

  group('in the browser', () {
    test('the page for a new account, where there is one', () async {
      final pages = FakeSignIn(server);
      await open();
      Future<Uri> page({required bool isNew}) async =>
          (await account!.beginInBrowser(
            await account!.findServer('example.test'),
            returnTo: returnTo,
            app: introduction,
            isNewAccount: isNew,
          )).page;
      expect(
        (await page(isNew: true)).queryParameters,
        isNot(contains('prompt')),
      );
      pages.metadata['prompt_values_supported'] = ['login', 'create', 7];
      expect((await page(isNew: true)).queryParameters['prompt'], 'create');
      expect(account!.browserSignIn!.isNewAccount, isTrue);
      expect(
        (await page(isNew: false)).queryParameters,
        isNot(contains('prompt')),
      );
      pages.metadata['prompt_values_supported'] = 'create';
      expect(
        (await page(isNew: true)).queryParameters,
        isNot(contains('prompt')),
      );
    });

    test('an account counts as new only without another device', () async {
      final pages = FakeSignIn(server);
      for (final others in [0, 1]) {
        server.overrides['/devices'] = (_) => (
          200,
          {
            'devices': [
              {'device_id': account!.sdkClient!.deviceID},
              for (var i = 0; i < others; i++) {'device_id': 'OTHER$i'},
            ],
          },
        );
        await open();
        final begun = await account!.beginInBrowser(
          await account!.findServer('example.test'),
          returnTo: returnTo,
          app: introduction,
          isNewAccount: true,
        );
        await account!.finishInBrowser(pages.answerTo(begun));
        final status = await account!.ownIdentity.reaches(
          IdentityState.missing,
        );
        expect(status.isNewAccount, others == 0);
        await account!.signOut(loseKeys: true);
        await close();
      }
    });
  });

  test('only the account that was made counts as new after a crash', () async {
    for (final (address, isNew) in [
      ('https://example.test', true),
      // The same name, but an old account somewhere else.
      ('https://other.test', false),
    ]) {
      server.overrides.remove('/login');
      await open();
      await account!.signInTo(server);
      await close();
      // The program ended after the session was stored.
      await storage.inspect(
        'matrix_trust',
        (db) => db.insert('own_identity', {
          'name': 'signUp',
          'value': jsonEncode({
            'name': 'example.test',
            'address': address,
            'device_id': 'FAKEDEVICE',
            'until': now.add(const Duration(hours: 1)).millisecondsSinceEpoch,
            'user': 'alice',
          }),
        }),
      );
      await open();
      expect(account!.ownIdentity.status.isNewAccount, isNew, reason: address);
      expect(account!.begunSignUp, isNull);
      await account!.signOut(loseKeys: true);
      await close();
    }
  });

  test('a device of somebody else gets no identity and no key', () async {
    account = await storage.openAccount(
      httpClient: server,
      now: () => now,
      profile: const WorkplaceProfile(KeptDays.seven),
      chosenChats: const {},
    );
    await create((await begin())!);
    await account!.reaches(AccountState.online);
    final own = account!.ownIdentity;
    expect(own.status.isNewAccount, isFalse);
    await expectLater(
      own.setUpNew(approve: (_) async => fail('nobody is asked')),
      throwsA(isA<AccountException>()),
    );
    expect(own.heldKey, isNull);
    await close();
    final rows = await storage.inspect(
      'matrix_trust',
      (db) => db.query('own_identity'),
    );
    expect(
      rows.map((row) => row['name']),
      isNot(anyElement(isIn(['origin', 'held', 'signUp']))),
    );
  });

  test('what is kept can be read by a later version', () async {
    await open();
    wants([
      ['m.login.registration_token', 'm.login.email.identity'],
    ]);
    final signUp = (await begin())!;
    await signUp.takeCode('friend-of-anna');
    await signUp.sendMail('anna@example.test');
    await close();
    final text = await storage.inspect(
      'matrix_trust',
      (db) async =>
          (await db.query(
                'own_identity',
                where: "name = 'signUp'",
              )).single['value']!
              as String,
    );
    expect((jsonDecode(text) as Map).keys, {
      'name', 'address', 'device_id', 'until', 'code', 'mail', 'secret', 'id',
      'times', //
    });
    for (final broken in ['{}', 'x', '{"name":7}', 'null']) {
      await storage.inspect(
        'matrix_trust',
        (db) => db.update('own_identity', {
          'value': broken,
        }, where: "name = 'signUp'"),
      );
      await open();
      expect(account!.begunSignUp, isNull);
      await close();
    }
  });
}
