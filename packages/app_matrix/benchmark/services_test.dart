// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 9))
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import '../test/support/bridged_world.dart';
import '../test/support/fake_server.dart';
import '../test/support/storage.dart';

/// How long the one question about bridges takes on a new device with 1,000
/// chats of two of them: until there is a reason to look, until it is known who
/// they are, and from the yes until all chats look right. Not a part of the
/// checks, because times mean nothing while something else is running:
///
///     flutter test --no-pub benchmark/services_test.dart
const _rooms = 1000;
const _turns = 6;

void main() {
  setUpAll(loadLibrary);

  test('$_rooms chats and one question', () async {
    for (var turn = 0; turn < _turns; turn++) {
      final server = FakeServer();
      server.overrides['/profile/'] = (_) => (200, <String, Object?>{});
      server.overrides['/register/available'] = (_) =>
          (403, {'errcode': 'M_FORBIDDEN'});
      const other = '@signalbot:example.test';
      final world = BridgedWorld(server);
      final storage = await Storage.temporary();
      final account = await storage.openAccount(
        httpClient: server,
        loadProfiles: loadBook,
      );
      String id(int i) => '!$i:example.test';
      server.push({
        'rooms': {
          'join': {
            for (var i = 0; i < _rooms; i++)
              id(i): i.isEven
                  ? world.room(id(i), timeline: [text('Hi', sender: lena)])
                  : world.room(
                      id(i),
                      others: [other, '@signal_1:example.test'],
                      creator: other,
                      marks: [markBy(other, names: other, protocol: 'signal')],
                    ),
          },
        },
      });
      await account.signInTo(server);
      await until(
        account.chatUpdates,
        () => account.chats,
        (chats) => chats.length == _rooms,
      );
      final watch = Stopwatch()..start();
      final services = account.services;
      await until(
        services.changes,
        () => services.now,
        (now) => now.unanswered.length == 2,
      );
      final known = watch.elapsedMilliseconds;
      await services.look();
      final looked = watch.elapsedMilliseconds;
      // The first sync has to be over.
      await Future<void>.delayed(const Duration(seconds: 1));

      final blocks = <int>[];
      watch.reset();
      var last = 0;
      final timer = Timer.periodic(const Duration(milliseconds: 1), (_) {
        final now = watch.elapsedMicroseconds;
        blocks.add(now - last);
        last = now;
      });
      for (final one in [...services.now.found!]) {
        expect(await services.show(one), isNull);
      }
      final said = watch.elapsedMilliseconds;
      await until(
        account.chatUpdates,
        () => account.chats,
        (chats) => chats.every((chat) => chat.isDirect),
      );
      final done = watch.elapsedMilliseconds;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      timer.cancel();
      blocks.sort((a, b) => b - a);
      // The result of the measurement.
      // ignore: avoid_print
      print(
        'a reason after $known ms, known after $looked ms; both yes $said ms, '
        'all right after $done ms, longest blocks '
        '${blocks.take(5).map((b) => b ~/ 1000).join(', ')} ms',
      );
      await account.close();
      storage.delete();
    }
  });
}
