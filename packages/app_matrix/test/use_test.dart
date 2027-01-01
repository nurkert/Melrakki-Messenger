// SPDX-License-Identifier: AGPL-3.0-or-later
//
// How much was written in a chat lately, without asking the server.
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';

void main() {
  late FakeServer server;
  late Storage storage;
  late MatrixAccount account;
  final now = DateTime.now();

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
    account = await storage.openAccount(httpClient: server);
    await account.signInTo(server);
  });
  tearDown(() async {
    await account.close();
    storage.delete();
  });

  var number = 0;
  Map<String, Object?> say(
    Duration ago, {
    bool isOwn = false,
    String type = 'm.room.message',
  }) => {
    ...event(type, {
      'msgtype': 'm.text',
      'body': 'text',
    }, sender: isOwn ? userId : bob),
    'event_id': '\$${number++}',
    'origin_server_ts': now.subtract(ago).millisecondsSinceEpoch,
  };

  Future<int?> useOf(String chatId) async => (await account.useOf([
    chatId,
  ], since: now.subtract(const Duration(days: 60))))[chatId];

  test('own messages count double, older ones and others nothing', () async {
    await account.receiveChat(
      server,
      [
        say(const Duration(days: 90)),
        say(const Duration(days: 61), isOwn: true),
        say(const Duration(days: 50)),
        say(const Duration(days: 9), isOwn: true),
        say(const Duration(days: 8), type: 'm.reaction'),
        say(const Duration(days: 1)),
      ],
      state: [member(bob, name: 'Bob')],
    );
    final asked = server.calls.length;
    expect(await useOf(roomId), 4);
    // Reading what is here told the server nothing.
    expect(
      server.calls.skip(asked).where((call) => call.path.contains('/messages')),
      isEmpty,
    );
    expect(await useOf('!nowhere:example.test'), isNull);
  });
}
