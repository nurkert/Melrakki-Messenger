// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter_test/flutter_test.dart';

import 'support/bridge_book.dart';
import 'support/bridged_world.dart';
import 'support/fake_server.dart';
import 'support/pinning.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

/// After signing in to a service its bridge brings a hundred chats, each with a
/// sync of its own, beside the hundreds that are there.
void main() {
  setUpAll(loadLibrary);

  test('a hundred chats that come do not have all others looked at each '
      'time, and nothing is left out', () async {
    const before = 300, more = 100;
    final storage = await Storage.temporary();
    final server = FakeServer();
    server.overrides['/profile/'] = (_) => (200, <String, Object?>{});
    final world = BridgedWorld(server);
    final account = await storage.openAccount(
      httpClient: server,
      loadProfiles: () async => appBook(),
    );
    addTearDown(() async {
      await account.close();
      storage.delete();
    });
    String id(int i) => '!r$i:example.test';
    Map<String, Object?> made(int i) =>
        world.room(id(i), timeline: [text('hello $i', sender: lena)]);
    server.push({
      'rooms': {
        'join': {for (var i = 0; i < before; i++) id(i): made(i)},
      },
    });
    await account.signInTo(server);
    await account.confirm();
    await comes('the first ones', () => account.chats.length == before);
    var told = 0;
    final heard = <String>{};
    final lists = account.chatUpdates.listen((_) => told++);
    final news = account.news.listen(
      (one) => heard.addAll([for (final chat in one.chats) chat.chat.id]),
    );
    for (var i = before; i < before + more; i++) {
      server.push({
        'rooms': {
          'join': {id(i): made(i)},
        },
      });
    }
    final last = {for (var i = before; i < before + more; i++) id(i)};
    await comes('the news of all of them', () => heard.containsAll(last));
    await comes(
      'the list',
      () =>
          account.chats.length == before + more &&
          account.chats.every((chat) => chat.lastMessage != null),
    );
    // Each of them used to have the whole list made five times.
    expect(told, lessThan(2 * more));
    // What one's own hand does is there at once, whatever waits.
    await account.pin(id(7), after: null);
    expect(account.chats.firstWhere((c) => c.id == id(7)).isPinned, isTrue);
    await lists.cancel();
    await news.cancel();
  });
}
