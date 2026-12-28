// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide Entries, SignInMethod;
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:app_matrix/src/old_keys.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/bridge.dart';
import '../support/bridge_book.dart';
import '../support/homeserver.dart';
import '../support/reached.dart';
import '../support/storage.dart';
import '../support/test_accounts.dart';

/// Why old messages of a real bridge cannot be read on a new device, and what
/// brings their keys. Started by server/with_bridge.py.
void main() {
  if (bridgeApi == null || homeserver == null || bridgeIsUnsigned) {
    test('a signed bridge', () {}, skip: 'BRIDGE_API is not set');
    return;
  }

  final accounts = TestAccounts();
  final book = simulatedBook();

  Future<MatrixAccount> open(Storage storage) async {
    final account = await storage.openAccount(loadProfiles: () async => book);
    accounts.accounts.add(account);
    return account;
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

  int locked(TimelineState state) =>
      state.messages.where((m) => m.content is UndecryptableContent).length;

  const before = UndecryptableContent(isBeforeDevice: true);

  /// Whether the newest one has come, without its key.
  bool hasLate(TimelineState state) =>
      locked(state) >= 2 &&
      state.messages.first.content == const UndecryptableContent();

  /// The older device leaves, a new one signs in, and a message comes before
  /// anybody has confirmed it.
  Future<({Storage older, MatrixAccount account, String chat, String key})>
  arrive() async {
    final user = await register('later');
    final older = await accounts.newStorage();
    final first = await open(older);
    await first.signInAs(user);
    final key = await first.createIdentity();
    final chat = await openRepeater(first, book);
    final timeline = await first.openTimeline(chat);
    await timeline.send('In a while: late');
    await shows(
      timeline,
      'the answer',
      (s) => said(s, 'Got: In a while: late') != null,
    );
    // Its own key, and the one of the answer.
    await eventually('both keys in the backup', () async {
      final backup = await first.sdkClient!.getRoomKeysVersionCurrent();
      return backup.count >= 2 ? true : null;
    });
    await first.close();

    final account = await open(await accounts.newStorage());
    await account.signInAs(user);
    final client = account.sdkClient! as MatrixClient;
    client.oldKeys = OldKeys(
      client,
      pause: const Duration(milliseconds: 100),
      backupAgain: Duration.zero,
    );
    final registry = await account.bridgeRegistry();
    final one = await BridgeSearch(
      account.bridges,
      book,
      registry,
    ).typed(exampleBot, const ServiceId('example'));
    await registry.confirm(one!, accepted: one.warnings);
    await eventually(
      'the chat',
      () async => account.chats.any((c) => c.id == chat) ? true : null,
    );
    return (older: older, account: account, chat: chat, key: key);
  }

  test('what the backup has, what the bridge keeps, and the older '
      'device', () async {
    await setUpBridge('"matrix.test"', 'user');
    final (:older, :account, :chat, :key) = await arrive();
    final timeline = await account.openTimeline(chat);
    // The answer from before, and what came after this device.
    await shows(
      timeline,
      'both locked, one of them from before',
      (s) => hasLate(s) && s.messages[1].content == before,
    );

    // The backup has the keys that the older device got.
    await account.ownIdentity.confirmWithKey(key);
    final restored = await shows(
      timeline,
      'what the backup has',
      (s) => said(s, 'Got: In a while: late') != null,
    );
    expect(
      said(restored, 'Got: In a while: late')!.protection,
      Protection.restored,
    );
    // The bridge has the other, and gives it to nobody but its admins.
    await shows(
      timeline,
      'the no of the bridge',
      (s) => s.bridge?.refusesOldKeys ?? false,
    );
    expect(locked(timeline.state), 1);

    // The older device got the key, and puts it into the backup. Whoever opens
    // the chat then has it at once; one that stays open looks after a sync.
    final client = account.sdkClient!;
    final had = (await client.getRoomKeysVersionCurrent()).count;
    await open(older);
    await eventually(
      'the key in the backup',
      () async =>
          (await client.getRoomKeysVersionCurrent()).count > had ? true : null,
    );
    await timeline.close();
    final late = await shows(
      await account.openTimeline(chat),
      'the key of the older device',
      (s) => said(s, 'late') != null,
    );
    expect(said(late, 'late')!.protection, Protection.restored);
  });

  test('a bridge gives it to an admin, and to them alone', () async {
    await setUpBridge('"matrix.test"', 'admin');
    addTearDown(() => setUpBridge('"matrix.test"', 'user'));
    final (older: _, :account, :chat, :key) = await arrive();
    final timeline = await account.openTimeline(chat);
    await shows(timeline, 'both locked', hasLate);
    await account.ownIdentity.confirmWithKey(key);
    final state = await shows(
      timeline,
      'the key of the bridge',
      (s) => said(s, 'late') != null,
    );
    // Passed on, so it does not show that the bridge has written this.
    expect(said(state, 'late')!.protection, Protection.restored);
    expect(state.bridge!.refusesOldKeys, isFalse);
  });
}
