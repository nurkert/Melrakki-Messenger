// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart' show RoomId;

import '../support/homeserver.dart';
import '../support/own_app.dart';
import '../support/storage.dart';

/// Old chats of which a sync leaves out the last message:
/// sh tool/with_homeserver.sh sh tool/check_app.sh
void main() {
  if (homeserver == null) {
    test('Synapse', () {}, skip: 'HOMESERVER is not set');
    return;
  }

  setUpAll(loadLibrary);

  test('the last message is found without opening the chat', () async {
    final bob = await RawUser.signUp('bob');
    final alice = await RawUser.signUp('alice');
    final account = await signedIn(bob.name);
    const visible = {
      'type': 'm.room.history_visibility',
      'state_key': '',
      'content': {'history_visibility': 'shared'},
    };

    /// A chat in which more names came after the message than a sync brings.
    Future<String> old(String name, String? words, {String? changed}) async {
      final id = await alice.createRoom(name: name, state: [visible]);
      if (words != null) {
        final first = await alice.send(id, 'm.room.message', {
          'msgtype': 'm.text',
          'body': words,
        });
        if (changed != null) {
          await alice.send(id, 'm.room.message', {
            'msgtype': 'm.text',
            'body': '* $changed',
            'm.new_content': {'msgtype': 'm.text', 'body': changed},
            'm.relates_to': {'rel_type': 'm.replace', 'event_id': first},
          });
        }
      }
      for (var i = 0; i < 30; i++) {
        await alice.call(
          'PUT',
          '/rooms/${Uri.encodeComponent(id)}/state/m.room.topic',
          {'topic': 'topic $i'},
        );
      }
      await alice.call('POST', '/rooms/${Uri.encodeComponent(id)}/invite', {
        'user_id': bob.id,
      });
      return id;
    }

    final first = await old('First', 'one');
    final second = await old('Second', 'two', changed: 'two, better');
    final empty = await old('Empty', null);
    for (final id in [second, first, empty]) {
      await enter(account.sdkClient!, RoomId(id));
    }
    final chats = await until(
      account.chatUpdates,
      () => account.chats,
      (chats) => chats.length == 3 && chats.every((c) => !c.isLastUnknown),
      describe: (chats) =>
          '${[for (final c in chats) (c.name, c.lastMessage?.content)]}',
    );
    Chat chat(String id) => chats.firstWhere((c) => c.id == id);
    expect(chat(first).lastMessage!.content, const TextContent('one'));
    expect(chat(second).lastMessage!.content, const TextContent('two, better'));
    expect(chat(empty).lastMessage, isNull);
    // The user has come into the empty one by hand a moment ago.
    expect([for (final c in chats) c.id], [empty, second, first]);
  });

  test('messages that an earlier version lost come back', () async {
    final bob = await RawUser.signUp('bob');
    final alice = await RawUser.signUp('alice');
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    var account = await storage.openAccount();
    addTearDown(() => account.close());
    await account.signInAs(bob.name);
    await account.reaches(AccountState.online);
    final room = await alice.createRoom(invite: [bob.id]);
    await enter(account.sdkClient!, RoomId(room));
    final wanted = <String>[];
    for (var i = 0; i < 25; i++) {
      wanted.insert(0, 'm$i');
      await alice.send(room, 'm.room.message', {
        'msgtype': 'm.text',
        'body': 'm$i',
      });
    }
    Future<void> hasLast() => until<List<Chat>>(
      account.chatUpdates,
      () => account.chats,
      (chats) =>
          chats.singleOrNull?.lastMessage?.content == TextContent(wanted.first),
    );
    await hasLast();
    await account.close();
    await storage.inspect('matrix', (db) async {
      final row = (await db.query(
        'box_timeline_fragments',
        where: "k NOT LIKE '%SENDING'",
      )).single;
      final ids = jsonDecode(row['v']! as String) as List;
      await db.update(
        'box_timeline_fragments',
        {
          'v': jsonEncode([...ids.take(3), ...ids.skip(15)]),
        },
        where: 'k = ?',
        whereArgs: [row['k']],
      );
      await db.execute('PRAGMA user_version = 0');
    });
    account = await storage.openAccount();
    await account.reaches(AccountState.online);
    // One that comes before they are here.
    wanted.insert(0, 'later');
    await alice.send(room, 'm.room.message', {
      'msgtype': 'm.text',
      'body': 'later',
    });
    await hasLast();
    final timeline = await account.openTimeline(room);
    for (var i = 0; i < 10 && timeline.state.hasOlder; i++) {
      await timeline.loadOlder();
    }
    expect([
      for (final message in timeline.state.messages)
        if (message.content case TextContent(:final text)) text,
    ], wanted);
  });
}
