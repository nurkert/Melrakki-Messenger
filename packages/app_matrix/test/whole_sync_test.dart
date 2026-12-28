// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart'
    show Event, RoomId, SyncStatus, SyncStatusUpdate;
import 'package:sqflite_common/sqlite_api.dart';

import 'support/fake_server.dart';
import 'support/stepped_database.dart';
import 'support/storage.dart';
import 'support/waiting.dart';

const bob = '@bob:example.test';

/// The messages of a chat and the place in the syncs agree on the disk, whenever
/// the program ends and whatever cannot be written.
void main() {
  late FakeServer server;
  late Storage storage;
  MatrixAccount? account;

  /// Called before each write to the database of the messages.
  late Future<void> Function() onWrite;

  setUpAll(loadLibrary);
  setUp(() async {
    server = FakeServer();
    onWrite = () async {};
    storage = await Storage.temporary();
    storage.wrap = (name, db) =>
        name == 'matrix' ? SteppedDatabase(db, () => onWrite()) : db;
  });
  tearDown(() async {
    onWrite = () async {};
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

  /// The place, and the messages in the order in which they are listed.
  Future<(Object?, List<String>)> stored(Database db) async {
    final events = {
      for (final row in await db.query('box_events'))
        if (jsonDecode(row['v']! as String) case final Map<String, Object?> e)
          e['event_id']! as String: e,
    };
    final lists = await db.query(
      'box_timeline_fragments',
      where: "k NOT LIKE '%SENDING'",
    );
    return (
      (await db.query(
        'box_client',
        where: "k = 'prev_batch'",
      )).firstOrNull?['v'],
      [
        for (final row in lists)
          for (final id in jsonDecode(row['v']! as String) as List)
            if (events[id]?['content'] case {'body': final String body}
                when !body.startsWith('* '))
              body,
      ],
    );
  }

  /// With this in a chat an edit or a deletion looks into the database while its
  /// sync is stored.
  Future<void> addLinkPicture() =>
      storage.opened['matrix_files']!.insert('files', {
        'account_id': userId,
        'chat_id': roomId,
        'message_id': r'$link',
        'part': 'linkPicture',
        'size': 1,
        'used_at': 1,
        'is_unsent': 0,
      });

  Future<List<String>> allShown(int count) async {
    final timeline = await account!.openTimeline(roomId);
    while (textsOf(timeline).length < count) {
      final before = timeline.state.messages.length;
      await timeline.loadOlder();
      if (timeline.state.messages.length == before) {
        await timeline.states.first.timeout(const Duration(seconds: 20));
      }
    }
    return textsOf(timeline);
  }

  for (var seed = 0; seed < 4; seed++) {
    test(
      'killed at every write, on a disk that is full at times: $seed',
      () async {
        final random = Random(seed);
        final first = text('first', sender: bob);
        final loose = text('loose', sender: bob);
        await open();
        await account!.signInTo(server);
        await account!.receiveChat(server, [first, loose]);
        await addLinkPicture();
        final timeline = await account!.openTimeline(roomId);

        final killed = <Storage>[];
        addTearDown(() {
          for (final storage in killed) {
            storage.delete();
          }
        });
        var failures = 2;
        onWrite = () async {
          killed.add(storage.snapshot());
          if (failures > 0 && random.nextInt(8) == 0) {
            failures--;
            throw StateError('the disk is full');
          }
        };
        const syncs = 5;
        final wanted = ['loose', 'first'];
        final ends = {'loose'};
        for (var i = 0; i < syncs; i++) {
          final count = 5 + random.nextInt(30);
          final events = [
            for (var n = 0; n < count; n++) text('$i $n', sender: bob),
          ];
          wanted.insertAll(0, [for (var n = count - 1; n >= 0; n--) '$i $n']);
          ends.add('$i ${count - 1}');
          // Somewhere among them, so that there is something before and after.
          events.insert(
            random.nextInt(count),
            edit(loose['event_id'], 'loose', sender: bob),
          );
          server.pushRoom(timeline: events);
          await until(
            timeline.states,
            () => timeline.state,
            (state) => textsOf(timeline).firstOrNull == '$i ${count - 1}',
            timeout: const Duration(seconds: 60),
          );
        }
        expect(textsOf(timeline), wanted);
        onWrite = () async {};
        await account!.close();
        account = null;

        final byPlace = <Object?, List<String>>{};
        for (final storage in [...killed, storage]) {
          final (place, texts) = await storage.inspect('matrix', stored);
          // Each sync is there from its first message to its last.
          expect(wanted.skip(wanted.length - texts.length), texts);
          expect(ends, contains(texts.first));
          // And its place came with it, neither before nor after.
          expect(byPlace[place] ??= texts, texts, reason: '$place');
        }
        expect(byPlace.values.map((texts) => texts.length), contains(2));
        expect(byPlace.values.last, wanted);
        await open();
        expect(await allShown(wanted.length), wanted);
      },
    );
  }

  group('messages that an earlier version lost', () {
    /// The chat as it was left, with its messages, newest first.
    Future<void> lose(List<String> listed, {bool isLooked = false}) =>
        storage.inspect('matrix', (db) async {
          final ids = {
            for (final row in await db.query('box_events'))
              if (jsonDecode(row['v']! as String) case {
                'event_id': final String id,
                'content': {'body': final String body},
              })
                body: id,
          };
          await db.update('box_timeline_fragments', {
            'v': jsonEncode([for (final words in listed) ids[words]]),
          }, where: "k NOT LIKE '%SENDING'");
          if (!isLooked) await db.execute('PRAGMA user_version = 0');
        });

    late List<Map<String, Object?>> all;
    late List<String?> asked;
    setUp(() async {
      all = [for (var i = 0; i < 9; i++) text('m$i', sender: bob)];
      asked = [];
      server.overrides['/rooms/'] = (call) async {
        if (!call.path.endsWith('/messages')) return null;
        asked.add(call.url.queryParameters['from']);
        return (
          200,
          {
            'chunk': [...all.reversed],
            'start': 'x',
          },
        );
      };
      await open();
      await account!.signInTo(server);
      await account!.receiveChat(server, all);
      await account!.close();
      account = null;
    });

    test('come back once, in their order', () async {
      final place = (await storage.inspect('matrix', stored)).$1;
      // A sync with an edit had stored only what came before that, and others
      // have come since.
      await lose(['m8', 'm7', 'm2', 'm1', 'm0']);
      await open();
      expect(
        account!.chats.single.lastMessage?.content,
        const TextContent('m8'),
      );
      expect(await allShown(9), [for (var i = 8; i >= 0; i--) 'm$i']);
      expect(asked, [place]);
      expect(account!.chats.single.unread, 0);
      await account!.close();
      await open();
      expect(await allShown(9), [for (var i = 8; i >= 0; i--) 'm$i']);
      expect(asked, hasLength(1));
    });

    test('are not taken for those from before a gap', () async {
      await lose(['m8', 'm7', 'm6']);
      await open();
      await account!.close();
      account = null;
      expect((await storage.inspect('matrix', stored)).$2, ['m8', 'm7', 'm6']);
    });

    test('are looked for once', () async {
      // The first start of a new version was that of [setUp].
      await lose(['m8', 'm0'], isLooked: true);
      await open();
      await account!.close();
      account = null;
      expect((await storage.inspect('matrix', stored)).$2, ['m8', 'm0']);
    });

    test('are not taken for a message that waits', () async {
      server.overrides['/rooms/'] = (call) async => call.path.contains('/send/')
          ? throw const SocketException('offline')
          : null;
      await open();
      final timeline = await account!.openTimeline(roomId);
      await timeline.send('waiting');
      await account!.close();
      account = null;
      await storage.inspect(
        'matrix',
        (db) => db.execute('PRAGMA user_version = 0'),
      );
      await open();
      await account!.close();
      account = null;
      expect((await storage.inspect('matrix', stored)).$2, [
        for (var i = 8; i >= 0; i--) 'm$i',
      ]);
    });
  });

  test('a page of history that could not be stored is loaded again', () async {
    final pages = {
      'before': (['b', 'a'], 'older'),
      'older': (['z', 'y'], null),
    };
    final events = {
      for (final words in ['z', 'y', 'a', 'b']) words: text(words, sender: bob),
    };
    var isAnswered = false;
    server.overrides['/rooms/'] = (call) async {
      if (!call.path.endsWith('/messages')) return null;
      isAnswered = true;
      final (words, end) = pages[call.url.queryParameters['from']]!;
      return (
        200,
        {
          'chunk': [for (final word in words) events[word]],
          'start': 'x',
          'end': ?end,
        },
      );
    };
    await open();
    await account!.signInTo(server);
    await account!.receiveChat(server, [text('new', sender: bob)]);
    final timeline = await account!.openTimeline(roomId);
    onWrite = () async {
      if (isAnswered) throw StateError('the disk is full');
    };
    for (var tries = 0; tries < 3; tries++) {
      isAnswered = false;
      await timeline.loadOlder().onError((_, _) {});
      expect(isAnswered, isTrue);
    }
    expect((await stored(storage.opened['matrix']!)).$2, ['new']);
    onWrite = () async {};
    const all = ['new', 'b', 'a', 'z', 'y'];
    for (var tries = 0; tries < 6; tries++) {
      await timeline.loadOlder();
    }
    expect(textsOf(timeline), all);
    await account!.close();
    account = null;
    expect((await storage.inspect('matrix', stored)).$2, all);
  });

  test(
    'a chat that was left while the disk was full does not return',
    () async {
      await open();
      await account!.signInTo(server);
      await account!.receiveChat(server, [text('hello', sender: bob)]);
      onWrite = () async => throw StateError('the disk is full');
      server.pushLeave();
      await account!.reaches(AccountState.offline);
      onWrite = () async {};
      await account!.reaches(AccountState.online);
      expect(account!.chats, isEmpty);
      await account!.close();
      await open();
      expect(account!.chats, isEmpty);
    },
  );

  test('an open chat is up to date after an answer that was dropped', () async {
    await open();
    await account!.signInTo(server);
    await account!.receiveChat(server, [text('hello', sender: bob)]);
    final timeline = await account!.openTimeline(roomId);
    final client = account!.sdkClient!;
    // The SDK can give an answer up without saying so, and goes on to the next.
    client.onSyncStatus.add(const SyncStatusUpdate(SyncStatus.processing));
    client.onTimelineEvent.add(
      Event.fromJson(
        text('meanwhile', sender: bob),
        client.getRoomById(const RoomId(roomId))!,
      ),
    );
    await staysSo(
      () => textsOf(timeline),
      ['hello'],
      time: const Duration(milliseconds: 50),
      reason: 'at the end of the answer',
    );
    client.onSyncStatus.add(
      const SyncStatusUpdate(SyncStatus.waitingForResponse),
    );
    await until(
      timeline.states,
      () => timeline.state,
      (_) => textsOf(timeline).firstOrNull == 'meanwhile',
      timeout: const Duration(seconds: 5),
    );
  });
}
