// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'support/counted_database.dart';
import 'support/fake_server.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';

/// Thousands of events come in one sync, as after a start in big groups.
void main() {
  late FakeServer server;
  late Storage storage;
  late CountedDatabase counted;
  MatrixAccount? account;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    storage = await Storage.temporary();
    storage.wrap = (name, db) =>
        name == 'matrix' ? counted = CountedDatabase(db) : db;
  });
  tearDown(() async {
    await account?.close();
    account = null;
    storage.delete();
  });

  Future<MatrixAccount> open() async =>
      account = await storage.openAccount(httpClient: server);

  List<String> textsOf(ChatTimeline timeline) => [
    for (final message in timeline.state.messages)
      if (message.content case TextContent(:final text)) text,
  ];

  /// What it took to take in [events] and one more message.
  Future<({int states, int lists, int written, int writes, int commits})>
  workFor(ChatTimeline timeline, List<Map<String, Object?>> events) async {
    var (states, lists) = (0, 0);
    final subscriptions = [
      timeline.states.listen((_) => states++),
      account!.chatUpdates.listen((_) => lists++),
    ];
    counted.reset();
    final end = text('end', sender: bob);
    server.pushRoom(timeline: [...events, end]);
    await timeline.shows((s) => s.messages.firstOrNull?.id == end['event_id']);
    await until(
      account!.chatUpdates,
      () => account!.chats,
      (chats) => chats.single.lastMessage?.id == end['event_id'],
    );
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
    return (
      states: states,
      lists: lists,
      written: counted.written,
      writes: counted.writes.values.fold(0, (sum, n) => sum + n),
      commits: counted.commits,
    );
  }

  final poll = event('org.matrix.msc3381.poll.start', {
    'org.matrix.msc1767.text': 'Where?',
    'org.matrix.msc3381.poll.start': {
      'kind': 'org.matrix.msc3381.poll.disclosed',
      'max_selections': 1,
      'question': {'org.matrix.msc1767.text': 'Where?'},
      'answers': [
        {'id': 'a', 'org.matrix.msc1767.text': 'Here'},
        {'id': 'b', 'org.matrix.msc1767.text': 'There'},
      ],
    },
  });
  final own = text('mine');
  String person(int i) => '@p$i:example.test';

  final kinds = <String, Map<String, Object?> Function(int i, List<Object?>)>{
    'messages': (i, _) => text('new $i', sender: person(i)),
    'reactions': (i, _) => reaction(own['event_id'], '👍', sender: person(i)),
    'edits': (i, old) => edit(old[i], 'changed $i', sender: bob),
    'edits of one message': (i, _) => edit(own['event_id'], 'mine $i'),
    'deletions': (i, old) => redaction(old[i], sender: bob),
    'votes': (i, _) => event('org.matrix.msc3381.poll.response', {
      'm.relates_to': {'rel_type': 'm.reference', 'event_id': poll['event_id']},
      'org.matrix.msc3381.poll.response': {
        'answers': ['a'],
      },
    }, sender: person(i)),
    'members': (i, _) => member(person(i), name: 'Person $i'),
  };
  for (final MapEntry(key: name, value: make) in kinds.entries) {
    test('the work grows with the $name, not with their square', () async {
      await open();
      await account!.signInTo(server);
      final old = [for (var i = 0; i < 600; i++) text('old $i', sender: bob)];
      await account!.receiveChat(server, [own, poll, ...old]);
      final timeline = await account!.openTimeline(roomId);
      while (timeline.state.messages.length < old.length) {
        await timeline.loadOlder();
      }
      List<Map<String, Object?>> some(int from, int count) => [
        for (var i = from; i < from + count; i++)
          make(i, [for (final message in old) message['event_id']]),
      ];
      final few = await workFor(timeline, some(0, 100));
      final many = await workFor(timeline, some(100, 400));
      // Shown a few times and stored at once, whatever there is.
      for (final (work, events) in [(few, 100), (many, 400)]) {
        expect(work.states, lessThan(8), reason: '$work');
        expect(work.lists, lessThan(8), reason: '$work');
        // One is the sync. The search index follows in parts of many events.
        expect(work.commits, lessThan(15 + events ~/ 20), reason: '$work');
      }
      // Four times as many events. The list of all IDs is written once more.
      expect(many.writes, lessThan(few.writes * 4 + 50), reason: '$few $many');
      expect(
        many.written,
        lessThan(few.written * 4 + 50000),
        reason: '$few $many',
      );
    });
  }

  test('a sync is stored whole or not at all, with its place', () async {
    await open();
    await account!.signInTo(server);
    final words = text('words', sender: bob);
    await account!.receiveChat(server, [words]);
    // With the picture of a link in the chat, an edit looks into the database
    // while the sync is stored.
    await storage.opened['matrix_files']!.insert('files', {
      'account_id': userId,
      'chat_id': roomId,
      'message_id': r'$link',
      'part': 'linkPicture',
      'size': 1,
      'used_at': 1,
      'is_unsent': 0,
    });
    final events = [
      edit(words['event_id'], 'changed', sender: bob),
      for (var i = 0; i < 300; i++) text('new $i', sender: bob),
    ];
    final wanted = [for (var i = 299; i >= 0; i--) 'new $i', 'changed'];

    /// The place in the syncs, and the messages.
    Future<(Object?, int)> stored(Database db) async => (
      (await db.query('box_client', where: "k = 'prev_batch'")).single['v'],
      (await db.query('box_events')).length,
    );
    final before = await stored(storage.opened['matrix']!);

    // The program ends just before the sync is stored.
    Storage? killed;
    counted.beforeCommit = () async => killed ??= storage.snapshot();
    server.pushRoom(timeline: events);
    await until(
      account!.chatUpdates,
      () => account!.chats,
      (chats) =>
          chats.single.lastMessage?.content == const TextContent('new 299'),
    );
    counted.beforeCommit = null;

    /// All messages after a start, once there are so many.
    Future<List<String>> after(Storage storage, int count) async {
      account = await storage.openAccount(httpClient: server);
      final timeline = await account!.openTimeline(roomId);
      while (textsOf(timeline).length < count) {
        final loaded = timeline.state.messages.length;
        await timeline.loadOlder();
        if (timeline.state.messages.length == loaded) {
          await timeline.states.first.timeout(const Duration(seconds: 10));
        }
      }
      return textsOf(timeline);
    }

    await account!.close();
    account = null;
    addTearDown(() => killed!.delete());
    expect(await after(storage, wanted.length), wanted);
    await account!.close();
    account = null;

    // Neither the messages nor the place of the sync were stored, so the server
    // says all of it again.
    expect(await killed!.inspect('matrix', stored), before);
    server.pushRoom(timeline: events);
    expect(await after(killed!, wanted.length), wanted);
  });
}
