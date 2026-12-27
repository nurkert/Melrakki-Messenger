// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 5))
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test/support/fake_server.dart';
import '../test/support/storage.dart';
import '../test/support/thread_server.dart';

/// Measures what a message costs while a thread of 5,000 invented messages is
/// read on its own. Not a part of the checks, because times mean nothing while
/// something else is running:
///
///     flutter test --no-pub benchmark/whole_thread_test.dart
///
/// Tests run as JIT code. Whether a frame is late only a profile build can say.
const _count = 5000;

void main() {
  setUpAll(loadLibrary);
  test('$_count messages in a thread', () async {
    const bob = '@bob:example.test';
    final server = FakeServer();
    final threads = ThreadServer(server);
    final storage = await Storage.temporary();
    addTearDown(storage.delete);
    final root = text('root', sender: bob);
    final id = root['event_id']! as String;
    Map<String, Object?> answer(int i) => event('m.room.message', {
      'msgtype': 'm.text',
      'body': 'answer $i',
      'm.relates_to': {'rel_type': 'm.thread', 'event_id': id},
    }, sender: bob);
    threads.events
      ..add(root)
      ..addAll([for (var i = 0; i < _count; i++) answer(i)])
      ..addAll([for (var i = 0; i < 40; i++) text('beside $i', sender: bob)]);
    // Quick, so that only the program is measured.
    final path = '/rooms/${Uri.encodeComponent(roomId)}/relations/';
    final newest = threads.events.sublist(1, _count + 1).reversed.toList();
    server.overrides[path] = (call) {
      if (!call.path.endsWith('m.thread')) {
        return (200, {'chunk': const <Object?>[], 'recursion_depth': 3});
      }
      final from = int.parse(call.url.queryParameters['from'] ?? '0');
      return (
        200,
        {
          'chunk': newest.skip(from).take(50).toList(),
          if (from + 50 < _count) 'next_batch': '${from + 50}',
        },
      );
    };
    final account = await storage.openAccount(httpClient: server);
    addTearDown(account.close);
    await account.signInTo(server);
    server.pushRoom(
      state: [
        event('m.room.create', {}, stateKey: ''),
        member(userId),
        member(bob),
      ],
      timeline: threads.events.skip(_count + 1).toList(),
      gapFrom: 'm40',
    );
    await until(account.chatUpdates, () => account.chats, (c) => c.isNotEmpty);
    final timeline = await account.openTimeline(roomId);

    var longest = Duration.zero;
    final beat = Stopwatch()..start();
    final pulse = Timer.periodic(const Duration(milliseconds: 1), (_) {
      if (beat.elapsed > longest) longest = beat.elapsed;
      beat.reset();
    });
    addTearDown(pulse.cancel);
    Future<void> measure(String name, Future<void> Function() what) async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      longest = Duration.zero;
      final watch = Stopwatch()..start();
      await what();
      await Future<void>.delayed(const Duration(milliseconds: 5));
      // ignore: avoid_print, that is what it is for
      print(
        '$name: ${watch.elapsedMilliseconds} ms, '
        'held up for at most ${longest.inMilliseconds} ms',
      );
    }

    Future<void> arrive(String name) => measure(name, () async {
      for (var i = 0; i < 20; i++) {
        server.pushRoom(timeline: [text('$name $i', sender: bob)]);
        await timeline.message('$name $i');
      }
    });

    await arrive('20 without it');
    await measure('first page of all', () => timeline.loadThread(id));
    while (timeline.state.threads[id]!.reach == ThreadReach.more) {
      await measure(
        'from ${timeline.state.threads[id]!.messages.length}',
        () => timeline.loadThread(id, further: true),
      );
    }
    expect(timeline.state.threads[id]!.messages, hasLength(_count));
    await arrive('20 with it');
    timeline.closeThread(id);
  });
}
