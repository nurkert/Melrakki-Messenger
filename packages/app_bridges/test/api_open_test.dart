// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/testing.dart';
import 'package:test/test.dart';

import 'api_scene.dart';
import 'support.dart';

const _login = LoginId('15550100');

/// Who gets what, and that nobody gets anything by default.
void main() {
  final book = testBook();
  late InventedApi api;
  late InventedTokens tokens;
  setUp(() {
    api = InventedApi();
    tokens = InventedTokens();
  });

  Future<ApiOpening> open({
    Set<ApiRisk>? risks,
    ApiConsent? consent,
    ApiAddress? address,
    ConfirmedBridge? bridge,
    String profile = 'example',
  }) async {
    final confirmed = bridge ?? await bridgeFor();
    return openApi(
      bridge: confirmed,
      address: address ?? testAddress,
      profile: book[profile]!,
      line: api,
      tokens: tokens,
      holds: () => api.isConfirmed,
      looksLikeOwnKey: isInventedKey,
      hasPasskeys: false,
      consent:
          consent ??
          (risks == null ? null : agreedTo(confirmed, risks, address: address)),
    );
  }

  /// Nothing left at all, and no token was even asked for.
  void expectSilence() {
    expect(api.seen, isEmpty);
    expect(tokens.identities + tokens.accesses, 0);
    expect(api.isClosed, isTrue);
  }

  test('a new address is asked about once, and then works', () async {
    final opening = await open();
    final question = (opening as ApiWantsConsent).question;
    expect(question.risks, {ApiRisk.newAddress});
    expect(question.address, testAddress);
    expectSilence();
    api = InventedApi();
    final opened = await open(consent: question.agree());
    final way = (opened as ApiOpened).connector;
    expect(way.secretTrail, SecretTrail.none);
    expect(api.seen.map((request) => request.token).toSet(), {
      'openid:invented-identity-1',
    });
    expect(api.seen.first.query, {'user_id': alice});
    await way.close();
  });

  test('a consent counts for one bridge at one address only', () async {
    final bridge = await bridgeFor();
    final other = agreedTo(bridge, {...ApiRisk.values});
    for (final consent in [
      agreedTo(bridge, {
        ...ApiRisk.values,
      }, address: ApiAddress('https://bridges.matrix.test/other')),
      agreedTo(await bridgeFor(isSecond: true), {...ApiRisk.values}),
      agreedTo(await bridgeFor(bot: '@otherbot:matrix.test'), {
        ...ApiRisk.values,
      }),
    ]) {
      expect(await open(consent: consent), isA<ApiWantsConsent>());
      expectSilence();
    }
    api = InventedApi();
    expect(await open(consent: other), isA<ApiOpened>());
  });

  for (final (what, address, bot) in [
    ('at a foreign address', 'https://bridges.example.org', exampleBot),
    (
      'with a bot of another server',
      'https://bridges.matrix.test',
      '@bot:example.org',
    ),
    (
      'at an address that only ends like the server',
      'https://evil-matrix.test',
      exampleBot,
    ),
  ]) {
    test('a bridge $what needs consent for the identity token', () async {
      api.bot = bot;
      final bridge = await bridgeFor(bot: bot);
      final at = ApiAddress(address);
      final opening = await open(bridge: bridge, address: at);
      expect((opening as ApiWantsConsent).question.risks, {
        ApiRisk.newAddress,
        ApiRisk.identityTokenOutside,
      });
      expectSilence();
      final half = await open(
        bridge: bridge,
        address: at,
        risks: {ApiRisk.newAddress},
      );
      expect((half as ApiWantsConsent).question.risks, {
        ApiRisk.identityTokenOutside,
      });
      expectSilence();
      api = InventedApi(bot: bot);
      expect(
        await open(bridge: bridge, address: at, consent: half.question.agree()),
        isA<ApiOpened>(),
      );
    });

    test('a bridge $what never gets the access token', () async {
      api
        ..bot = bot
        ..takesIdentity = false;
      final opening = await open(
        bridge: await bridgeFor(bot: bot),
        address: ApiAddress(address),
        risks: {...ApiRisk.values},
      );
      expect((opening as ApiNotOpened).reason, FailReason.notAllowed);
      expect(tokens.accesses, 0);
    });
  }

  test('an address that the own server names is one of its own', () async {
    final address = ApiAddress('https://b.example.org', isNamedByServer: true);
    final opening = await open(address: address);
    expect((opening as ApiWantsConsent).question.risks, {ApiRisk.newAddress});
  });

  group('the access token', () {
    test('is asked for only after two refused identity tokens', () async {
      api.takesIdentity = false;
      final opening = await open(risks: newAddress);
      final question = (opening as ApiWantsConsent).question;
      expect(question.risks, {ApiRisk.accessToken});
      expect(question.agreed, newAddress);
      expect(tokens.identities, 2);
      expect(tokens.accesses, 0);

      api = InventedApi()..takesIdentity = false;
      final opened = await open(consent: question.agree());
      final way = (opened as ApiOpened).connector;
      expect(api.seen.last.token, InventedTokens.accessToken);
      // The other one is tried first, every time.
      expect(api.seen.first.token, startsWith('openid:'));
      await way.close();
    });

    test('stays where it is as long as the other one works', () async {
      final opened = await open(risks: {...ApiRisk.values});
      expect(opened, isA<ApiOpened>());
      expect(tokens.accesses, 0);
    });

    test('that is refused too is the end', () async {
      api
        ..takesIdentity = false
        ..takesAccess = false;
      final opening = await open(risks: {...ApiRisk.values});
      expect((opening as ApiNotOpened).reason, FailReason.notAllowed);
      expect(tokens.accesses, 2);
    });

    test('is not wanted by a program in front of the bridge', () async {
      api.instead = (_) => const ApiReply(401, '<html>Who are you?</html>');
      final opening = await open(risks: {...ApiRisk.values});
      expect((opening as ApiNotOpened).reason, FailReason.notAllowed);
      expect(tokens.accesses, 0);
    });
  });

  test('another bot behind the address is the end of it', () async {
    api.bot = '@otherbot:matrix.test';
    final opening = await open(risks: newAddress);
    expect((opening as ApiNotOpened).reason, FailReason.otherBridge);
    expect(api.seen, hasLength(1));
  });

  test('another service behind the address is the end of it', () async {
    final opening = await open(risks: newAddress, profile: 'mautrix-signal');
    expect((opening as ApiNotOpened).reason, FailReason.otherBridge);
  });

  test('the account has to be the one that confirmed the bridge', () async {
    tokens = InventedTokens(user: '@bob:matrix.test');
    final opening = await open(risks: newAddress);
    expect((opening as ApiNotOpened).reason, FailReason.notAllowed);
    expectSilence();
  });

  test('without a token nothing is sent', () async {
    tokens.fault = StateError('syt_secret');
    final opening = await open(risks: newAddress);
    expect((opening as ApiNotOpened).reason, FailReason.unreachable);
    expect(api.seen, isEmpty);
  });

  for (final (what, reply, reason) in [
    ('a redirect', const ApiReply(302, ''), FailReason.unreachable),
    ('no bridge', const ApiReply(404, 'Not found'), FailReason.unreachable),
    ('a gap', const ApiReply(502, 'Bad gateway'), FailReason.unreachable),
    ('no JSON', const ApiReply(200, 'Hello'), FailReason.notUnderstood),
    ('no object', const ApiReply(200, '[]'), FailReason.notUnderstood),
    ('no bot', const ApiReply(200, '{}'), FailReason.notUnderstood),
    (
      'a user who may not',
      InventedApi.error(403, 'M_FORBIDDEN'),
      FailReason.notAllowed,
    ),
    (
      'brackets without an end',
      ApiReply(200, '[' * 400000),
      FailReason.notUnderstood,
    ),
  ]) {
    test('$what: the chat stays', () async {
      api.instead = (_) => reply;
      final opening = await open(risks: newAddress);
      expect((opening as ApiNotOpened).reason, reason);
      expect(api.isClosed, isTrue);
    });
  }

  test('a bridge without v4 is asked in v3', () async {
    api.speaks = 3;
    expect(await open(risks: newAddress), isA<ApiOpened>());
    expect(api.seen.map((request) => request.path), [
      '/v4/whoami',
      '/v3/whoami',
      '/v3/capabilities',
    ]);
  });

  test('a bridge that does not know its abilities can still sign in', () async {
    api.instead = (request) => request.path.endsWith('/capabilities')
        ? InventedApi.error(404, 'M_UNRECOGNIZED')
        : null;
    final opened = await open(risks: newAddress);
    final abilities = await (opened as ApiOpened).connector.abilities();
    expect(abilities.actions, isEmpty);
    expect(abilities.signInMethods, isNotEmpty);
  });

  group('later,', () {
    apiScene('a token is renewed before it ends', (s) {
      s.pass(const Duration(minutes: 57));
      s.wait(s.connector.abilities());
      expect(s.tokens.identities, 1);
      s.pass(const Duration(minutes: 2));
      s.wait(s.connector.abilities());
      expect(s.tokens.identities, 2);
      expect(s.api.seen.last.token, 'openid:invented-identity-2');
    });

    apiScene('a refused token is renewed once, and the bot is checked', (s) {
      var refused = 0;
      s.api.instead = (request) =>
          request.path.contains('/create_dm') && refused++ == 0
          ? InventedApi.error(401, 'M_UNKNOWN_TOKEN')
          : null;
      final before = s.api.seen.length;
      s.wait(
        s.connector.people!.startChat(const LoginId('15550100'), '15550111'),
      );
      expect(s.api.seen.skip(before).map((request) => request.path), [
        '/v3/create_dm/15550111',
        '/v4/whoami',
        '/v3/create_dm/15550111',
      ]);
    }, accounts: {'15550100': 'CONNECTED'});

    for (final (what, pause) in [
      ('after a minute', const Duration(minutes: 2)),
      ('after a break', Duration.zero),
    ]) {
      apiScene('another bot $what gets no entry', (s) {
        s.start('phone');
        s.pass(pause);
        if (pause == Duration.zero) {
          var isFirst = true;
          s.api.instead = (request) {
            if (!isFirst || !request.path.contains('/step/')) return null;
            isFirst = false;
            s.api.bot = '@otherbot:matrix.test';
            throw const ApiLineBroken(isSent: false);
          };
        } else {
          s.api.bot = '@otherbot:matrix.test';
        }
        s
          ..answer({'phone': '+15550100'})
          ..pass();
        expect(s.failure, FailReason.otherBridge);
        expect(s.api.taken, 0);
        final count = s.api.seen.length;
        expect(
          () => s.wait(s.connector.abilities()),
          throwsA(
            isA<BridgeFailure>().having(
              (failure) => failure.reason,
              'reason',
              FailReason.otherBridge,
            ),
          ),
        );
        s.connector.status.listen((_) {});
        s.pass(const Duration(minutes: 10));
        expect(s.api.seen, hasLength(count));
      });
    }

    for (final (what, fails) in [('a minute', false), ('a break', true)]) {
      apiScene('another bot after $what gets no request either', (s) {
        final people = s.connector.people!;
        if (fails) {
          s.api.isDown = true;
          expect(
            () => s.wait(people.contacts(_login)),
            throwsA(isA<BridgeFailure>()),
          );
          s.api.isDown = false;
        } else {
          s.pass(const Duration(seconds: 61));
        }
        s.api.bot = '@otherbot:matrix.test';
        expect(
          () => s.wait(people.startChat(_login, '15550111')),
          throwsA(isA<BridgeFailure>()),
        );
        expect(s.requests('/create_dm'), isEmpty);
      }, accounts: {'15550100': 'CONNECTED'});
    }

    apiScene('a program in front of the bridge ends the check too', (s) {
      final people = s.connector.people!;
      s.api.instead = (_) => const ApiReply(502, 'Bad gateway');
      expect(
        () => s.wait(people.contacts(_login)),
        throwsA(isA<BridgeFailure>()),
      );
      s.api
        ..instead = null
        ..bot = '@otherbot:matrix.test';
      expect(
        () => s.wait(people.startChat(_login, '15550111')),
        throwsA(isA<BridgeFailure>()),
      );
      expect(s.requests('/create_dm'), isEmpty);
    }, accounts: {'15550100': 'CONNECTED'});

    test('a clock that is set back does not keep the check', () async {
      final bridge = await bridgeFor();
      var now = DateTime(2026, 3);
      final opened = await openApi(
        bridge: bridge,
        address: testAddress,
        profile: book['example']!,
        line: api,
        tokens: tokens,
        holds: () => api.isConfirmed,
        looksLikeOwnKey: isInventedKey,
        hasPasskeys: false,
        consent: agreedTo(bridge, newAddress),
        now: () => now,
      );
      final way = (opened as ApiOpened).connector;
      now = now.subtract(const Duration(days: 1));
      api.bot = '@otherbot:matrix.test';
      await expectLater(
        way.people!.startChat(_login, '15550111'),
        throwsA(isA<BridgeFailure>()),
      );
      expect(api.seen.where((one) => one.path.contains('dm')), isEmpty);
      await way.close();
    });

    apiScene('every entry is preceded by a check of the bot', (s) {
      s
        ..start('phone')
        ..answer({'phone': '+15550100'})
        ..answer({'code': '12345'});
      final paths = [for (final request in s.api.seen) request.path];
      for (final (i, path) in paths.indexed) {
        if (path.contains('/step/')) expect(paths[i - 1], endsWith('/whoami'));
      }
      expect(s.requests('/step/'), hasLength(2));
      s.api.bot = '@otherbot:matrix.test';
      s.answer({'password': 'right horse'});
      expect(s.failure, FailReason.otherBridge);
      expect(s.requests('/step/'), hasLength(2));
    });

    apiScene('the access token is not used without a question', (s) {
      s.api.takesIdentity = false;
      s.pass(const Duration(minutes: 2));
      expect(
        () => s.wait(s.connector.abilities()),
        throwsA(isA<BridgeFailure>()),
      );
      s.start('phone');
      expect(s.failure, FailReason.notAllowed);
      expect(s.tokens.accesses, 0);
    });

    apiScene('a bridge that forgets v4 is asked in v3 again', (s) {
      s.api.speaks = 3;
      s.wait(s.connector.abilities());
      s
        ..start('approve')
        ..pass();
      expect(s.done, '15550100');
      expect(s.requests('/login/start').single.path, startsWith('/v3/'));
    });
  });

  test('nothing of it says what it holds', () async {
    const secret = Secret('invented');
    final address = Uri.parse('https://example.com/resolve/+15550100');
    for (final thing in <Object>[
      secret,
      ApiRequest(
        method: ApiMethod.post,
        address: address,
        token: secret,
        body: secret,
        limit: Duration.zero,
        maxBytes: 1,
      ),
      const ApiReply(200, 'invented'),
      const ApiLineBroken(),
      const BridgeFailure(FailReason.notFound),
    ]) {
      expect('$thing', isNot(contains('invented')));
      expect('$thing', isNot(contains('1555')));
    }
  });

  group('a bridge that has stopped', () {
    test('is not opened, and no token is asked for', () async {
      api.isConfirmed = false;
      for (final risks in [null, newAddress]) {
        final opening = await open(risks: risks);
        expect((opening as ApiNotOpened).reason, FailReason.notConfirmed);
        expectSilence();
      }
    });

    test('while a token is on its way does not get it', () async {
      final given = Completer<void>();
      tokens.patience = given.future;
      final opening = open(risks: newAddress);
      while (tokens.identities == 0) {
        await Future<void>.value();
      }
      api.isConfirmed = false;
      given.complete();
      expect((await opening as ApiNotOpened).reason, FailReason.notConfirmed);
      expect(api.sent, isEmpty);
    });

    test('between the two tokens does not cause the second one', () async {
      api
        ..takesIdentity = false
        ..instead = (_) {
          if (tokens.identities == 2) api.isConfirmed = false;
          return null;
        };
      final opening = await open(risks: {...ApiRisk.values});
      expect((opening as ApiNotOpened).reason, FailReason.notConfirmed);
      expect(tokens.accesses, 0);
    });

    test('is known from the registry itself', () async {
      final (registry, bridge) = await confirmedForTest(
        account: alice,
        bot: exampleBot,
      );
      final opened = await openApi(
        bridge: bridge,
        address: testAddress,
        profile: book['example']!,
        line: api,
        tokens: tokens,
        holds: () => registry.holds(bridge),
        looksLikeOwnKey: isInventedKey,
        hasPasskeys: false,
        consent: agreedTo(bridge, newAddress),
      );
      final way = (opened as ApiOpened).connector;
      final before = api.sent.length;
      await registry.remove(bridge.id);
      await expectLater(
        way.abilities(),
        throwsA(
          isA<BridgeFailure>().having(
            (failure) => failure.reason,
            'reason',
            FailReason.notConfirmed,
          ),
        ),
      );
      expect(api.sent, hasLength(before));
      await way.close();
    });

    /// Stops it, and checks at the end that nothing went there afterwards.
    void stopScene(
      String what,
      void Function(ApiScene s, void Function() stop) body, {
      Map<String, String> accounts = const {},
    }) => apiScene(what, (s) {
      int? sent;
      late int given;
      body(s, () {
        s.api.isConfirmed = false;
        sent = s.api.sent.length;
        given = s.tokens.identities + s.tokens.accesses;
      });
      s.pass(const Duration(hours: 2));
      unawaited(s.connector.close());
      s.pass(const Duration(minutes: 1));
      expect(s.api.sent, hasLength(sent!), reason: 'no cancel either');
      expect(s.tokens.identities + s.tokens.accesses, given);
    }, accounts: accounts);

    stopScene('gets no entry of a sign-in that has begun', (s, stop) {
      s
        ..start('phone')
        ..answer({'phone': '+15550100'});
      stop();
      s.answer({'code': '12345'});
      expect(s.failure, FailReason.notConfirmed);
    });

    stopScene('gets no entry again after a lost answer', (s, stop) {
      s.start('phone');
      s.api.instead = (request) {
        if (!request.path.contains('/step/')) return null;
        stop();
        throw const ApiLineBroken();
      };
      s
        ..answer({'phone': '+15550100'})
        ..pass();
      expect(s.failure, FailReason.notConfirmed);
    });

    stopScene('is not asked for the next code', (s, stop) {
      s.start('qr', time: const Duration(milliseconds: 500));
      expect(s.step, isA<ShowStep>());
      stop();
      s.pass();
      expect(s.failure, FailReason.notConfirmed);
    });

    stopScene('is not believed when it says that it is done', (s, stop) {
      s.start('approve', time: const Duration(milliseconds: 500));
      stop();
      s.pass(const Duration(seconds: 3));
      expect(s.failure, FailReason.notConfirmed);
    });

    stopScene('is not told of a cancel, which is said', (s, stop) {
      s.start('phone');
      stop();
      expect(s.wait(s.signIn.cancel()), CancelResult.mayRunOutLater);
    });

    stopScene('is asked nothing by the status or a sign-out', (s, stop) {
      final news = <BridgeStatus>[];
      s.connector.status.listen(news.add);
      s.pass(const Duration(seconds: 1));
      stop();
      s.pass(const Duration(minutes: 5));
      expect(news.last.isReachable, isFalse);
      expect(
        () => s.wait(s.connector.signOut(_login)),
        throwsA(
          isA<BridgeFailure>().having(
            (failure) => failure.reason,
            'reason',
            FailReason.notConfirmed,
          ),
        ),
      );
    }, accounts: {'15550100': 'CONNECTED'});
  });

  group('an address', () {
    test('is read as it is meant', () {
      for (final (text, value) in [
        ('https://bridges.example.org', 'https://bridges.example.org'),
        ('bridges.example.org/signal/', 'https://bridges.example.org/signal'),
        (' https://a.example:443/ ', 'https://a.example'),
        ('https://a.example:8443', 'https://a.example:8443'),
        ('https://a.example/x/_matrix/provision/v3/', 'https://a.example/x'),
        ('https://192.0.2.1', 'https://192.0.2.1'),
      ]) {
        expect(ApiAddress(text).value, value);
      }
    });

    test('is refused if two programs could read it differently', () {
      for (final text in [
        '',
        'http://a.example',
        'http://localhost:1',
        'ftp://a.example',
        'https://user@a.example',
        'https://a.example@b.example',
        'https://a.example\\@b.example',
        'https://a.example?x=1',
        'https://a.example#x',
        'https://a.example/%2e%2e',
        'https://a.example/../b',
        'https://a..example',
        'https://A.example',
        'https://\u0430.example',
        'https://a.example:0',
        'https://a.example:99999',
        'https://a.example/\nx',
        'https://${'a' * 600}.example',
      ]) {
        expect(() => ApiAddress(text), throwsFormatException, reason: text);
      }
      expect(
        ApiAddress('http://127.0.0.1:1', allowLoopback: true).value,
        'http://127.0.0.1:1',
      );
      expect(
        () => ApiAddress('http://192.0.2.1:1', allowLoopback: true),
        throwsFormatException,
      );
    });

    test('of a call encodes what comes from elsewhere', () {
      expect(
        '${testAddress.call(3, ['create_dm', 'a/b?c#ä'], {'user_id': '@a:b&c=d'})}',
        'https://bridges.matrix.test/example/_matrix/provision/v3/create_dm/'
            'a%2Fb%3Fc%23%C3%A4?user_id=%40a%3Ab%26c%3Dd',
      );
    });

    test('is named by the server in a public file', () async {
      api.instead = (request) {
        expect(
          '${request.address}',
          'https://matrix.test/.well-known/matrix/mautrix',
        );
        expect(request.token, isNull);
        return InventedApi.json({
          'fi.mau.bridges': [
            'https://bridges.example.org/signal',
            'http://bridges.example.org/plain',
            7,
            'https://bridges.example.org/signal',
            for (var i = 0; i < 99; i++) 'https://b$i.example.org',
          ],
        });
      };
      final named = await ApiAddress.namedByServer(api, 'matrix.test:8448');
      expect(named.first.value, 'https://bridges.example.org/signal');
      expect(named.every((address) => address.isNamedByServer), isTrue);
      expect(named.length, lessThan(20));
      expect(tokens.identities, 0);
    });

    test('is not named where there is nothing to read', () async {
      for (final reply in [
        const ApiReply(404, ''),
        const ApiReply(302, ''),
        const ApiReply(200, '<html>'),
        const ApiReply(200, '[]'),
        const ApiReply(200, '{"fi.mau.bridges": "https://a.example"}'),
      ]) {
        api.instead = (_) => reply;
        expect(await ApiAddress.namedByServer(api, 'matrix.test'), isEmpty);
      }
      api.isDown = true;
      expect(await ApiAddress.namedByServer(api, 'matrix.test'), isEmpty);
      expect(await ApiAddress.namedByServer(api, '[::1]:1'), isEmpty);
    });
  });
}
