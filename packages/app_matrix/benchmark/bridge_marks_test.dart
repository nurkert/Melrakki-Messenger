// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 9))
library;

import 'dart:async';
import 'dart:math';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_matrix/src/bridge_marks.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/matrix.dart';

import '../test/support/fake_server.dart';
import '../test/support/storage.dart';

/// Compares two ways to know the marks of bridges in 1,000 rooms after a start:
/// asked from the database when somebody needs them, as the app does, or kept
/// in memory by the SDK as important state. Not a part of the checks, because
/// times mean nothing while something else is running:
///
///     flutter test --no-pub benchmark/bridge_marks_test.dart
///
/// Tests run as JIT code, which is slower than the app. The two ways take turns,
/// so that both meet the same warm code.
const _rooms = 1000;
const _turns = 15;

/// Each room has what mautrix writes, both marks with a link to a picture and
/// the name of the chat, and ten other states.
Map<String, Object?> _sync() {
  Map<String, Object?> mark(String type, int i) => event(
    type,
    {
      'bridgebot': '@whatsappbot:example.test',
      'creator': '@whatsappbot:example.test',
      'protocol': {
        'id': 'whatsapp',
        'displayname': 'WhatsApp',
        'avatar_url': 'mxc://example.test/${'a' * 32}',
        'external_url': 'https://www.whatsapp.com/',
      },
      'channel': {
        'id': '4917600000$i@s.whatsapp.net',
        'displayname': 'Somebody $i',
        'avatar_url': 'mxc://example.test/${'b' * 32}',
        'fi.mau.receiver': 'receiver-$i',
      },
      'com.beeper.room_type': 'dm',
      'com.beeper.room_type.v2': 'dm',
    },
    sender: '@whatsappbot:example.test',
    stateKey: 'example.test/whatsapp',
  );
  return {
    'next_batch': 'a',
    'rooms': {
      'join': {
        for (var i = 0; i < _rooms; i++)
          '!room$i:example.test': {
            'summary': {
              'm.joined_member_count': 3,
              'm.heroes': [
                '@whatsappbot:example.test',
                '@whatsapp_$i:example.test',
              ],
            },
            'state': {
              'events': [
                event('m.room.create', {}, stateKey: ''),
                event('m.room.name', {'name': 'Room $i'}, stateKey: ''),
                member(userId),
                member('@whatsappbot:example.test'),
                member('@whatsapp_$i:example.test'),
                mark('m.bridge', i),
                mark('uk.half-shot.bridge', i),
                for (var j = 0; j < 10; j++)
                  event('org.example.state$j', {
                    'text': 'x' * 200,
                  }, stateKey: ''),
              ],
            },
            'timeline': {
              'events': [text('A message in room $i')],
              'limited': true,
              'prev_batch': 'b',
            },
          },
      },
    },
  };
}

/// How long [work] takes, and the longest time in which nothing else could run
/// in this isolate.
Future<(double, double)> _time(Future<void> Function() work) async {
  final watch = Stopwatch()..start();
  var last = 0;
  var longest = 0;
  void tick() {
    final now = watch.elapsedMicroseconds;
    longest = max(longest, now - last);
    last = now;
  }

  final timer = Timer.periodic(const Duration(milliseconds: 1), (_) => tick());
  await work();
  tick();
  timer.cancel();
  return (watch.elapsedMicroseconds / 1000, longest / 1000);
}

void _report(String name, List<(double, double)> times) {
  String of(Iterable<double> values) {
    final all = values.toList()..sort();
    String ms(double value) => value.toStringAsFixed(1);
    return '${ms(all[all.length ~/ 2])} [${ms(all.first)} .. ${ms(all.last)}]';
  }

  // The result of the benchmark.
  // ignore: avoid_print
  print(
    '$name: ${of(times.map((t) => t.$1))} ms, '
    'longest block ${of(times.map((t) => t.$2))} ms (${times.length})',
  );
}

void main() {
  setUpAll(loadLibrary);

  test('marks in $_rooms rooms', () async {
    final answer = _sync();
    final syncs = <bool, List<(double, double)>>{true: [], false: []};
    final starts = <bool, List<(double, double)>>{true: [], false: []};
    final reads = <(double, double)>[];
    Client client(MatrixSdkDatabase database, {required bool isImportant}) =>
        Client(
          'account',
          database: database,
          importantStateEvents: isImportant ? {...BridgeMark.types} : {},
        );
    for (var turn = 0; turn <= _turns; turn++) {
      for (final isImportant in turn.isEven ? [true, false] : [false, true]) {
        final storage = await Storage.temporary();
        final db = await storage.open('matrix');
        final first = client(
          await MatrixSdkDatabase.init('account', database: db),
          isImportant: isImportant,
        );
        // As it comes out of the helper isolate that has decoded it.
        final update = SyncUpdate.fromJson(answer);
        final sync = await _time(
          () => first.database.transaction(() => first.handleSync(update)),
        );
        // Another object, without what the first one still has in memory.
        final second = await MatrixSdkDatabase.init('account', database: db);
        final other = client(second, isImportant: isImportant);
        final start = await _time(() async {
          final rooms = await second.getRoomList(other);
          expect(rooms, hasLength(_rooms));
        });
        if (turn > 0) {
          syncs[isImportant]!.add(sync);
          starts[isImportant]!.add(start);
        }
        if (!isImportant) {
          final marks = BridgeMarks(() => db);
          final read = await _time(() async {
            expect(await marks.read(), hasLength(_rooms));
          });
          if (turn > 0) reads.add(read);
        }
        await db.close();
        storage.delete();
      }
    }
    for (final isImportant in [false, true]) {
      final name = isImportant ? 'important state' : 'from the database';
      _report('$name, storing the first sync', syncs[isImportant]!);
      _report('$name, reading the rooms at start', starts[isImportant]!);
    }
    _report('asking the database for all marks', reads);
  });
}
