// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 4))
library;

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide Entries, SignInMethod;
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' hide LoginState;

import '../support/bot_talk.dart' show holds, leftIn;
import '../support/bridge.dart';
import '../support/bridge_book.dart';
import '../support/homeserver.dart';
import '../support/storage.dart';
import '../support/test_accounts.dart';

/// What the page of the service gives. Every one is made for one test, so that
/// it can be searched for.
Map<String, String> _values(String session) => {
  'session': '$session-invented%3A${DateTime.now().microsecondsSinceEpoch}',
  'visible': 'visible-${DateTime.now().microsecondsSinceEpoch}',
};

/// Signing in on the page of the service, as the owner of the connections does
/// it, beside a real bot started by server/with_bridge.py. No screen and no
/// engine: tool/test_bridge_sign_in.sh has both.
void main() {
  if (bridgeApi == null || homeserver == null) {
    test('the simulated bridge', () {}, skip: 'BRIDGE_API is not set');
    return;
  }

  final accounts = TestAccounts();
  final book = simulatedBook();

  Future<MatrixAccount> open(Storage storage) async {
    final account = await storage.openAccount(loadProfiles: () async => book);
    accounts.accounts.add(account);
    return account;
  }

  Future<MatrixAccount> signedIn(String name) async {
    final account = await open(await accounts.newStorage());
    await account.signInAs(await register(name));
    await account.reaches(AccountState.online);
    await account.createIdentity();
    return account;
  }

  /// The user has said yes to the bridge, whatever speaks against it.
  Future<BridgeConnection> confirm(MatrixAccount account) async {
    final registry = await account.bridgeRegistry();
    final candidate = await BridgeSearch(
      account.bridges,
      book,
      registry,
    ).typed(exampleBot, const ServiceId('example'));
    final bridge = await registry.confirm(
      candidate!,
      accepted: candidate.warnings,
    );
    return account.connections[bridge.id]!;
  }

  Future<ConnectionNow> comes(
    BridgeConnection connection,
    String what,
    bool Function(ConnectionNow now) test,
  ) => eventually(
    what,
    () async => test(connection.now) ? connection.now : null,
  );

  Future<ConnectionNow> give(
    BridgeConnection connection,
    Map<String, String> values,
  ) async {
    final now = await comes(
      connection,
      'the page',
      (now) => now.step is WebStep || !now.isSigningIn,
    );
    expect(now.step, isA<WebStep>());
    await connection.answer(
      now.step!.id,
      SignInAnswer({
        for (final MapEntry(:key, :value) in values.entries) key: Secret(value),
      }),
    );
    return comes(connection, 'the end', (now) => !now.isSigningIn);
  }

  FailReason? reason(ConnectionNow now) => switch (now.step) {
    SignInFailed(:final reason) => reason,
    _ => null,
  };

  /// The service ends the session, which another app of the user brings about.
  Future<void> expire(MatrixAccount account, LoginId login) async {
    final registry = await account.bridgeRegistry();
    final bridge = registry.bridges.single.bridge;
    final address = ApiAddress(
      bridgeApi!,
      isNamedByServer: true,
      allowLoopback: true,
    );
    final opening = await openApi(
      bridge: bridge,
      address: address,
      profile: book['example']!,
      line: WatchedLine(),
      tokens: account.apiTokens,
      holds: () => true,
      looksLikeOwnKey: (_) => false,
      hasPasskeys: false,
      consent: ApiConsent(
        bridge: bridge.id,
        bot: bridge.bot,
        address: address.value,
        risks: const {ApiRisk.newAddress},
      ),
    );
    final connector = (opening as ApiOpened).connector;
    await expectLater(
      connector.people!.resolve(login, 'expire'),
      throwsA(isA<BridgeFailure>()),
    );
    await connector.close();
  }

  String chatOf(MatrixAccount account) => account.chatsWithBots.single.id;

  /// No message says any of [values], once everything had its time.
  Future<void> expectClean(
    MatrixAccount account,
    BridgeConnection connection,
    Iterable<String> values,
  ) async {
    await comes(
      connection,
      'that all is deleted',
      (now) => now.leftovers.waiting == 0,
    );
    expect(connection.now.leftovers.refused, 0);
    for (final one in await leftIn(account.sdkClient!, chatOf(account))) {
      for (final value in values) {
        expect(holds(one.text, value), isFalse, reason: one.text);
      }
    }
  }

  test('signs in, is signed out by the service, and signs in again in the chat '
      'that another app has made', () async {
    final storage = await accounts.newStorage();
    final account = await open(storage);
    await account.signInAs(await register('again'));
    await account.reaches(AccountState.online);
    await account.createIdentity();
    // As another app does it: encrypted, both may do everything, and somebody
    // has talked to the bot there.
    final client = account.sdkClient!;
    final old = await client.createRoom(
      isDirect: true,
      invite: [const UserId(exampleBot)],
      preset: CreateRoomPreset.trustedPrivateChat,
      initialState: [
        StateEvent(
          type: EventTypes.Encryption,
          stateKey: '',
          content: {'algorithm': 'm.megolm.v1.aes-sha2'},
        ),
      ],
    );
    await eventually('the bot', () async {
      final people = await client.getJoinedMembersByRoom(RoomId(old));
      return (people ?? const {}).containsKey(exampleBot) ? true : null;
    });
    final room = await eventually(
      'the old chat',
      () async => client.getRoomById(RoomId(old)),
    );
    await room.sendTextEvent('!ex version');
    await eventually('its answer', () async {
      final texts = await leftIn(client, old);
      return texts.any((one) => one.text.contains('v0.1.0')) ? true : null;
    });

    final connection = await confirm(account);
    await connection.open();
    expect(connection.now.problem, isNull);
    expect(connection.now.logins, isEmpty);
    expect(chatOf(account), old, reason: 'the chat that was there');

    final first = _values('first');
    await connection.signIn();
    final done = await give(connection, first);
    expect(done.step, isA<SignInDone>(), reason: '${reason(done)}');
    final login = done.logins!.single;
    expect(login.state, LoginState.connected);
    expect(account.services.now.out, isEmpty);

    await expire(account, login.id);
    await eventually(
      'that it is signed out',
      () async => account.services.now.signedOut.firstOrNull,
    );
    final out = account.services.now.out.values.single;
    expect(out.accounts, {login.id.value});
    expect(out.isAll, isTrue);
    await connection.open();
    expect(connection.now.logins!.single.state, LoginState.signInAgain);

    final second = _values('second');
    await connection.signIn(renew: connection.now.logins!.single);
    final again = await give(connection, second);
    expect(again.step, isA<SignInDone>(), reason: '${reason(again)}');
    expect(again.isOther, isFalse);
    expect(again.logins!.single.id, login.id);
    expect(account.services.now.out, isEmpty, reason: 'at once');
    expect(account.services.now.signedOut, isEmpty);

    final values = [...first.values, ...second.values];
    await expectClean(account, connection, values);
    // What was said there before stays.
    final left = await leftIn(client, old);
    expect(left.where((one) => one.text.contains('!ex version')), isNotEmpty);
    expect(left.where((one) => one.text.contains('v0.1.0')), isNotEmpty);
    await account.close();
    final dump = await storage.dump();
    expect(dump, contains(old), reason: 'the control');
    for (final value in values) {
      expect(dump, isNot(contains(value)));
    }
    final log = await bridgeLog();
    for (final value in values) {
      expect(log, isNot(contains(value)));
    }
  });

  test(
    'another account takes the place of the first, and that is told',
    () async {
      final account = await signedIn('other');
      final connection = await confirm(account);
      await connection.open();
      await connection.signIn();
      final first = await give(connection, _values('first'));
      final login = first.logins!.single;
      connection.leave();
      await connection.signIn(renew: login);
      final done = await give(connection, _values('other'));
      expect(done.step, isA<SignInDone>(), reason: '${reason(done)}');
      expect(done.isOther, isTrue);
      // The bridge takes the first one away after it has said that it worked.
      await eventually('that the first one is gone', () async {
        await connection.open();
        final logins = connection.now.logins!;
        return logins.length == 1 && logins.single.id != login.id ? true : null;
      });
    },
  );

  test('every end that the service or the user brings about', () async {
    final account = await signedIn('ends');
    final connection = await confirm(account);
    await connection.open();
    final all = <String>[];
    for (final (session, wanted) in [
      ('wrong', FailReason.bridgeError),
      ('limited', FailReason.limitedByService),
    ]) {
      final values = _values(session);
      all.addAll(values.values);
      await connection.signIn();
      expect(reason(await give(connection, values)), wanted);
    }
    // A second factor after the page, and one slip.
    await connection.signIn();
    final values = _values('factor');
    all.addAll(values.values);
    await comes(connection, 'the page', (now) => now.step is WebStep);
    await connection.answer(
      connection.now.step!.id,
      SignInAnswer({
        for (final MapEntry(:key, :value) in values.entries) key: Secret(value),
      }),
    );
    for (final code in ['98765', '12345']) {
      final now = await comes(
        connection,
        'the question for a code',
        (now) =>
            now.step is AskStep &&
            ((now.step! as AskStep).problem != null) == (code == '12345'),
      );
      await connection.answer(
        now.step!.id,
        SignInAnswer({(now.step! as AskStep).fields.single.id: Secret(code)}),
      );
    }
    await comes(
      connection,
      'the question for a password',
      (now) => now.step is AskStep && (now.step! as AskStep).problem == null,
    );
    expect(await connection.cancel(), CancelResult.cancelled);
    expect(reason(connection.now), FailReason.cancelled);
    expect(connection.now.logins, isEmpty);
    await expectClean(account, connection, all);
    final chat = await leftIn(account.sdkClient!, chatOf(account));
    expect(chat.where((one) => holds(one.text, '98765')), isEmpty);
  });

  test('a number, a code and a password, then a code to type beside that '
      'account, and signing one of them out', () async {
    final storage = await accounts.newStorage();
    final account = await open(storage);
    await account.signInAs(await register('ways'));
    await account.reaches(AccountState.online);
    await account.createIdentity();
    final connection = await confirm(account);
    await connection.open();
    SignInMethod way(String id) =>
        connection.ways.singleWhere((one) => one.id == id);

    /// Answers the next question, which is about [kind].
    Future<void> say(FieldKind kind, String entry, {bool again = false}) async {
      final now = await comes(
        connection,
        'the question for ${kind.name}',
        (now) =>
            !now.isSigningIn ||
            now.step is AskStep &&
                (now.step! as AskStep).fields.single.kind == kind &&
                ((now.step! as AskStep).problem != null) == again,
      );
      expect(now.step, isA<AskStep>(), reason: '${reason(now)}');
      await connection.answer(
        now.step!.id,
        SignInAnswer({(now.step! as AskStep).fields.single.id: Secret(entry)}),
      );
    }

    // Numbers that are kept for films and tests.
    final number =
        '1555010${DateTime.now().microsecond.toString().padLeft(4, '0')}';
    final other =
        '1555011${DateTime.now().microsecond.toString().padLeft(4, '0')}';
    await connection.signIn(way: way('phone'));
    await say(FieldKind.phone, '+$number');
    await say(FieldKind.code, '98765');
    await say(FieldKind.code, '12345', again: true);
    await say(FieldKind.password, 'wrong horse');
    await say(FieldKind.password, 'right horse', again: true);
    final first = await comes(connection, 'the end', (now) => !now.isSigningIn);
    expect(first.step, isA<SignInDone>(), reason: '${reason(first)}');
    expect(first.logins!.single.id.value, number);
    connection.leave();

    await connection.signIn(way: way('code'));
    await say(FieldKind.phone, '+$other');
    final shown = await comes(
      connection,
      'the code',
      (now) => now.step is ShowStep || !now.isSigningIn,
    );
    expect((shown.step! as ShowStep).kind, ShowKind.code);
    expect(shown.logins, hasLength(1), reason: 'nothing is proven yet');
    final second = await comes(
      connection,
      'the end',
      (now) => !now.isSigningIn,
    );
    expect(second.step, isA<SignInDone>(), reason: '${reason(second)}');
    expect((second.step! as SignInDone).login.id.value, other);
    connection.leave();

    await connection.signOut(
      connection.now.logins!.singleWhere((one) => one.id.value == number),
    );
    expect(connection.now.logins!.single.id.value, other);
    // The user has done it, so nobody is told that the service did.
    expect(account.services.now.signedOut, isEmpty);
    // But nothing arrives in the chats of that account any more.
    expect(account.services.now.out.values.single.accounts, {number});
    expect(account.services.now.out.values.single.isAll, isFalse);

    const values = [
      '98765',
      '12345',
      'wrong horse',
      'right horse',
      'ABCD-EFGH',
    ];
    await expectClean(account, connection, values);
    await account.close();
    final dump = await storage.dump();
    for (final value in values) {
      expect(holds(dump, value), isFalse, reason: value);
    }
  });

  test('codes to scan take the place of each other, run out, or lead to an '
      'account', () async {
    final storage = await accounts.newStorage();
    final account = await open(storage);
    await account.signInAs(await register('scan'));
    await account.reaches(AccountState.online);
    await account.createIdentity();
    final connection = await confirm(account);
    await connection.open();
    SignInMethod way(String id) =>
        connection.ways.singleWhere((one) => one.id == id);
    final shown = <(int, int)>{};
    final news = connection.changes.listen((now) {
      if (now.step case ShowStep(:final id, :final kind, :final revision)) {
        expect(kind, ShowKind.qr);
        shown.add((id.value, revision));
      }
    });
    await connection.signIn(way: way('qr-timeout'));
    final late = await comes(connection, 'the end', (now) => !now.isSigningIn);
    expect(reason(late), FailReason.expired);
    expect(shown, isNotEmpty);
    connection.leave();

    shown.clear();
    await connection.signIn(way: way('qr'));
    final asked = await comes(
      connection,
      'the question after the scan',
      (now) => now.step is AskStep || !now.isSigningIn,
    );
    expect(asked.step, isA<AskStep>(), reason: '${reason(asked)}');
    expect(shown.map((one) => one.$1).toSet(), hasLength(1), reason: 'a step');
    expect(shown.length, greaterThan(1), reason: 'renewed in it');
    await connection.answer(
      asked.step!.id,
      SignInAnswer({
        (asked.step! as AskStep).fields.single.id: const Secret('right horse'),
      }),
    );
    final done = await comes(connection, 'the end', (now) => !now.isSigningIn);
    expect(done.step, isA<SignInDone>(), reason: '${reason(done)}');
    connection.leave();

    await connection.signIn(way: way('qr'));
    await comes(connection, 'a code', (now) => now.step is ShowStep);
    expect(await connection.cancel(), CancelResult.cancelled);
    expect(connection.now.logins, hasLength(1));
    await news.cancel();
    const values = ['#invented', 'right horse'];
    await expectClean(account, connection, values);
    for (final one in await leftIn(account.sdkClient!, chatOf(account))) {
      expect(one.text, isNot(contains('#invented')));
    }
    await account.close();
    final dump = await storage.dump();
    for (final value in values) {
      expect(dump, isNot(contains(value)), reason: value);
    }
  });

  test('one from another device is ended only with a yes, and one that a lock '
      'has ended does not stay open', () async {
    final storage = await accounts.newStorage();
    final first = await open(storage);
    final user = await register('busy');
    await first.signInAs(user);
    await first.reaches(AccountState.online);
    final key = await first.createIdentity();
    final here = await confirm(first);
    await here.open();
    await here.signIn();
    await comes(here, 'the page', (now) => now.step is WebStep);

    final second = await open(await accounts.newStorage());
    await second.signInAs(user);
    await second.reaches(AccountState.online);
    await second.ownIdentity.confirmWithKey(key);
    final there = await confirm(second);
    // The bridge has to hear first that this device is confirmed. Until then
    // its answers cannot be read here, and the user would try again.
    for (var i = 0; i < 3 && there.now.phase != ConnectionPhase.open; i++) {
      await there.open();
    }
    expect(there.now.problem, isNull);
    await there.signIn();
    await comes(there, 'the end', (now) => !now.isSigningIn);
    expect(reason(there.now), FailReason.busy);
    expect(here.now.step, isA<WebStep>());
    await there.signIn(takeOver: true);
    await comes(there, 'the page', (now) => now.step is WebStep);

    // A lock in the middle.
    await second.close();
    await first.close();
    final again = await open(storage);
    await again.reaches(AccountState.online);
    final back = again
        .connections[(await again.bridgeRegistry()).bridges.single.bridge.id]!;
    expect(back.now.phase, ConnectionPhase.closed);
    await back.open();
    await back.signIn();
    await comes(
      back,
      'the page or the end',
      (now) => now.step is WebStep || !now.isSigningIn,
    );
    expect(back.now.step, isA<WebStep>(), reason: '${reason(back.now)}');
    await back.cancel();
  });
}
