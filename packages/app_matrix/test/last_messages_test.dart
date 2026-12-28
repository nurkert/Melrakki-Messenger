// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/storage.dart';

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

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
    messages = {};
    refuses = null;
    holds = null;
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
          if (!isFiltered || event['type'] == 'm.room.message') event,
      ].skip(from).take(limit).toList();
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
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(asked(), before);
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
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(asked(), before);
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
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(asked(), before);

    server.goOffline();
    await account!.reaches(AccountState.offline);
    await account!.close();
    await open();
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(names(), names(shown));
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
