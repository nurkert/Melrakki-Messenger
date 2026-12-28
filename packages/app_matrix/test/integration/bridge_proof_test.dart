// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'package:app_bridges/app_bridges.dart';
import 'package:app_core/app_core.dart' hide Entries, SignInMethod;
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show RoomId;

import '../support/bridge.dart';
import '../support/bridge_book.dart';
import '../support/homeserver.dart';
import '../support/reached.dart';
import '../support/storage.dart';
import '../support/test_accounts.dart';

/// Who has written what a real bridge brings, started by server/with_bridge.py.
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

  Future<BridgeRegistry> confirm(MatrixAccount account) async {
    final registry = await account.bridgeRegistry();
    final one = await BridgeSearch(
      account.bridges,
      book,
      registry,
    ).typed(exampleBot, const ServiceId('example'));
    await registry.confirm(one!, accepted: one.warnings);
    return registry;
  }

  test(
    'what comes from the service, from the phone and from a forger',
    () async {
      final storage = await accounts.newStorage();
      final account = await open(storage);
      final user = await register('proof');
      await account.signInAs(user);
      await account.reaches(AccountState.online);
      final recoveryKey = await account.createIdentity();
      final chat = await openRepeater(account, book);

      final notices = <MessageContent?>[];
      final keeper = NoticeKeeper(
        show: (notice, _) {
          if (notice is ChatNotice) notices.add(notice.message?.content);
        },
        withdraw: (_) {},
      )..level = NoticeLevel.full;
      addTearDown(keeper.close);
      final all = [
        account.chatUpdates.listen((chats) => keeper.chats = chats),
        account.news.listen(keeper.take),
      ];
      addTearDown(() async {
        for (final one in all) {
          await one.cancel();
        }
      });

      var timeline = await account.openTimeline(chat);
      Future<Message> reaches(String words, Protection level) async => said(
        await shows(
          timeline,
          '"$words" as ${level.name}',
          (state) => said(state, words)?.protection == level,
        ),
        words,
      )!;

      // Nobody has confirmed the bridge yet.
      await shows(
        timeline,
        'the signed bridge',
        (state) => state.bridge?.trust == BridgeTrust.signed,
      );
      await timeline.send('Early');
      await reaches('Got: Early', Protection.unconfirmed);
      final registry = await confirm(account);
      final early = await reaches('Got: Early', Protection.bridged);
      expect(early.senderId, repeater);
      await eventually(
        'a notice with the words',
        () async =>
            notices.contains(const TextContent('Got: Early')) ? true : null,
      );
      // An answer is a message as well.
      keeper.watch(chat);

      await timeline.send('Correct yours: other words');
      final theirs = await reaches('other words', Protection.bridged);
      expect(theirs.edit!.hidesNewer, isFalse);
      expect(theirs.isMine, isFalse);

      // The user corrects at the service what they have written here.
      await timeline.send('Correct mine: new words');
      final mine = await reaches('new words', Protection.bridged);
      expect(mine.isMine, isTrue);
      expect(mine.edit!.isBridged, isTrue);
      expect(
        timeline.versionsOf(mine.id).map((v) => (v.content, v.protection)),
        [
          (const TextContent('Correct mine: new words'), Protection.confirmed),
          (const TextContent('new words'), Protection.bridged),
        ],
      );
      await timeline.send('On the phone: from my phone');
      final phone = await reaches('from my phone', Protection.bridged);
      expect(phone.isMine, isTrue);
      expect(phone.senderId, account.identity!.userId);
      expect(phone.edit, isNull);

      // Somebody with a signed device gets into the chat, and their words are
      // sent as those of the person.
      final name = await register('forger');
      final forger = await otherDevice(name);
      addTearDown(forger.dispose);
      await RawUser.of(account.sdkClient!).call(
        'POST',
        '/rooms/${Uri.encodeComponent(chat)}/invite',
        {'user_id': forger.userID!},
      );
      final room = RoomId(chat);
      await enter(forger, room);
      await forger.getRoomById(room)!.requestParticipants();
      await sendAsGhost(
        chat,
        repeater,
        await forger.encryption!.encryptGroupMessagePayload(room, {
          'msgtype': 'm.text',
          'body': 'Forged',
        }),
      );
      final forged = await reaches('Forged', Protection.unconfirmed);
      expect(forged.senderId, repeater);
      expect(forged.isBridgeUnsigned, isFalse);
      // The chat has a stranger now, and what the bridge brings still counts.
      await reaches('Got: Early', Protection.bridged);

      // The same after a restart, without a word of the server.
      await account.close();
      final started = await open(storage);
      timeline = await started.openTimeline(chat);
      expect(
        said(timeline.state, 'from my phone')!.protection,
        Protection.bridged,
      );
      expect(
        said(timeline.state, 'Forged')!.protection,
        Protection.unconfirmed,
      );

      // On another device the keys come from the backup, which proves nobody.
      await started.reaches(AccountState.online);
      await started.ownIdentity.shows((s) => s.backup == BackupState.active);
      final first = timeline;
      final second = await open(await accounts.newStorage());
      await second.signInAs(user);
      await second.reaches(AccountState.online);
      await second.ownIdentity.reaches(IdentityState.unconfirmed);
      await second.ownIdentity.confirmWithKey(recoveryKey);
      await confirm(second);
      timeline = await second.openTimeline(chat);
      await timeline.loadOlder();
      await reaches('from my phone', Protection.restored);
      final there = await reaches('new words', Protection.restored);
      expect(there.edit!.hidesNewer, isFalse);

      // Without the bridge nothing of it counts any more.
      timeline = first;
      final again = await started.bridgeRegistry();
      await again.remove(again.bridges.single.bridge.id);
      await reaches('Got: Early', Protection.unconfirmed);
      await reaches('from my phone', Protection.unconfirmed);
      final old = await reaches(
        'Correct mine: new words',
        Protection.confirmed,
      );
      expect(old.edit!.hidesNewer, isTrue);
      expect(registry.bridges, isEmpty, reason: 'its session is over');
    },
  );
}
