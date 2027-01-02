// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Measures the search in a mailbox of 100,000 invented mails. Not a part of the
// checks, because times mean nothing while something else is running:
//     dart test benchmark/search_test.dart
// `MAILS=20000` takes fewer of them. It needs about 4 GB of free disk.
@Timeout(Duration(hours: 1))
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../test/support/invented.dart';
import '../test/support/mail_storage.dart';
import '../test/support/search_world.dart';

final _count = int.parse(Platform.environment['MAILS'] ?? '100000');

void _say(String line) => stdout.writeln(line);
String _ms(num micros) => '${(micros / 1000).toStringAsFixed(1)} ms';

/// How long nothing else could run on this isolate, which is that of the
/// screen in the app. It keeps only a few numbers, so that it does not stop the
/// isolate itself.
final class _Gaps {
  final _watch = Stopwatch()..start();
  final _long = <int>[];
  var _runs = true;

  Future<void> run() async {
    while (_runs) {
      final before = _watch.elapsedMicroseconds;
      await Future<void>.delayed(const Duration(microseconds: 200));
      final took = _watch.elapsedMicroseconds - before;
      if (took > 4000) _long.add(took);
    }
  }

  String end() {
    _runs = false;
    _long.sort();
    return _long.isEmpty
        ? 'the isolate of the screen was never busy for 4 ms'
        : 'the isolate of the screen was busy for over 4 ms ${_long.length} '
              'times, at most ${_ms(_long.last)}, half of them over '
              '${_ms(_long[_long.length ~/ 2])}';
  }
}

Future<T> _watched<T>(String name, Future<T> Function() work) async {
  final gaps = _Gaps();
  unawaited(gaps.run());
  final watch = Stopwatch()..start();
  final result = await work();
  final took = watch.elapsedMicroseconds;
  _say('$name: ${_ms(took)}; ${gaps.end()}');
  return result;
}

void main() {
  test('$_count mails', () async {
    final random = Random(20270102);
    // As in a language: few words are in nearly every mail, most are rare.
    final words = [
      for (var i = 0; i < 40000; i++)
        String.fromCharCodes([
          for (var n = 3 + random.nextInt(9); n > 0; n--)
            97 + random.nextInt(26),
        ]),
    ];
    String some(int count) => [
      for (var n = count; n > 0; n--)
        words[(pow(random.nextDouble(), 4) * words.length).floor()],
    ].join(' ');

    final storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    final world = await SearchWorld.begin(storage);
    addTearDown(() => world.desk.close());
    await world.close();
    final store = await storage.openStore();
    final id = (await store.accounts()).single.id;
    final box = await store.box(id);
    final inbox = (await box.folders()).firstWhere((f) => f.path == 'INBOX').id;
    final filling = Stopwatch()..start();
    for (var last = _count; last > 0; last -= 500) {
      await box.applyNews(
        FolderNews(
          folderId: inbox,
          uidValidity: 1,
          arrived: [
            for (var i = last; i > last - 500; i--)
              ArrivedMail(
                i,
                MailFlags.seen,
                inventedMail(
                  i,
                  subject: some(6),
                  sender: 'user${i % 700}@example.net',
                  messageId: '<$i.invented@example.net>',
                  size: 30000 + i % 5000,
                  filler: 50,
                ),
              ),
          ],
        ),
      );
    }
    _say('storing: ${filling.elapsedMicroseconds ~/ _count} us for each mail');
    // About 1,300 letters on average, and some ten times as long.
    for (var at = 1; at <= _count; at += 1000) {
      await box.words.keepOlder({
        for (var i = at; i < at + 1000 && i <= _count; i++)
          i: some(i % 20 == 0 ? 1200 : 60 + random.nextInt(180)),
      });
    }
    await store.close();
    await storage.closeAll();
    int size(String name) =>
        File('${storage.directory.path}/$name.db').lengthSync();
    _say('the file of the mails: ${size('mail_1') ~/ 1000000} MB');

    await world.open();
    Future<void> ready() async {
      while (world.search.status.readiness != SearchReadiness.ready) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    }

    final first = Stopwatch()..start();
    await world.search.statuses.first;
    while (await world.box().words.countDue() > _count - 2000) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    _say('the newest 2,000 can be found after ${first.elapsedMilliseconds} ms');
    final queries = [
      for (final (name, word) in [
        ('a word of nearly every mail', words[3]),
        ('a word of some', words[2000]),
        ('a rare one', words[39000]),
        ('a beginning', words[500].substring(0, 3)),
        ('two letters', words[1].substring(0, 2)),
        ('three words', '${words[40]} ${words[90]} ${words[400]}'),
        ('nothing', 'qqqqzzzz'),
      ])
        (name, SearchQuery(word)),
    ];
    Future<void> ask(String when) => _watched('searches $when', () async {
      for (final (name, query) in queries) {
        final all = <int>[];
        var hits = 0;
        for (var i = 0; i < 20; i++) {
          final watch = Stopwatch()..start();
          hits = (await world.search.find(query)).hits.length;
          all.add(watch.elapsedMicroseconds);
        }
        all.sort();
        _say(
          '  $name, $hits hits: median ${_ms(all[10])}, slowest of 20 '
          '${_ms(all.last)}',
        );
      }
    });

    await ask('while the index is made');
    await _watched('making the rest of the index', ready);
    _say('it took ${first.elapsed.inSeconds} s in all');
    _say('the index: ${size('mail_1_search') ~/ 1000000} MB');
    await ask('in all');

    await world.desk.readNow();
    final talk = world.desk.talks.first.id;
    await _watched('in one conversation', () async {
      for (final (name, query) in queries) {
        final watch = Stopwatch()..start();
        final found = await world.search.findIn(talk, query);
        _say(
          '  $name, ${found.mails.length} hits: ${_ms(watch.elapsedMicroseconds)}',
        );
      }
    });
    await _watched('50 new mails until they can be found', () async {
      await world.box().arrive(inbox, {
        for (var i = 1; i <= 50; i++)
          _count + i: inventedMail(_count + i, subject: 'zzfresh $i'),
      });
      while ((await world.search.find(
            SearchQuery('zzfresh'),
            limit: 99,
          )).hits.length <
          50) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    for (final name in ['mail_1', 'mail_1_search']) {
      await _watched(
        'writing $name anew',
        () => storage.opened[name]!.execute('VACUUM'),
      );
    }
  });
}
