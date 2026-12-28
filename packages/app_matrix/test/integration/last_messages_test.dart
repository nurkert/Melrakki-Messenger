// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 3))
library;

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
}
