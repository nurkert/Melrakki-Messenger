// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../support/homeserver.dart';
import '../support/storage.dart';

/// A thread that is read on its own, between two of our own clients:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  Future<(Storage, MatrixAccount)> signIn(String name) async {
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    final account = await storage.openAccount();
    addTearDown(account.close);
    await account.signInAs(await register(name));
    await account.reaches(AccountState.online);
    await account.createIdentity();
    return (storage, account);
  }

  String words(Message message) => switch (message.content) {
    TextContent(:final text) => text,
    RedactedContent() => 'deleted',
    final other => '${other.runtimeType}',
  };

  for (final isEncrypted in [true, false]) {
    final kind = isEncrypted ? 'an encrypted' : 'an open';
    test('300 messages back in $kind chat', () async {
      final (aliceStorage, alice) = await signIn('alice');
      final (_, bob) = await signIn('bob');
      final people = [alice, bob];
      final String chat;
      if (isEncrypted) {
        chat = await alice.createChat([bob.identity!.userId]);
        await enter(bob.sdkClient!, RoomId(chat));
      } else {
        final host = await RawUser.signUp('host');
        chat = await host.createRoom(
          name: 'Open',
          invite: [for (final a in people) a.identity!.userId],
        );
        for (final account in people) {
          await enter(account.sdkClient!, RoomId(chat));
        }
      }
      for (final account in people) {
        final room = account.sdkClient!.getRoomById(RoomId(chat))!;
        await eventually('the members', () async {
          await room.requestParticipants([Membership.join], true);
          return room.getParticipants([Membership.join]).length >= 2
              ? true
              : null;
        });
      }
      final atBob = await bob.openTimeline(chat);
      final before = await alice.openTimeline(chat);
      Future<String> say(
        ChatTimeline from,
        String text, {
        SendTarget target = SendTarget.main,
      }) async {
        await from.send(text, target: target);
        return (await from.message(text, Delivery.sent)).id;
      }

      final root = await say(atBob, 'root');
      final thread = SendTarget(threadId: root);
      final seen = await say(atBob, 'seen, and deleted later', target: thread);
      await before.message('seen, and deleted later');
      final mine = await say(before, 'mine', target: thread);
      await atBob.message('mine');
      await alice.close();

      // Everything else happens without her.
      final answers = <String>[];
      for (var i = 0; i < 60; i++) {
        answers.add(await say(atBob, 'answer $i', target: thread));
      }
      await atBob.edit(answers[3], 'changed once');
      await atBob.message('changed once', Delivery.sent);
      // The second one would take the place of one that waits.
      await atBob.shows((s) => s.messages.every((m) => m.pending.isEmpty));
      await atBob.edit(answers[3], 'changed twice');
      await atBob.react(answers[4], '👍');
      await atBob.react(mine, '🎉');
      await atBob.delete(answers[5]);
      await atBob.delete(seen);
      await atBob.edit(root, 'root, changed');
      // Each group has its own time, so that a slow server only takes longer.
      for (var i = 0; i < 300; i++) {
        await atBob.send('beside $i');
        if (i % 25 == 24) await atBob.message('beside $i', Delivery.sent);
      }
      await atBob.shows((s) => s.messages.every((m) => m.pending.isEmpty));

      final again = await aliceStorage.openAccount();
      addTearDown(again.close);
      await again.reaches(AccountState.online);
      final timeline = await again.openTimeline(chat);
      await timeline.message('beside 299');
      final loaded = timeline.state.messages;
      expect(loaded.any((m) => m.id == root), isFalse);
      expect(loaded.length, lessThan(100));

      await timeline.loadThread(root);
      ThreadHistory whole() => timeline.state.threads[root]!;
      expect(whole().reach, ThreadReach.whole);
      expect(whole().hasAllChanges, isTrue);
      expect(words(whole().root!), 'root, changed');
      expect(whole().messages.reversed.map(words), [
        'deleted',
        'mine',
        for (var i = 0; i < 60; i++)
          if (i != 5) i == 3 ? 'changed twice' : 'answer $i',
      ]);
      Message find(String id) => whole().messages.firstWhere((m) => m.id == id);
      expect(timeline.versionsOf(answers[3]), hasLength(3));
      expect(find(answers[4]).reactions.single.symbol, '👍');
      expect(find(mine).reactions.single.symbol, '🎉');
      expect(find(mine).isMine, isTrue);
      if (isEncrypted) {
        expect(
          find(answers[9]).protection,
          isNot(anyOf(Protection.none, Protection.unconfirmed)),
        );
      }
      // The chat is as it was.
      expect(timeline.state.messages, loaded);
      expect(timeline.state.hasOlder, isTrue);

      // An answer from there arrives in the thread, and what is said meanwhile.
      await timeline.send(
        'late answer',
        target: SendTarget(threadId: root, replyTo: answers[7]),
      );
      final late = await atBob.message('late answer');
      expect(late.threadId, root);
      expect(late.replyTo?.id, answers[7]);
      final live = await say(atBob, 'live', target: thread);
      await timeline.message('live');
      expect(
        [for (final m in whole().messages.take(2)) words(m)],
        ['live', 'late answer'],
      );
      await atBob.delete(live);
      await timeline.shows(
        (s) => s.threads[root]!.messages.first.content is RedactedContent,
      );

      // The list, with the number that the server counts.
      final page = await timeline.threads();
      expect(page.isStored, isFalse);
      final listed = page.threads.single;
      expect(listed.rootId, root);
      expect(words(listed.root!), 'root, changed');
      // 60 answers, one of them deleted, "mine" and the late one.
      expect(listed.answers, 61);
      expect(
        {for (final p in listed.people) p.id},
        {
          for (final a in [again, bob]) a.identity!.userId,
        },
      );

      // Going back in the chat finds every message once and in the same order.
      for (var i = 0; i < 40; i++) {
        if (timeline.state.messages.any((m) => m.id == root)) break;
        await timeline.loadOlder();
        await pumpEventQueue();
      }
      final all = [for (final m in timeline.state.messages) m.id];
      expect(all.toSet(), hasLength(all.length));
      expect(all, contains(root));
      final inThread = {for (final m in whole().messages) m.id};
      expect(
        [
          for (final m in timeline.state.messages)
            if (inThread.contains(m.id)) m.id,
        ],
        [for (final m in whole().messages) m.id],
      );
      final theirs = [
        for (final m in timeline.state.messages)
          if (m.content is TextContent) words(m),
      ];
      expect(theirs.where((t) => t.startsWith('beside')).toList(), [
        for (var i = 299; i >= 0; i--) 'beside $i',
      ]);
    });
  }
}
