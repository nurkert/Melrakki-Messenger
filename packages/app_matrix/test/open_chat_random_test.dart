// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_server.dart';
import 'support/stepped_database.dart';
import 'support/storage.dart';

const bob = '@bob:example.test';
const carol = '@carol:example.test';

typedef Event = Map<String, Object?>;

/// What a server knows of a chat, and what has to be seen of that. Slow and
/// plain, and nothing here is shared with the program.
final class Model {
  Model(this.random);

  final Random random;
  final history = <Event>[];
  var _words = 0;
  static final _begin = DateTime.utc(2026, 5).millisecondsSinceEpoch;

  Event add(Event event) {
    final said = {...event, 'origin_server_ts': _begin + 1000 * history.length};
    history.add(said);
    return said;
  }

  static Object? relation(Event event, String type) =>
      switch ((event['content']! as Event)['m.relates_to']) {
        {'rel_type': final String is_, 'event_id': final Object id}
            when is_ == type =>
          id,
        _ => null,
      };

  Iterable<Event> get messages => history.where(
    (e) => e['type'] == 'm.room.message' && relation(e, 'm.replace') == null,
  );

  Set<Object?> get deleted => {for (final event in history) ?event['redacts']};

  /// Something that somebody does, often with what has just been said.
  Event invent() {
    Event? some(Iterable<Event> all) {
      final left = [
        for (final event in all)
          if (!deleted.contains(event['event_id'])) event,
      ];
      if (left.isEmpty) return null;
      final recent = random.nextBool() ? min(3, left.length) : left.length;
      return left[left.length - 1 - random.nextInt(recent)];
    }

    final sender = random.nextBool() ? bob : carol;
    final target = some(messages);
    switch (random.nextInt(10)) {
      case 0 || 1 when target != null:
        return add(
          edit(
            target['event_id'],
            'changed ${_words++}',
            sender: target['sender']! as String,
          ),
        );
      case 2 || 3 when target != null:
        return add(
          reaction(
            target['event_id'],
            '👍',
            sender: '@p${_words++}:example.test',
          ),
        );
      case 4 when target != null:
        return add(
          redaction(target['event_id'], sender: target['sender']! as String),
        );
      case 5:
        // Not of an edit: what is left of that says no more that it was one.
        final about = some(
          history.where((e) => relation(e, 'm.annotation') != null),
        );
        if (about == null) break;
        return add(
          redaction(about['event_id'], sender: about['sender']! as String),
        );
    }
    return add(text('words ${_words++}', sender: sender));
  }

  /// As the server gives it to whoever asks now.
  Event told(Event event) => deleted.contains(event['event_id'])
      ? {
          ...event,
          'content': <String, Object?>{},
          'unsigned': {
            'redacted_because': history.firstWhere(
              (e) => e['redacts'] == event['event_id'],
            ),
          },
        }
      : event;

  /// All messages with their words and reactions, newest first.
  List<String> get seen {
    final deleted = this.deleted;
    final result = <String>[];
    for (final message in messages) {
      final id = message['event_id'];
      if (deleted.contains(id)) {
        result.add('$id deleted');
        continue;
      }
      final about = history.where((e) => !deleted.contains(e['event_id']));
      final edits = about.where((e) => relation(e, 'm.replace') == id);
      final content = (edits.lastOrNull ?? message)['content']! as Event;
      final words = (content['m.new_content'] as Event? ?? content)['body'];
      final reactions = about.where((e) => relation(e, 'm.annotation') == id);
      result.add('$id $words ${reactions.length}');
    }
    return [...result.reversed];
  }
}

/// An open chat against a simple model, whatever comes together.
void main() {
  late Storage storage;
  late FakeServer server;
  MatrixAccount? account;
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

  List<String> shown(ChatTimeline timeline) => [
    for (final message in timeline.state.messages)
      switch (message.content) {
        TextContent(:final text) =>
          '${message.id} $text '
              '${message.reactions.fold(0, (sum, r) => sum + r.count)}',
        RedactedContent() => '${message.id} deleted',
        final other => '${message.id} $other',
      },
  ];

  for (var seed = 0; seed < 8; seed++) {
    test('an open chat shows what was said: $seed', () async {
      final random = Random(seed);
      final model = Model(random);
      final history = model.history;
      var told = 0;

      /// Everything new in one sync, or with a gap only the end of it.
      void tell({bool hasGap = false}) {
        final from = hasGap && history.length > told + 1
            ? told + 1 + random.nextInt(history.length - told - 1)
            : told;
        server.pushRoom(
          timeline: [...history.skip(from).map(model.told)],
          gapFrom: from > told ? 'at $from' : null,
        );
        told = history.length;
      }

      Future<void> pause() =>
          Future<void>.delayed(Duration(milliseconds: random.nextInt(12)));

      server.overrides['/rooms/'] = (call) async {
        final asked = call.url.queryParameters;
        if (call.path.endsWith('/messages')) {
          final from = asked['from']!;
          final end = from == 'before' ? 0 : int.parse(from.split(' ').last);
          final start = max(0, end - int.parse(asked['limit']!));
          // What was said before the answer left, and an answer that is late.
          final chunk = [
            ...history.sublist(start, end).reversed.map(model.told),
          ];
          await pause();
          return (
            200,
            {
              'start': from,
              'end': ?start > 0 ? 'at $start' : null,
              'chunk': chunk,
            },
          );
        }
        if (call.path.contains('/send/')) {
          await pause();
          final said = model.add(
            event(
              'm.room.message',
              call.body,
              unsigned: {'transaction_id': call.path.split('/').last},
            ),
          );
          // The sync can bring it before the answer does.
          tell();
          await pause();
          return (200, {'event_id': said['event_id']!});
        }
        return null;
      };

      account = await storage.openAccount(httpClient: server);
      await account!.signInTo(server);
      for (var i = 0; i < 5; i++) {
        model.invent();
      }
      told = history.length;
      await account!.receiveChat(server, [...history.map(model.told)]);
      final timeline = await account!.openTimeline(roomId);

      /// Nothing is stale, missing, doubled or in another place, and that
      /// without anything else that comes.
      Future<void> agrees(String when) async {
        bool isRight() {
          final all = model.seen;
          final now = shown(timeline);
          return now.isNotEmpty &&
              now.length <= all.length &&
              jsonEncode(now) == jsonEncode([...all.take(now.length)]);
        }

        final watch = Stopwatch()..start();
        while (!isRight()) {
          // After a gap there may be only something about older messages.
          if (shown(timeline).isEmpty) await timeline.loadOlder();
          if (watch.elapsed > const Duration(seconds: 12)) {
            expect(
              shown(timeline),
              model.seen.take(shown(timeline).length),
              reason: '$when of $seed',
            );
            fail('nothing is shown');
          }
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
      }

      for (var round = 0; round < 12; round++) {
        final others = <Future<void>>[];
        final sends = random.nextInt(3) == 0;
        var failures = sends ? 0 : random.nextInt(3);
        if (failures > 0) {
          onWrite = () async {
            if (failures > 0 && random.nextInt(4) == 0) {
              failures--;
              throw StateError('the disk is full');
            }
          };
        }
        if (random.nextBool()) {
          others.add(timeline.loadOlder().onError((_, _) {}));
        }
        // One sync after the other, without a pause at times.
        for (var syncs = 1 + random.nextInt(4); syncs > 0; syncs--) {
          for (
            var i = random.nextInt(random.nextBool() ? 5 : 60);
            i >= 0;
            i--
          ) {
            model.invent();
          }
          tell(hasGap: random.nextInt(5) == 0);
          if (sends && random.nextBool()) {
            others.add(timeline.send('mine $round $syncs'));
          }
          if (random.nextBool()) await pause();
        }
        await Future.wait(others);
        onWrite = () async {};
        await agrees('round $round');
      }
      // A sync that a full disk refused is shown, and comes once more. Another
      // one says that this is over.
      final last = model.add(text('the last words', sender: bob));
      tell();
      await timeline.shows(
        (s) => s.messages.firstOrNull?.id == last['event_id'],
      );
      await agrees('the end');
      for (var tries = 0; timeline.state.hasOlder; tries++) {
        if (tries == 100) fail('there is always something older');
        await timeline.loadOlder();
      }
      await agrees('all of it');
      expect(shown(timeline), model.seen);

      // The same after a restart, from what is stored.
      await account!.close();
      account = await storage.openAccount(httpClient: server);
      final again = await account!.openTimeline(roomId);
      while (again.state.hasOlder) {
        await again.loadOlder();
      }
      expect(shown(again), model.seen);
    });
  }
}
