// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 9))
library;

import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

import '../test/support/bridged_world.dart';
import '../test/support/fake_server.dart';
import '../test/support/storage.dart';

/// How long an account with 1,000 rooms of a confirmed bridge takes to open,
/// until the list looks right, beside the same account without the profiles of
/// bridges. Then the first look after the confirmation, with its one question, on
/// a new device each time.
/// Not a part of the checks, because times mean nothing while something else is
/// running:
///
///     flutter test --no-pub benchmark/bridged_start_test.dart
const _rooms = 1000;
const _turns = 15;
const _looks = 6;

typedef _Look = ({int took, List<int> blocks});

void main() {
  setUpAll(loadLibrary);

  String id(int i) => '!$i:example.test';
  bool isRight(List<Chat> chats) =>
      chats.length == _rooms && chats.every((chat) => chat.isDirect);

  /// Signs in, and ends when all chats look right.
  Future<(FakeServer, BridgedWorld, Storage, MatrixAccount, _Look)>
  begin() async {
    final server = FakeServer();
    server.overrides['/profile/'] = (_) => (200, <String, Object?>{});
    final world = BridgedWorld(server);
    final storage = await Storage.temporary();
    final account = await storage.openAccount(
      httpClient: server,
      loadProfiles: loadBook,
    );
    server.push({
      'rooms': {
        'join': {
          for (var i = 0; i < _rooms; i++)
            id(i): world.room(id(i), timeline: [text('Hi', sender: lena)]),
        },
      },
    });
    await account.signInTo(server);
    await until(
      account.chatUpdates,
      () => account.chats,
      (chats) => chats.length == _rooms,
    );
    // The first sync has to be over.
    await Future<void>.delayed(const Duration(seconds: 1));

    final blocks = <int>[];
    var last = 0;
    final watch = Stopwatch()..start();
    void tick() {
      final now = watch.elapsedMicroseconds;
      blocks.add(now - last);
      last = now;
    }

    final timer = Timer.periodic(
      const Duration(milliseconds: 1),
      (_) => tick(),
    );
    await account.confirm();
    await until(account.chatUpdates, () => account.chats, isRight);
    // What comes after the look counts as well.
    final took = watch.elapsedMilliseconds;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    tick();
    timer.cancel();
    expect(world.questions, hasLength(1));
    return (
      server,
      world,
      storage,
      account,
      (took: took, blocks: blocks..sort((a, b) => b - a)),
    );
  }

  test('$_rooms rooms of a bridge', () async {
    final looks = <_Look>[];
    for (var i = 1; i < _looks; i++) {
      final (_, _, storage, account, look) = await begin();
      looks.add(look);
      await account.close();
      storage.delete();
    }
    var (server, world, storage, account, look) = await begin();
    looks.add(look);
    for (final (:took, :blocks) in looks) {
      _say(
        'first look: $took ms, longest blocks '
        '${blocks.take(5).map((b) => b ~/ 1000).join(', ')} ms',
      );
    }
    await account.close();

    server.isOnline = false;
    final times = <bool, List<double>>{true: [], false: []};
    for (var turn = 0; turn <= _turns; turn++) {
      for (final knows in turn.isEven ? [true, false] : [false, true]) {
        final watch = Stopwatch()..start();
        account = await storage.openAccount(
          httpClient: server,
          loadProfiles: knows ? loadBook : null,
        );
        final took = watch.elapsedMicroseconds / 1000;
        expect(isRight(account.chats), knows);
        if (turn > 0) times[knows]!.add(took);
        await account.close();
      }
    }
    for (final MapEntry(key: knows, value: all) in times.entries) {
      all.sort();
      _say(
        '${knows ? 'with' : 'without'} bridges, opening: '
        '${all[all.length ~/ 2].toStringAsFixed(0)} ms '
        '[${all.first.toStringAsFixed(0)} .. ${all.last.toStringAsFixed(0)}]',
      );
    }
    expect(world.questions, hasLength(1));
    storage.delete();
  });
}

// The result of the benchmark.
// ignore: avoid_print
void _say(String line) => print(line);
