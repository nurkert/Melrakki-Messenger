// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide Entries, SignInMethod;
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/bot_talk.dart' show leftIn;
import '../support/bridge.dart';
import '../support/bridge_book.dart';
import '../support/homeserver.dart';
import '../support/matchers.dart';
import '../support/reached.dart';
import '../support/storage.dart';
import '../support/test_accounts.dart';

/// What is written has to reach the bridge, or the app says so. Runs in this
/// order, because a bridge that has signed its device once stays signed:
///
/// BRIDGE_SELF_SIGN=false python3 server/with_bridge.py flutter test ...
void main() {
  if (bridgeApi == null || homeserver == null || !bridgeIsUnsigned) {
    test('an unsigned bridge', () {}, skip: 'BRIDGE_SELF_SIGN is not false');
    return;
  }

  final accounts = TestAccounts();
  final book = simulatedBook();

  Future<MatrixAccount> open(Storage storage) async {
    final account = await storage.openAccount(loadProfiles: () async => book);
    accounts.accounts.add(account);
    return account;
  }

  Future<(MatrixAccount, Storage)> signIn(String name) async {
    final storage = await accounts.newStorage();
    final account = await open(storage);
    await account.signInAs(await register(name));
    await account.reaches(AccountState.online);
    await account.createIdentity();
    return (account, storage);
  }

  Future<TimelineState> shows(
    ChatTimeline timeline,
    String what,
    bool Function(TimelineState state) test,
  ) => eventually(
    what,
    () async => test(timeline.state) ? timeline.state : null,
  );

  Message? said(TimelineState state, String words) =>
      state.messages.where((m) => m.content == TextContent(words)).firstOrNull;

  bool answered(TimelineState state, String words) =>
      said(state, 'Got: $words')?.senderId == repeater;

  test('nobody signs in through a bot whose key was not compared', () async {
    final (account, _) = await signIn('sign-in');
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
    final connection = account.connections[bridge.id]!;
    await connection.open();
    expect(connection.now.problem, ContactProblem.botNotChecked);
    await connection.signIn();
    expect(connection.now.step, isNull, reason: 'nothing begins');
    final client = account.sdkClient!;
    final chat = account.chatsWithBots.single.id;
    final texts = await leftIn(client, chat);
    expect(
      texts.where((one) => one.sender == client.userID),
      isEmpty,
      reason: 'not even a question',
    );
    final device = connection.now.devices.single;
    expect(device.mayRead, isFalse);
    expect(await connection.checkByHand(device), isTrue);
    expect(connection.now.problem, isNull);
    expect(connection.now.phase, ConnectionPhase.open);
  });

  test('a device that was compared by hand gets the keys', () async {
    final (account, storage) = await signIn('byhand');
    final chat = await openRepeater(account, book);
    final timeline = await account.openTimeline(chat);
    final before = await shows(
      timeline,
      'that nobody reads along',
      (state) => state.unreached == Unreached.everybody && state.bridge != null,
    );
    final bridge = before.bridge!;
    expect(bridge.bot.id, exampleBot);
    expect(bridge.service, isNull, reason: 'nobody has confirmed it');
    expect(bridge.trust, BridgeTrust.unsigned);
    expect(bridge.startsEncryption, isTrue);
    expect(bridge.encrypts, isNull);
    // The bot is what [bridge] says. Whoever has no device is named once more.
    expect(before.issues.map((i) => (i.userId, i.problem)), [
      (repeater, RecipientProblem.noKeys),
    ]);

    await timeline.send('one');
    final first = await shows(
      timeline,
      'the first message',
      (state) => said(state, 'one')?.delivery == Delivery.sent,
    );
    expect(said(first, 'one')!.unreached, Unreached.everybody);
    // The server has it now, with the key that nobody got.
    await Future<void>.delayed(const Duration(seconds: 3));
    expect(said(timeline.state, 'one')!.unreached, Unreached.everybody);
    expect(timeline.state.canSendAgain(said(timeline.state, 'one')!), isFalse);

    // The bridge itself names the same value for its device.
    expect({
      for (final device in bridge.unsigned) device.id: device.fingerprint,
    }, await askBridgeForItsDevices());
    // Not of somebody who has given their own device the same ID.
    const imitator = '@imitator:matrix.test';
    await imitateBridgeDevice(imitator, bridge.unsigned.single.id);
    addTearDown(() => forgetDevicesOf(imitator));
    expect(await askBridgeForItsDevices(imitator), isEmpty);
    expect(await askBridgeForItsDevices(), isEmpty);
    await forgetDevicesOf(imitator);
    await expectLater(
      timeline.trustBridge(
        BridgeDevice(bridge.unsigned.single.id, 'another value'),
      ),
      failsWith(AccountFailure.refused),
    );
    await timeline.trustBridge(bridge.unsigned.single);
    expect(timeline.state.bridge!.trust, BridgeTrust.compared);
    expect(timeline.state.unreached, isNull);

    await timeline.send('two');
    await shows(timeline, 'an answer', (state) => answered(state, 'two'));
    expect(said(timeline.state, 'two')!.unreached, isNull);
    expect(said(timeline.state, 'one')!.unreached, Unreached.everybody);
    // And in the same key once more, and after a restart.
    await timeline.send('three');
    await shows(timeline, 'an answer', (state) => answered(state, 'three'));
    await account.close();
    final started = await open(storage);
    expect(
      started.chats.firstWhere((c) => c.id == chat).lastMessage!.content,
      const TextContent('Got: three'),
    );
    final again = await started.openTimeline(chat);
    expect(said(again.state, 'one')!.unreached, Unreached.everybody);
    expect(said(again.state, 'two')!.unreached, isNull);
    await started.reaches(AccountState.online);
    await again.send('four');
    await shows(again, 'an answer', (state) => answered(state, 'four'));
  });

  test('once the bridge signs its device, all is well by itself', () async {
    final (account, _) = await signIn('signing');
    final chat = await openRepeater(account, book);
    final timeline = await account.openTimeline(chat);
    await shows(
      timeline,
      'that nobody reads along',
      (state) => state.unreached == Unreached.everybody,
    );
    await timeline.send('one');
    await shows(
      timeline,
      'the mark',
      (state) => said(state, 'one')?.unreached == Unreached.everybody,
    );
    // In the list as well.
    await eventually('the mark in the list', () async {
      final last = account.chats.firstWhere((c) => c.id == chat).lastMessage;
      return last?.isMine != true || last?.unreached == Unreached.everybody
          ? true
          : null;
    });

    await setUpBridge('self_sign', 'true');
    final signed = await shows(
      timeline,
      'the signature',
      (state) => state.bridge?.trust == BridgeTrust.signed,
    );
    expect(signed.unreached, isNull);
    // Until the user confirms the bridge, its word counts for nothing.
    expect(signed.issues.map((i) => (i.userId, i.problem)), [
      (repeater, RecipientProblem.noKeys),
    ]);
    // What went out before stays closed for it.
    final old = said(signed, 'one')!;
    expect(old.unreached, Unreached.everybody);
    expect(signed.canSendAgain(old), isTrue);
    await timeline.sendAgain(old.id);
    final done = await shows(
      timeline,
      'an answer, and how it came',
      // A message is there a moment before the end of the sync, at which the
      // bridge is looked at again.
      (state) =>
          answered(state, 'one') &&
          state.bridge?.encrypts != null &&
          state.messages.any(
            (m) => m.id == old.id && m.content is RedactedContent,
          ),
    );
    expect(said(done, 'one')!.unreached, isNull);
    expect(done.bridge!.encrypts, isTrue);

    // With the user's yes the people it has made are no issue any more.
    final registry = await account.bridgeRegistry();
    final one = await BridgeSearch(
      account.bridges,
      book,
      registry,
    ).typed(exampleBot, const ServiceId('example'));
    await registry.confirm(one!, accepted: one.warnings);
    final confirmed = await shows(
      timeline,
      'the confirmed bridge',
      (state) => state.bridge?.service != null,
    );
    expect(confirmed.bridge!.service, 'Example');
    expect(confirmed.issues, isEmpty);
    expect(confirmed.unreached, isNull);
    expect(confirmed.bridge!.encrypts, isTrue);
    expect(confirmed.bridge!.startsEncryption, isTrue);
  });
}
