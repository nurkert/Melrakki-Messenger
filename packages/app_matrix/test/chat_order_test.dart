// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

const bob = '@bob:example.test';

/// The list goes by what it shows, however a server and other apps mark chats.
void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  final today = DateTime.now().subtract(const Duration(minutes: 5));
  final weeksAgo = today.subtract(const Duration(days: 21));
  final longAgo = today.subtract(const Duration(days: 300));

  Map<String, Object?> at(DateTime time, Map<String, Object?> event) => {
    ...event,
    'origin_server_ts': time.millisecondsSinceEpoch,
  };

  Map<String, Object?> chat(
    String name,
    List<Map<String, Object?>> timeline, {
    String? tag,
    bool isLimited = false,
    DateTime? since,
  }) => {
    'summary': {'m.joined_member_count': 3, 'm.invited_member_count': 0},
    'state': {
      'events': [
        at(longAgo, event('m.room.create', {}, stateKey: '')),
        at(since ?? longAgo, member(userId, name: 'Alice')),
        at(longAgo, member(bob, name: 'Bob')),
        at(longAgo, event('m.room.name', {'name': name}, stateKey: '')),
      ],
    },
    'timeline': {
      'events': timeline,
      'limited': isLimited,
      'prev_batch': 'before',
    },
    if (tag != null)
      'account_data': {
        'events': [
          {
            'type': 'm.tag',
            'content': {
              'tags': {tag: <String, Object?>{}},
            },
          },
        ],
      },
  };

  Future<List<String?>> order(
    Map<String, Object?> chats, {
    bool Function(List<Chat> chats)? until_,
    void Function(List<Chat> chats)? listen,
  }) async {
    final opened = account = await storage.openAccount(httpClient: server);
    if (listen != null) opened.chatUpdates.listen(listen);
    server.push({
      'rooms': {'join': chats},
    });
    await opened.signInTo(server);
    final all = await until(
      opened.chatUpdates,
      () => opened.chats,
      until_ ?? (List<Chat> all) => all.length == chats.length,
    );
    return [for (final chat in all) chat.name];
  }

  for (final tag in ['m.favourite', 'm.lowpriority']) {
    test('a mark of another app does not move a chat: $tag', () async {
      final isFavourite = tag == 'm.favourite';
      expect(
        await order({
          '!old:example.test': chat('Old', [
            at(weeksAgo, text('long ago', sender: bob)),
          ], tag: isFavourite ? tag : null),
          '!new:example.test': chat('New', [
            at(today, text('just now', sender: bob)),
          ], tag: isFavourite ? null : tag),
        }),
        ['New', 'Old'],
      );
    });
  }

  test(
    'what is put aside is said, by whichever app, also after a start',
    () async {
      final both = {
        '!a:example.test': chat('Aside', [
          at(today, text('x', sender: bob)),
        ], tag: 'm.lowpriority'),
        '!b:example.test': chat('Other', [
          at(today, text('x', sender: bob)),
        ], tag: 'm.favourite'),
      };
      await order(both);
      Map<String?, bool> aside() => {
        for (final chat in account!.chats) chat.name: chat.isQuiet,
      };
      expect(aside(), {'Aside': true, 'Other': false});

      await account!.close();
      server.isOnline = false;
      account = await storage.openAccount(httpClient: server);
      expect(aside(), {'Aside': true, 'Other': false});
    },
  );

  test('putting aside sets one mark of Matrix and takes it away', () async {
    final seen = <String>[];
    server.overrides['/user/'] = (call) {
      if (!call.path.contains('/tags/')) return null;
      seen.add('${call.method} ${call.url.pathSegments.last}');
      return (200, <String, Object?>{});
    };
    await order({
      '!a:example.test': chat('A', [at(today, text('x', sender: bob))]),
    });
    await account!.setQuiet('!a:example.test', isQuiet: true);
    await account!.setQuiet('!a:example.test', isQuiet: false);
    expect(seen, ['PUT m.lowpriority', 'DELETE m.lowpriority']);
  });

  test('something that is no message moves no chat', () async {
    final old = at(weeksAgo, text('long ago', sender: bob));
    expect(
      await order({
        '!edit:example.test': chat('Edited', [
          old,
          at(
            today.add(const Duration(minutes: 1)),
            event('m.room.message', {
              'msgtype': 'm.text',
              'body': '* long ago!',
              'm.new_content': {'msgtype': 'm.text', 'body': 'long ago!'},
              'm.relates_to': {
                'rel_type': 'm.replace',
                'event_id': old['event_id'],
              },
            }, sender: bob),
          ),
        ]),
        '!new:example.test': chat('New', [
          at(today, text('just now', sender: bob)),
        ]),
      }),
      ['New', 'Edited'],
    );
  });

  test('an edit of long ago does not even move a chat for a moment', () async {
    final old = at(weeksAgo, text('long ago', sender: bob));
    final lists = <List<String?>>[];
    await order({
      '!edit:example.test': chat('Edited', [
        old,
        at(
          today.add(const Duration(minutes: 1)),
          event('m.room.message', {
            'msgtype': 'm.text',
            'body': '* long ago!',
            'm.new_content': {'msgtype': 'm.text', 'body': 'long ago!'},
            'm.relates_to': {
              'rel_type': 'm.replace',
              'event_id': old['event_id'],
            },
          }, sender: bob),
        ),
      ]),
      for (var i = 0; i < 25; i++)
        '!c$i:example.test': chat('Chat $i', [
          at(today.subtract(Duration(minutes: i)), text('x', sender: bob)),
        ]),
    }, listen: (chats) => lists.add([for (final chat in chats) chat.name]));
    // With many chats the list is shown before all of them were looked into.
    await account!.close();
    server.isOnline = false;
    final again = account = await storage.openAccount(httpClient: server);
    lists.add([for (final chat in again.chats) chat.name]);
    for (final list in lists.where((list) => list.isNotEmpty)) {
      expect(list.first, 'Chat 0');
      expect(list.last, 'Edited');
    }
  });

  test('two of the same time never change places', () async {
    final chats = {
      for (final name in ['A', 'B', 'C'])
        '!$name:example.test': chat(name, [at(today, text('x', sender: bob))]),
    };
    final first = await order(chats);
    for (final (name, mark) in [
      ('C', 'm.favourite'),
      ('A', 'm.lowpriority'),
      ('B', 'm.favourite'),
    ]) {
      final updated = account!.chatUpdates.first;
      server.push({
        'rooms': {
          'join': {
            '!$name:example.test': {
              'account_data': {
                'events': [
                  {
                    'type': 'm.tag',
                    'content': {
                      'tags': {mark: <String, Object?>{}},
                    },
                  },
                ],
              },
            },
          },
        },
      });
      await updated;
      expect([for (final chat in account!.chats) chat.name], first);
    }
  });

  test('a chat of which only a reaction came shows its last message', () async {
    server.overrides['/rooms/${Uri.encodeComponent('!react:example.test')}'
        '/messages'] = (_) => (
      200,
      {
        'chunk': [at(weeksAgo, text('long ago', sender: bob))],
        'start': 'before',
      },
    );
    expect(
      await order(
        {
          '!react:example.test': chat('Reacted', [
            at(
              today.add(const Duration(minutes: 1)),
              event('m.reaction', {
                'm.relates_to': {
                  'rel_type': 'm.annotation',
                  'event_id': r'$older',
                  'key': '+',
                },
              }, sender: bob),
            ),
          ], isLimited: true),
          '!new:example.test': chat('New', [
            at(today, text('just now', sender: bob)),
          ]),
        },
        until_: (all) =>
            all.length == 2 && all.every((c) => c.lastMessage != null),
      ),
      ['New', 'Reacted'],
    );
  });

  test('a chat without any message stands where the user came in', () async {
    expect(
      await order({
        '!old:example.test': chat('Old', [
          at(weeksAgo, text('long ago', sender: bob)),
        ]),
        '!joined:example.test': chat('Joined', [], since: today),
        '!empty:example.test': chat('Empty', []),
      }),
      ['Joined', 'Old', 'Empty'],
    );
  });

  test('a message dated in the future counts from when it came', () async {
    var now = DateTime.now();
    final future = now.add(const Duration(days: 3000));
    final opened = account = await storage.openAccount(
      httpClient: server,
      now: () => now,
    );
    await opened.signInTo(server);
    Future<List<String?>> after(Map<String, Object?> chats, int count) async {
      server.push({
        'rooms': {'join': chats},
      });
      final shown = await until(
        account!.chatUpdates,
        () => account!.chats,
        (chats) => chats.length == count,
      );
      return [for (final chat in shown) chat.name];
    }

    final ahead = at(future, text('from the future', sender: bob));
    expect(
      await after({
        '!old:example.test': chat('Old', [at(today, text('old'))]),
        '!ahead:example.test': chat('Ahead', [ahead]),
      }, 2),
      ['Ahead', 'Old'],
    );

    // Not later than all that comes after it.
    now = now.add(const Duration(minutes: 20));
    final later = at(
      now.subtract(const Duration(minutes: 1)),
      text('later', sender: bob),
    );
    expect(
      await after({
        '!new:example.test': chat('New', [later]),
      }, 3),
      ['New', 'Ahead', 'Old'],
    );
    now = now.add(const Duration(hours: 1));
    await account!.close();
    account = await storage.openAccount(httpClient: server, now: () => now);
    expect(
      [for (final chat in account!.chats) chat.name],
      ['New', 'Ahead', 'Old'],
    );

    // Only what the chat stands by is noted, and only as long as it is here.
    Future<int> noted() async =>
        (await storage.opened['matrix_trust']!.query('kept_events')).length;
    expect(await noted(), 1);
    server.push({
      'rooms': {
        'leave': {'!ahead:example.test': <String, Object?>{}},
      },
    });
    await until(
      account!.chatUpdates,
      () => account!.chats,
      (chats) => chats.length == 2,
    );
    // The list can be shown again before the store is done.
    await comes('the end of the note', () async => await noted() == 0);
  });
}
