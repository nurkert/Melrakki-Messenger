// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

const bob = '@bob:example.test';

/// Where chats stand of which no message is known, and how the app finds it
/// without being opened.
void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;

  /// What the server has of each chat, newest first. Without it refuses.
  late Map<String, List<Map<String, Object?>>> messages;
  (int, Object)? Function(String chat)? refuses;
  Future<void>? holds;

  /// A server that looks for the kinds only after it has cut the page.
  var isOdd = false;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
    messages = {};
    refuses = null;
    holds = null;
    isOdd = false;
    server.overrides['/rooms/'] = (call) async {
      if (!call.path.endsWith('/messages')) return null;
      final chat = Uri.decodeComponent(call.path.split('/')[2]);
      await holds;
      if (refuses?.call(chat) case final answer?) return answer;
      final all = messages[chat] ?? const [];
      // What was asked for, as a real one gives it.
      final query = call.url.queryParameters;
      final isFiltered = query['filter']?.contains('"types"') ?? false;
      final from = int.tryParse(query['from'] ?? '') ?? 0;
      final limit = int.parse(query['limit'] ?? '10');
      final shown = [
        for (final event in all)
          if (!isFiltered ||
              const {
                'm.room.message',
                'm.room.encrypted',
              }.contains(event['type']))
            event,
      ].skip(from).take(limit).toList();
      if (isOdd && query['from'] == null) {
        return (200, {'chunk': <Object?>[], 'start': '0', 'end': '0.5'});
      }
      return (
        200,
        {
          'chunk': shown,
          'start': '$from',
          if (from + shown.length < all.length && shown.isNotEmpty)
            'end': '${from + shown.length}',
        },
      );
    };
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

  /// New names, as a bridge writes them again and again.
  Map<String, Object?> renamed(String name) =>
      at(today, event('m.room.name', {'name': name}, stateKey: ''));

  Map<String, Object?> chat(
    String name,
    List<Map<String, Object?>> timeline, {
    bool isLimited = true,
    bool isFirst = true,
    DateTime? since,
  }) => {
    if (isFirst)
      'state': {
        'events': [
          at(longAgo, event('m.room.create', {}, stateKey: '')),
          at(since ?? longAgo, member(userId, name: 'Alice')),
          at(longAgo, member(bob, name: 'Bob')),
          at(longAgo, event('m.room.name', {'name': name}, stateKey: '')),
        ],
      },
    'timeline': {'events': timeline, 'limited': isLimited, 'prev_batch': '0'},
  };

  void push(Map<String, Object?> chats) => server.push({
    'rooms': {'join': chats},
  });

  Future<MatrixAccount> open() async =>
      account = await storage.openAccount(httpClient: server);

  Future<List<Chat>> shows(bool Function(List<Chat> chats) test) => until(
    account!.chatUpdates,
    () => account!.chats,
    test,
    describe: (chats) => [
      for (final chat in chats)
        '${chat.name}: ${chat.lastMessage?.content} ${chat.isLastUnknown}',
    ].join(', '),
  );

  List<String?> names([List<Chat>? chats]) => [
    for (final chat in chats ?? account!.chats) chat.name,
  ];

  int asked() =>
      server.calls.where((call) => call.path.endsWith('/messages')).length;

  const old = '!old:example.test';
  const other = '!other:example.test';

  test('a chat with only new names after a gap keeps its place', () async {
    final held = Completer<void>();
    await open();
    push({
      old: chat('Old', [at(weeksAgo, text('weeks ago', sender: bob))]),
      other: chat('Other', [at(today, text('today', sender: bob))]),
    });
    await account!.signInTo(server);
    await shows((chats) => chats.length == 2);

    holds = held.future;
    messages[old] = [
      renamed('Old'),
      at(weeksAgo.add(const Duration(days: 1)), text('later', sender: bob)),
    ];
    final orders = <List<String?>>[];
    final listening = account!.chatUpdates.listen((c) => orders.add(names(c)));
    push({
      old: chat('Old', [renamed('Old')], isFirst: false),
    });
    // What was known before is still said.
    var shown = await shows((c) => c.any((c) => c.isLastUnknown));
    expect(shown.last.lastMessage?.content, const TextContent('weeks ago'));
    held.complete();
    shown = await shows((c) => !c.any((c) => c.isLastUnknown));
    expect(shown.last.lastMessage?.content, const TextContent('later'));
    await listening.cancel();
    expect(orders, everyElement(['Other', 'Old']));

    // Kept, and not asked for again.
    final before = asked();
    await account!.close();
    await open();
    expect(names(), ['Other', 'Old']);
    expect(
      account!.chats.last.lastMessage?.content,
      const TextContent('later'),
    );
    await account!.reaches(AccountState.online);
    await staysSo(
      () => asked(),
      before,
      time: const Duration(milliseconds: 200),
    );
  });

  test('a chat with nothing at all says so, and is asked once', () async {
    await open();
    push({
      old: chat('Empty', [renamed('Empty')]),
      other: chat('Other', [at(weeksAgo, text('hello', sender: bob))]),
    });
    await account!.signInTo(server);
    var shown = await shows(
      (c) => c.length == 2 && !c.any((c) => c.isLastUnknown),
    );
    expect(names(shown), ['Other', 'Empty']);
    expect(shown.last.lastMessage, isNull);
    final before = asked();
    push({
      old: chat('Empty', [renamed('Still')], isLimited: false, isFirst: false),
    });
    shown = await shows((c) => names(c).contains('Still'));
    expect(names(shown), ['Other', 'Still']);
    await account!.close();
    await open();
    expect(account!.chats.last.isLastUnknown, isFalse);
    await account!.reaches(AccountState.online);
    await staysSo(
      () => asked(),
      before,
      time: const Duration(milliseconds: 200),
    );
    // The first message counts at once.
    push({
      old: chat(
        '',
        [text('hi', sender: bob)],
        isLimited: false,
        isFirst: false,
      ),
    });
    expect(
      names(
        await shows(
          (c) => c.first.lastMessage?.content == const TextContent('hi'),
        ),
      ),
      ['Still', 'Other'],
    );
  });

  test('a new chat of the user stands on top, without a question', () async {
    await open();
    push({
      other: chat('Other', [at(weeksAgo, text('hello', sender: bob))]),
    });
    await account!.signInTo(server);
    push({
      old: {
        'timeline': {
          'events': [
            event('m.room.create', {}, stateKey: ''),
            member(userId, name: 'Alice'),
            event('m.room.name', {'name': 'New'}, stateKey: ''),
          ],
          'limited': false,
          'prev_batch': '0',
        },
      },
    });
    final shown = await shows(
      (c) => c.length == 2 && !c.any((c) => c.isLastUnknown),
    );
    expect(names(shown), ['New', 'Other']);
    expect(asked(), 0);
  });

  test('a changed message is shown with its newest words', () async {
    final first = at(weeksAgo, text('first', sender: bob));
    messages[old] = [
      renamed('Old'),
      at(today, edit(first['event_id'], 'changed', sender: bob)),
      first,
    ];
    await open();
    push({
      old: chat('Old', [renamed('Old')]),
    });
    await account!.signInTo(server);
    final shown = await shows((c) => c.singleOrNull?.lastMessage != null);
    final last = shown.single.lastMessage!;
    expect(last.content, const TextContent('changed'));
    // By the message, not by its change.
    expect(last.time.millisecondsSinceEpoch, weeksAgo.millisecondsSinceEpoch);
  });

  test('one that could not be sent is not folded away behind news', () async {
    final others = server.overrides['/rooms/']!;
    server.overrides['/rooms/'] = (call) => call.path.contains('/send/')
        ? (403, {'errcode': 'M_FORBIDDEN'})
        : others(call);
    await open();
    push({
      old: {
        ...chat('Old', [at(weeksAgo, text('first', sender: bob))]),
        'account_data': {
          'events': [
            {
              'type': 'm.tag',
              'content': {
                'tags': {'m.lowpriority': <String, Object?>{}},
              },
            },
          ],
        },
      },
    });
    await account!.signInTo(server);
    await shows((c) => c.singleOrNull?.isFolded ?? false);
    final timeline = await account!.openTimeline(old);
    await timeline.send('lost');
    await shows((c) => !c.single.isFolded);
    await timeline.close();
    push({
      old: chat('Old', [text('news', sender: bob)], isFirst: false),
      other: chat('Other', [text('x', sender: bob)]),
    });
    final chats = await shows((c) => c.length == 2);
    expect(chats.firstWhere((c) => c.id == old).isFolded, isFalse);
  });

  test('a message behind hundreds of edits is not called none', () async {
    final first = at(longAgo, text('first', sender: bob));
    messages[old] = [
      for (var i = 0; i < 400; i++)
        at(today, edit(first['event_id'], 'changed $i', sender: bob)),
      first,
    ];
    messages[other] = [
      // Of another message that is not here any more.
      for (var i = 0; i < 40; i++) at(today, edit(r'$x', 'x $i', sender: bob)),
      at(weeksAgo, text('behind', sender: bob)),
    ];
    await open();
    push({
      old: chat('Old', [renamed('Old')]),
      other: chat('Other', [renamed('Other')]),
    });
    await account!.signInTo(server);
    final shown = await shows((c) => c.any((c) => c.lastMessage != null));
    expect(names(shown).first, 'Other');
    expect(shown.first.lastMessage!.content, const TextContent('behind'));
    // All three pages of the one, and two of the other.
    await comes('the end of the search', () => asked() == 5);
    final far = account!.chats.last;
    expect((far.lastMessage, far.isLastUnknown), (null, true));
    final before = asked();
    await staysSo(
      () => asked(),
      before,
      time: const Duration(milliseconds: 300),
      reason: 'not again and again',
    );
  });

  test('an empty page is not the end of the history', () async {
    isOdd = true;
    messages[old] = [at(weeksAgo, text('there', sender: bob))];
    await open();
    push({
      old: chat('Old', [renamed('Old')]),
    });
    await account!.signInTo(server);
    final shown = await shows((c) => c.singleOrNull?.isLastUnknown == false);
    expect(shown.single.lastMessage?.content, const TextContent('there'));
  });

  test('a message without its key, a deleted and an odd one have their '
      'place', () async {
    const deleted = '!deleted:example.test';
    const odd = '!odd:example.test';
    messages[old] = [
      at(
        weeksAgo,
        event('m.room.encrypted', {
          'algorithm': 'm.megolm.v1.aes-sha2',
          'ciphertext': 'AwgAEnACgAkLmt6qF84IK++J7UDH2Za1YVchHyprqTqsg',
          'session_id': 'unknown',
          'sender_key': 'nobody',
          'device_id': 'GONE',
        }, sender: bob),
      ),
    ];
    messages[deleted] = [
      {
        ...at(longAgo, text('', sender: bob)),
        'content': <String, Object?>{},
        'unsigned': {
          'redacted_because': event('m.room.redaction', {}, sender: bob),
        },
      },
      at(longAgo, text('before', sender: bob)),
    ];
    messages[odd] = [at(longAgo, text('', sender: bob))..remove('content')];
    await open();
    push({
      deleted: chat('Deleted', [renamed('Deleted')]),
      old: chat('Old', [renamed('Old')]),
      odd: chat('Odd', [renamed('Odd')]),
      other: chat('Other', [at(today, text('hello', sender: bob))]),
    });
    await account!.signInTo(server);
    final shown = await shows(
      (c) => c.where((c) => c.lastMessage != null).length == 3,
    );
    expect(names(shown).take(2), ['Other', 'Old']);
    expect(
      shown[1].lastMessage!.time.isAtSameMomentAs(
        DateTime.fromMillisecondsSinceEpoch(weeksAgo.millisecondsSinceEpoch),
      ),
      isTrue,
    );
    expect(shown.singleWhere((c) => c.name == 'Odd').lastMessage, isNull);
  });

  test('an old message that is found is no news', () async {
    final held = Completer<void>();
    holds = held.future;
    await open();
    push({
      other: chat('Other', [at(today, text('hello', sender: bob))]),
    });
    await account!.signInTo(server);
    await shows((chats) => chats.length == 1);
    final told = <String>[];
    account!.news.listen(
      (news) => told.addAll([
        for (final chat in news.chats)
          for (final id in chat.arrived) '${chat.chat.name} $id',
      ]),
    );
    messages[old] = [
      at(weeksAgo, text('one', sender: bob)),
      at(longAgo, text('mine')),
    ];
    push({
      old: {
        ...chat('Old', [renamed('Old')]),
        'unread_notifications': {'notification_count': 1, 'highlight_count': 0},
      },
    });
    await shows((chats) => chats.length == 2);
    told.clear();
    held.complete();
    final shown = await shows((c) => c.last.lastMessage != null);
    expect(shown.last.unread, 1);
    await staysSo(
      () => account!.chats.last.unread,
      1,
      time: const Duration(milliseconds: 300),
    );
    expect(
      told,
      isNot(anyElement(contains(messages[old]!.first['event_id'] as String))),
    );
    expect(
      server.calls.where(
        (call) =>
            call.path.contains('/receipt') ||
            call.path.contains('read_markers'),
      ),
      isEmpty,
    );
  });

  test('a former message that is deleted meanwhile is not shown', () async {
    final secret = at(weeksAgo, text('secret', sender: bob));
    await open();
    push({
      old: chat('Old', [secret]),
    });
    await account!.signInTo(server);
    await shows((chats) => chats.singleOrNull?.lastMessage != null);
    refuses = (_) => (403, {'errcode': 'M_FORBIDDEN'});
    push({
      old: chat('Old', [renamed('Old')], isFirst: false),
    });
    await shows((chats) => chats.single.isLastUnknown);
    push({
      old: chat(
        'Old',
        [redaction(secret['event_id'], sender: bob)],
        isLimited: false,
        isFirst: false,
      ),
    });
    await shows(
      (c) => c.single.lastMessage?.content != const TextContent('secret'),
    );
    await account!.close();
    await open();
    expect(
      '${account!.chats.single.lastMessage?.content}',
      isNot(contains('secret')),
    );
    expect(
      account!.chats.single.lastMessage?.content,
      isNot(const TextContent('secret')),
    );
  });

  test('a former message that is deleted in the gap is not shown', () async {
    final secret = at(weeksAgo, text('secret', sender: bob));
    await open();
    push({
      old: chat('Old', [secret]),
    });
    await account!.signInTo(server);
    await shows((chats) => chats.singleOrNull?.lastMessage != null);
    refuses = (_) => (403, {'errcode': 'M_FORBIDDEN'});
    push({
      old: chat('Old', [
        redaction(secret['event_id'], sender: bob),
      ], isFirst: false),
    });
    final shown = await shows((chats) => chats.single.isLastUnknown);
    expect(
      shown.single.lastMessage?.content,
      isNot(const TextContent('secret')),
    );
  });

  test('on a workplace device a chat keeps its place after a gap', () async {
    final now = DateTime.now();
    refuses = (_) => (403, {'errcode': 'M_FORBIDDEN'});
    account = await storage.openAccount(
      httpClient: server,
      profile: const WorkplaceProfile(KeptDays.seven),
      chosenChats: {old, other},
    );
    push({
      old: chat('Old', [
        at(now.subtract(const Duration(days: 1)), text('one', sender: bob)),
      ]),
      other: chat('Other', [
        at(now.subtract(const Duration(days: 3)), text('two', sender: bob)),
      ]),
    });
    await account!.signInTo(server);
    var shown = await shows(
      (c) => c.length == 2 && c.every((c) => c.lastMessage != null),
    );
    expect(names(shown), ['Old', 'Other']);
    push({
      old: chat('Old', [renamed('Old')], isFirst: false),
    });
    shown = await shows((c) => c.any((c) => c.isLastUnknown));
    expect(names(shown), ['Old', 'Other']);
    // Its words are not kept beside those that are counted.
    expect(shown.first.lastMessage, isNull);
  });

  group('a list that is shown in the middle of a sync', () {
    /// Shows the list again and again, as a setting, an answer or a bridge can
    /// at any moment, and returns the lists until [isOver].
    Future<List<List<Chat>>> showAgain(Future<void> Function() during) async {
      final lists = <List<Chat>>[];
      final updates = account!.chatUpdates.listen(lists.add);
      var isOver = false;
      Future<void> again() async {
        while (!isOver) {
          account!.hidesBots = !account!.hidesBots;
          await Future<void>.delayed(Duration.zero);
        }
      }

      final showing = again();
      await during();
      isOver = true;
      await showing;
      await updates.cancel();
      return lists;
    }

    Map<String, Object?> both() {
      final now = DateTime.now();
      return {
        old: chat('Old', [
          at(now.subtract(const Duration(days: 3)), text('one', sender: bob)),
        ]),
        other: chat('Other', [
          at(now.subtract(const Duration(days: 1)), text('two', sender: bob)),
        ]),
      };
    }

    for (final (what, profile) in const <(String, DeviceProfile)>[
      ('a personal device', PersonalProfile()),
      ('a workplace device', WorkplaceProfile(KeptDays.seven)),
    ]) {
      test('has every chat at its place after a gap on $what', () async {
        const low = '!low:example.test';
        refuses = (_) => (403, {'errcode': 'M_FORBIDDEN'});
        account = await storage.openAccount(
          httpClient: server,
          profile: profile,
          chosenChats: {old, other, low},
        );
        // One above and one below, so that it can leave its place both ways.
        push({
          ...both(),
          low: chat('Low', [
            at(
              DateTime.now().subtract(const Duration(days: 5)),
              text('three', sender: bob),
            ),
          ]),
        });
        await account!.signInTo(server);
        await shows(
          (c) => c.length == 3 && c.every((c) => c.lastMessage != null),
        );
        final lists = await showAgain(() async {
          push({
            old: chat('Old', [renamed('Old')], isFirst: false),
          });
          await shows((c) => c.any((c) => c.isLastUnknown));
        });
        expect(lists.length, greaterThan(3));
        for (final list in lists) {
          expect(names(list), ['Other', 'Old', 'Low']);
        }
      });
    }

    test('has no chat of which not even the name is known', () async {
      await open();
      await account!.signInTo(server);
      final lists = await showAgain(() async {
        push({
          ...both(),
          for (var i = 0; i < 30; i++)
            '!$i:example.test': chat('$i', [
              at(longAgo.add(Duration(days: i)), text('x', sender: bob)),
            ]),
        });
        await shows((c) => c.length == 32);
      });
      final wanted = ['Other', 'Old', for (var i = 29; i >= 0; i--) '$i'];
      for (final list in lists.where((list) => list.isNotEmpty)) {
        expect(names(list), wanted);
      }
    });

    test('has no chat at the time of an edit', () async {
      await open();
      final chats = both();
      push(chats);
      await account!.signInTo(server);
      await shows(
        (c) => c.length == 2 && c.every((c) => c.lastMessage != null),
      );
      final said =
          ((chats[old]! as Map)['timeline'] as Map)['events'] as List<Object?>;
      final lists = await showAgain(() async {
        push({
          old: chat(
            'Old',
            [
              at(
                today,
                event('m.room.message', {
                  'msgtype': 'm.text',
                  'body': '* other words',
                  'm.new_content': {'msgtype': 'm.text', 'body': 'other words'},
                  'm.relates_to': {
                    'rel_type': 'm.replace',
                    'event_id': (said.single! as Map)['event_id'],
                  },
                }, sender: bob),
              ),
            ],
            isFirst: false,
            isLimited: false,
          ),
        });
        await shows(
          (c) => c.any(
            (c) => c.lastMessage?.content == const TextContent('other words'),
          ),
        );
      });
      for (final list in lists) {
        expect(names(list), ['Other', 'Old']);
      }
    });
  });

  test('offline it waits, and a server that refuses is left alone', () async {
    await open();
    push({
      other: chat('Other', [at(weeksAgo, text('hello', sender: bob))]),
      for (var i = 0; i < 7; i++)
        '!$i:example.test': chat('$i', [renamed('$i')]),
    });
    var refusals = 0;
    refuses = (id) => id == '!3:example.test'
        ? (403, {'errcode': 'M_FORBIDDEN'})
        : ++refusals <= 2
        ? (429, {'errcode': 'M_LIMIT_EXCEEDED', 'retry_after_ms': 100})
        : null;
    for (var i = 0; i < 7; i++) {
      messages['!$i:example.test'] = [
        at(longAgo.add(Duration(days: i)), text('m$i', sender: bob)),
      ];
    }
    await account!.signInTo(server);
    var shown = await shows(
      (c) => c.where((c) => c.lastMessage != null).length == 7,
    );
    expect(names(shown), ['Other', '6', '5', '4', '2', '1', '0', '3']);
    // Refused for good: once, and it still says that it does not know.
    expect(shown.last.isLastUnknown, isTrue);
    final before = asked();
    await staysSo(
      () => asked(),
      before,
      time: const Duration(milliseconds: 300),
    );

    server.goOffline();
    await account!.reaches(AccountState.offline);
    await account!.close();
    await open();
    await staysSo(
      () => names(),
      names(shown),
      time: const Duration(milliseconds: 200),
    );
    refuses = null;
    server.isOnline = true;
    shown = await shows((c) => c.every((c) => c.lastMessage != null));
    expect(names(shown), ['Other', '6', '5', '4', '3', '2', '1', '0']);
  });

  test('a restart in the middle goes on where it was', () async {
    final held = Completer<void>();
    holds = held.future;
    await open();
    push({
      other: chat('Other', [at(weeksAgo, text('hello', sender: bob))]),
      for (var i = 0; i < 20; i++)
        '!$i:example.test': chat('$i', [renamed('$i')]),
    });
    for (var i = 0; i < 20; i++) {
      messages['!$i:example.test'] = [
        at(longAgo.add(Duration(days: i)), text('m$i', sender: bob)),
      ];
    }
    await account!.signInTo(server);
    await shows((chats) => chats.length == 21);
    await until(
      Stream<void>.periodic(const Duration(milliseconds: 10)),
      () => null,
      (_) => asked() > 0,
    );
    // A few at a time.
    expect(asked(), lessThanOrEqualTo(3));
    await account!.close();
    held.complete();
    holds = null;
    await open();
    expect(account!.chats.first.name, 'Other');
    final shown = await shows((c) => c.every((c) => c.lastMessage != null));
    expect(names(shown), ['Other', for (var i = 19; i >= 0; i--) '$i']);
  });

  test(
    'a workplace device keeps nothing that is older than its days',
    () async {
      messages[old] = [
        renamed('Old'),
        at(longAgo, text('too old', sender: bob)),
      ];
      account = await storage.openAccount(
        httpClient: server,
        profile: const WorkplaceProfile(KeptDays.seven),
        chosenChats: {old},
      );
      push({
        old: chat('Old', [renamed('Old')]),
      });
      await account!.signInTo(server);
      final shown = await shows((c) => c.singleOrNull?.isLastUnknown == false);
      expect(shown.single.lastMessage, isNull);
      expect(asked(), greaterThan(0));
      await account!.close();
      account = null;
      expect(await storage.dump(), isNot(contains('too old')));
    },
  );
}
