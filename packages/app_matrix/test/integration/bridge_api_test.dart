// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' show AccountState;
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show Logs;

import '../support/bridge.dart';
import '../support/homeserver.dart';
import '../support/storage.dart';

const _codes = {'code': '12345', 'password': 'right horse'};

/// Never part of anything honest, so a search for them means something.
const _wrongCode = '98134576';
const _wrongPassword = 'battery-staple-7731';
const _wrongCookie = 'invented-cookie-5519';

/// The API of the simulated bridge, whose framework is the real one, with a real
/// OpenID token. See server/simulated/bridge/main.go for what it accepts.
void main() {
  if (bridgeApi == null || homeserver == null) {
    test('the simulated bridge', () {}, skip: 'BRIDGE_API is not set');
    return;
  }

  final book = testProfiles();
  final address = ApiAddress(
    bridgeApi!,
    // The test server has no web server of its own that could name it.
    isNamedByServer: true,
    allowLoopback: true,
  );
  final printed = <String>[];
  late Storage storage;
  late MatrixAccount account;
  late String user;
  late ConfirmedBridge bridge;
  final ways = <BridgeConnector>[];
  var isConfirmed = true;
  final lines = <WatchedLine>[];
  final rooms = <TalkRoom>[];

  setUpAll(loadLibrary);
  setUp(() async {
    // Its files show what somebody with the key could find.
    storage = await Storage.temporary(isPlain: true);
    account = await storage.openAccount();
    user = await register('bridge');
    await account.signInAs(user);
    await account.reaches(AccountState.online);
    bridge = await bridgeFor(account.apiTokens.user);
  });
  tearDown(() async {
    for (final way in ways) {
      await way.close();
    }
    for (final room in rooms) {
      await room.close();
    }
    isConfirmed = true;
    ways.clear();
    lines.clear();
    rooms.clear();
    await account.close();
    storage.delete();
  });

  Future<ApiOpening> open({
    ApiTokens? tokens,
    ConfirmedBridge? confirmed,
    Set<ApiRisk> risks = const {ApiRisk.newAddress},
  }) async {
    final line = WatchedLine();
    lines.add(line);
    final one = confirmed ?? bridge;
    final opening = await openApi(
      bridge: one,
      address: address,
      profile: book['example']!,
      line: line,
      tokens: tokens ?? account.apiTokens,
      holds: () => isConfirmed,
      looksLikeOwnKey: (_) => false,
      hasPasskeys: true,
      consent: ApiConsent(
        bridge: one.id,
        bot: one.bot,
        address: address.value,
        risks: risks,
      ),
    );
    if (opening case ApiOpened(:final connector)) ways.add(connector);
    return opening;
  }

  Future<BridgeConnector> opened() async =>
      ((await open()) as ApiOpened).connector;

  /// Signs in with [flow] and returns how it ended. [entries] answers by the ID
  /// of the field; one with several entries gets them one after the other.
  Future<SignInStep> signIn(
    BridgeConnector way,
    String flow, {
    Map<String, List<String>> entries = const {},
    LoginId? renew,
    List<SignInStep>? steps,
    Future<void> Function(SignIn signIn, SignInStep step)? onStep,
  }) async {
    final left = {
      for (final MapEntry(:key, :value) in entries.entries) key: [...value],
    };
    final running = await way.signIn(
      SignInMethod(id: flow, kind: SignInKind.other),
      renew: renew,
    );
    late SignInStep last;
    await for (final step in running.steps) {
      last = step;
      steps?.add(step);
      if (onStep != null) await onStep(running, step);
      final ids = switch (step) {
        AskStep(:final fields) => [for (final field in fields) field.id],
        WebStep(:final page) => [for (final value in page.values) value.id],
        PasskeyStep() => [PasskeyStep.answerId],
        _ => const <String>[],
      };
      if (ids.isEmpty) continue;
      final values = <String, Secret>{};
      for (final id in ids) {
        final own = left[id];
        final entry = own == null || own.isEmpty ? _codes[id] : own.removeAt(0);
        if (entry != null) values[id] = Secret(entry);
      }
      unawaited(
        running
            .answer(step.id, SignInAnswer(values))
            .onError<EntryException>((_, _) {}),
      );
    }
    return last;
  }

  Future<Set<String>> accountsOf(BridgeConnector way) async => {
    for (final login in (await way.status.first).logins) login.id.value,
  };

  var next = 0;

  /// A number that no other test has, since an account belongs to one person.
  String number() =>
      '+1555${(DateTime.now().millisecondsSinceEpoch + next++) % 10000000}';

  test('every way to sign in comes to its right end', () async {
    final way = await opened();
    final abilities = await way.abilities();
    expect(abilities.signInMethods.map((method) => method.id).toSet(), {
      ...['qr', 'qr-timeout', 'code', 'phone', 'cookies', 'select'],
      ...['page', 'approve', 'passkey', 'late', 'fail'],
    });

    // A code that is renewed twice, then a password.
    final steps = <SignInStep>[];
    final scanned = await signIn(
      way,
      'qr',
      entries: {
        'password': [_wrongPassword, 'right horse'],
      },
      steps: steps,
    );
    final codes = steps.whereType<ShowStep>().toList();
    expect(codes.map((code) => code.revision), [1, 2, 3]);
    expect(codes.map((code) => code.id).toSet(), hasLength(1));
    expect(
      steps.whereType<AskStep>().last.problem?.reason,
      FailReason.wrongInput,
    );
    expect((scanned as SignInDone).login.id.value, '15550100');
    await way.signOut(scanned.login.id);
    expect(await accountsOf(await opened()), isEmpty);

    final phone = number();
    final called = await signIn(
      way,
      'phone',
      entries: {
        'phone': [phone],
        'code': [_wrongCode, '12345'],
      },
    );
    expect((called as SignInDone).login.id.value, phone.substring(1));
    expect(called.login.state, LoginState.connected);

    final paired = number();
    steps.clear();
    final linked = await signIn(
      way,
      'code',
      entries: {
        'phone': [paired],
      },
      steps: steps,
    );
    expect(steps.whereType<ShowStep>().single.kind, ShowKind.code);
    expect((linked as SignInDone).login.id.value, paired.substring(1));

    // These always bring the same account.
    for (final (flow, entries) in [
      (
        'cookies',
        {
          'sessionid': ['invented-right'],
          'csrftoken': ['invented'],
        },
      ),
      (
        // Connected only after the bridge has said that it worked.
        'page',
        {
          'session': ['invented'],
          'visible': ['invented'],
        },
      ),
      (
        'select',
        {
          'way': ['app'],
        },
      ),
      (
        'select',
        {
          'way': ['sms'],
        },
      ),
      ('approve', const <String, List<String>>{}),
      (
        'passkey',
        {
          PasskeyStep.answerId: ['{"id":"invented"}'],
        },
      ),
    ]) {
      final end = await signIn(way, flow, entries: entries);
      expect(end, isA<SignInDone>(), reason: flow);
      await way.signOut((end as SignInDone).login.id);
    }

    for (final (flow, reasons) in [
      // A bridge before v4 does not say why.
      ('qr-timeout', {FailReason.bridgeError, FailReason.expired}),
      ('late', {FailReason.bridgeError, FailReason.expired}),
      ('fail', {FailReason.bridgeError}),
    ]) {
      final end = await signIn(way, flow);
      expect(reasons, contains((end as SignInFailed).reason), reason: flow);
    }
    final refused = await signIn(
      way,
      'cookies',
      entries: {
        'sessionid': [_wrongCookie],
        'csrftoken': ['invented'],
      },
    );
    expect((refused as SignInFailed).reason, FailReason.bridgeError);
  });

  test('an account that was there before proves nothing', () async {
    final way = await opened();
    final phone = number();
    final entries = {
      'phone': [phone],
    };
    expect(await signIn(way, 'phone', entries: entries), isA<SignInDone>());
    final again = await signIn(way, 'phone', entries: entries);
    expect((again as SignInFailed).reason, FailReason.alreadySignedIn);
  });

  test('cancel, and a restart of the bridge in the middle', () async {
    final way = await opened();
    for (final flow in ['qr', 'phone', 'late']) {
      CancelResult? result;
      final end = await signIn(
        way,
        flow,
        onStep: (running, step) async {
          final isReady = flow == 'late'
              ? lines.single.paths.last.contains('/login/start')
              : step is ShowStep || step is AskStep;
          if (result == null && isReady) result = await running.cancel();
        },
      ).timeout(const Duration(seconds: 30), onTimeout: () => fail(flow));
      expect((end as SignInFailed).reason, FailReason.cancelled);
      if (flow != 'late') expect(result, CancelResult.cancelled);
    }

    var isRestarted = false;
    final end = await signIn(
      way,
      'phone',
      entries: {
        'phone': [number()],
      },
      onStep: (_, step) async {
        if (step is! AskStep || isRestarted) return;
        isRestarted = true;
        await restartBridge();
      },
    );
    expect(isRestarted, isTrue);
    expect((end as SignInFailed).reason, FailReason.lost);
    // And it goes on.
    final retried = await signIn(
      way,
      'phone',
      entries: {
        'phone': [number()],
      },
    );
    expect(retried, isA<SignInDone>());
  });

  test(
    'a new code begins the sign-in again, and no entry goes twice',
    () async {
      final way = await opened();
      final wrong = number();
      final right = number();
      var isAgain = false;
      final steps = <SignInStep>[];
      final end = await signIn(
        way,
        'phone',
        entries: {
          'phone': [wrong, right],
        },
        steps: steps,
        onStep: (running, step) async {
          if (isAgain || step.wishes[StepWish.sendAgain] == null) return;
          isAgain = true;
          expect(step.wishes[StepWish.sendAgain], WishWay.anew);
          await running.wish(step.id, StepWish.sendAgain);
        },
      );
      expect((end as SignInDone).login.id.value, right.substring(1));
      // The status of this way is from before.
      expect(await accountsOf(await opened()), {right.substring(1)});
      final asked = [
        for (final step in steps.whereType<AskStep>()) step.fields.first.id,
      ];
      expect(asked, ['phone', 'code', 'phone', 'code', 'password']);
      // Nothing waits, by the word of the bridge and not of an error.
      final check = await way.check(end.login.id);
      final last = await check.steps.last as SignInFailed;
      expect(
        last.reason,
        anyOf(FailReason.notFound, FailReason.notSupported),
        reason: 'the framework knows no check, or none is open',
      );
    },
  );

  test('a stop in the middle of a sign-in', () async {
    final way = await opened();
    late int sent;
    final end = await signIn(
      way,
      'phone',
      entries: {
        'phone': [number()],
      },
      onStep: (_, step) async {
        if (step is! AskStep) return;
        isConfirmed = false;
        sent = lines.single.paths.length;
      },
    );
    expect((end as SignInFailed).reason, FailReason.notConfirmed);
    expect(lines.single.paths, hasLength(sent));
    expect(((await open()) as ApiNotOpened).reason, FailReason.notConfirmed);
  });

  test('people, chats, a group, and a session that ends', () async {
    final way = await opened();
    final phone = number();
    final done = await signIn(
      way,
      'phone',
      entries: {
        'phone': [phone],
      },
    );
    final login = (done as SignInDone).login.id;
    final actions = (await way.abilities()).actions;
    expect(actions, {
      BridgeAbility.contacts,
      BridgeAbility.search,
      BridgeAbility.resolveIdentifier,
      BridgeAbility.createDm,
      BridgeAbility.createGroup,
    });
    final people = way.people!;
    final contacts = await people.contacts(login);
    expect(contacts.map((person) => person.id), [
      '15550111',
      '15550112',
      'lid-91827364550111',
      'lid-91827364550112',
    ]);
    // In the words of the real framework.
    expect(contacts.map((person) => person.numbers), [
      isEmpty,
      isEmpty,
      ['+4915550100200'],
      isEmpty,
    ]);
    // Asked for one person the framework leaves the number out, unless
    // `phone_numbers_in_profile` is on. So only the list helps.
    final one = await people.resolve(login, 'lid-91827364550111');
    expect(one?.numbers, isEmpty);
    expect(contacts.first.user, '@example_15550111:matrix.test');
    expect(await people.search(login, 'anna'), hasLength(2));
    expect(await people.search(login, 'nothing'), isEmpty);
    expect((await people.resolve(login, '+15550111'))?.id, '15550111');
    expect(await people.resolve(login, 'nobody'), isNull);
    await expectLater(
      people.resolve(login, 'broken'),
      throwsA(isA<BridgeFailure>()),
    );
    final chat = await people.startChat(login, '15550111');
    expect(chat, startsWith('!'));
    expect(await people.startChat(login, '15550111'), chat);
    final group = await way.groups!.create(login, [
      contacts.first.user!,
      '@example_15550199:matrix.test',
    ], name: 'Hiking');
    expect(group.chat, startsWith('!'));
    expect(group.notAdded, {'@example_15550199:matrix.test'});

    final isOut = throwsA(
      isA<BridgeFailure>().having(
        (failure) => failure.reason,
        'reason',
        FailReason.notSignedIn,
      ),
    );
    // This name ends the session, see server/simulated.
    await expectLater(people.resolve(login, 'expire'), isOut);
    final status = await (await opened()).status.first;
    expect(status.logins.single.state, LoginState.signInAgain);
    await expectLater(people.contacts(login), isOut);
    final again = await signIn(
      way,
      'phone',
      entries: {
        'phone': [phone],
      },
      renew: login,
    );
    expect((again as SignInDone).login.id, login);
    await way.signOut(login);
    expect(await accountsOf(await opened()), isEmpty);
  });

  test('chat and API know the same accounts by the same IDs', () async {
    final room = await TalkRoom.open(user);
    rooms.add(room);
    final talk = BotTalk(
      profile: book['example']!,
      room: room,
      bot: exampleBot,
      holds: () => true,
      looksLikeOwnKey: (_) => false,
    );
    await talk.learn();
    final inChat = number();
    final running = talk.signIn(
      const SignInMethod(id: 'phone', kind: SignInKind.phone),
    );
    late SignInStep last;
    var isAgain = false;
    await for (final step in running.steps) {
      last = step;
      if (step is! AskStep) continue;
      // The real bot ends it and begins again with its first question.
      if (step.wishes.containsKey(StepWish.sendAgain) && !isAgain) {
        isAgain = true;
        unawaited(running.wish(step.id, StepWish.sendAgain));
        continue;
      }
      final entry = switch (step.fields.single.label.value) {
        'Phone number' => inChat,
        'Code' => '12345',
        _ => 'right horse',
      };
      await running.answer(
        step.id,
        SignInAnswer({step.fields.single.id: Secret(entry)}),
      );
    }
    expect(isAgain, isTrue);
    final fromChat = (last as SignInDone).login;
    expect(fromChat.id.value, inChat.substring(1));

    final way = await opened();
    final seen = (await way.status.first).logins.single;
    expect(seen.id, fromChat.id);
    expect(seen.state, fromChat.state);
    expect(seen.name.value, fromChat.name.value);

    final inApi = number();
    final end = await signIn(
      way,
      'phone',
      entries: {
        'phone': [inApi],
      },
    );
    final fromApi = (end as SignInDone).login;
    final listed = await talk.accounts();
    expect(listed.isComplete, isTrue);
    expect(listed.logins.map((login) => login.id).toSet(), {
      fromChat.id,
      fromApi.id,
    });
    expect(listed[fromApi.id]?.state, fromApi.state);
    expect(listed[fromApi.id]?.name.value, fromApi.name.value);

    // Both offer the same, in the same words.
    final methods = await talk.signInMethods();
    final offered = (await way.abilities()).signInMethods;
    expect(
      {for (final method in methods) method.id: method.text?.value},
      {for (final method in offered) method.id: method.text?.value},
    );
    await way.signOut(fromChat.id);
    expect((await talk.accounts())[fromChat.id], isNull);
    await talk.close();
  });

  test('who is refused gets nothing more', () async {
    // Another bot than the confirmed one.
    final other = await bridgeFor(
      account.apiTokens.user,
      bot: '@otherbot:matrix.test',
    );
    final foreign = await open(confirmed: other);
    expect((foreign as ApiNotOpened).reason, FailReason.otherBridge);
    expect(
      lines.last.paths.where((path) => !path.endsWith('/whoami')),
      isEmpty,
    );

    // A bridge that takes no OpenID token, as if it could not check it.
    final tokens = _WrongIdentity(account.apiTokens);
    final asked = await open(tokens: tokens);
    expect((asked as ApiWantsConsent).question.risks, {ApiRisk.accessToken});
    expect(lines.last.tokens, {'openid:wrong'});
    final agreed = await open(
      tokens: tokens,
      risks: asked.question.agree().risks,
    );
    expect(agreed, isA<ApiOpened>());
    expect(lines.last.tokens, hasLength(2));
  });

  test('nothing secret is left in files, output or errors', () async {
    final errors = <String>[];
    final entered = [
      _wrongCode,
      _wrongPassword,
      _wrongCookie,
      'right horse',
      'invented-right',
    ];
    await runZoned(
      () async {
        final way = await opened();
        final steps = <SignInStep>[];
        await signIn(
          way,
          'phone',
          entries: {
            'phone': [number()],
            'code': [_wrongCode, '12345'],
            'password': [_wrongPassword, 'right horse'],
          },
          steps: steps,
        );
        await signIn(
          way,
          'cookies',
          entries: {
            'sessionid': [_wrongCookie],
            'csrftoken': ['invented-right'],
          },
          steps: steps,
        );
        for (final step in steps) {
          errors.add('$step');
          if (step case SignInFailed(:final text)) errors.add('${text?.value}');
          if (step case AskStep(:final problem)) {
            errors.add('${problem?.text?.value}');
          }
        }
        for (final failing in [
          () => way.people!.resolve(const LoginId('nobody'), 'broken'),
          () => way.signOut(const LoginId('nobody-at-all')),
        ]) {
          try {
            await failing();
          } on Exception catch (error, trace) {
            errors.add('$error\n$trace');
          }
        }
        expect(errors, isNotEmpty);
      },
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => printed.add(line),
      ),
    );
    await account.close();
    final tokens = lines.single.tokens;
    expect(tokens.single, startsWith('openid:'));
    final secrets = [...entered, tokens.single.substring('openid:'.length)];
    for (final file in storage.directory.listSync(recursive: true)) {
      if (file is! File) continue;
      final text = latin1.decode(file.readAsBytesSync());
      for (final secret in secrets) {
        expect(text.contains(secret), isFalse, reason: file.path);
      }
    }
    final output = [
      ...printed,
      ...errors,
      for (final event in Logs().outputEvents)
        '${event.title}${event.exception}',
    ].join('\n');
    // What the bridge writes itself, at its usual level.
    final log = await bridgeLog();
    expect(log, contains('/login/step/'));
    for (final secret in secrets) {
      expect(output.contains(secret), isFalse);
      expect(log.contains(secret), isFalse, reason: 'the log of the bridge');
    }
  });
}

/// The account, except that no bridge accepts its OpenID token.
final class _WrongIdentity implements ApiTokens {
  _WrongIdentity(this._tokens);

  final ApiTokens _tokens;

  @override
  String get user => _tokens.user;

  @override
  Future<IdentityToken> identity() async =>
      const IdentityToken(Secret('wrong'), validFor: Duration(hours: 1));

  @override
  Future<Secret> access() => _tokens.access();
}
