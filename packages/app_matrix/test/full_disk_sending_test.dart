// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/stepped_database.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

/// The server has a message, and the disk is too full to note that.
void main() {
  late Storage storage;
  late FakeServer server;
  late MatrixAccount account;
  var isFull = false;
  var refused = 0;

  setUpAll(loadLibrary);
  setUp(() async {
    isFull = false;
    refused = 0;
    server = FakeServer();
    storage = await Storage.temporary();
    storage.wrap = (name, db) => name == 'matrix'
        ? SteppedDatabase(db, () async {
            if (!isFull) return;
            refused++;
            throw StateError('the disk is full');
          })
        : db;
    account = await storage.openAccount(httpClient: server);
  });
  tearDown(() async {
    isFull = false;
    await account.close();
    storage.delete();
  });

  test(
    'a message whose answer could not be stored holds up no other',
    () async {
      final sent = <({String id, String words, String as_})>[];
      server.overrides['/rooms/'] = (call) {
        if (!call.path.contains('/send/')) return null;
        final id = '\$sent-${sent.length}';
        sent.add((
          id: id,
          words: call.body['body']! as String,
          as_: call.path.split('/').last,
        ));
        if (sent.length == 1) isFull = true;
        return (200, {'event_id': id});
      };
      await account.signInTo(server);
      await account.receiveChat(server, [text('hello')]);
      final timeline = await account.openTimeline(roomId);
      await timeline.send('one');
      await comes('the full disk', () => refused > 0);
      // More than one thing wants to note the answer.
      await comesToRest(() => refused);
      isFull = false;
      await timeline.send('two');
      await timeline.send('three');
      await comes('the others at the server', () => sent.length == 3);
      expect([for (final one in sent) one.words], ['one', 'two', 'three']);
      // The next sync says what could not be written.
      server.pushRoom(
        timeline: [
          for (final one in sent)
            {
              ...event(
                'm.room.message',
                {'msgtype': 'm.text', 'body': one.words},
                unsigned: {'transaction_id': one.as_},
              ),
              'event_id': one.id,
            },
        ],
      );
      final state = await timeline.shows(
        (s) => s.messages.take(3).every((m) => m.delivery == Delivery.sent),
      );
      expect(
        [for (final message in state.messages.take(3)) message.id],
        [r'$sent-2', r'$sent-1', r'$sent-0'],
      );
      expect(state.messages, hasLength(4), reason: 'none of them twice');
    },
  );
}
