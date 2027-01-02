// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Measures the search in a mailbox of 100,000 invented mails. Not a part of the
// checks, because times mean nothing while something else is running. It has
// parts, so that only what is measured needs a computer of its own, and they
// share a folder:
//     export MAILS=100000 FOLDER=/some/empty/folder
//     PART=fill dart test benchmark/search_test.dart     stores the mails
//     PART=begin dart test benchmark/search_test.dart    measured: 30 s of making
//                                                        the index, with searches
//     PART=finish dart test benchmark/search_test.dart   makes the rest
//     PART=search dart test benchmark/search_test.dart   measured: searches
//     PART=rewrite dart test benchmark/search_test.dart  measured: both files
//                                                        written anew
// As the app runs it: dart build cli -t benchmark/search_test.dart -o <folder>.
// It needs about 2 GB of free disk.
@Timeout(Duration(hours: 1))
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/search/word_feed.dart' show WordTimes;
import 'package:app_vault/testing.dart' show testKey;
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

/// As in a language: few words are in nearly every mail, most are rare.
final class _Language {
  final _random = Random(20270102);
  late final words = [
    for (var i = 0; i < 40000; i++)
      String.fromCharCodes([
        for (var n = 3 + _random.nextInt(9); n > 0; n--)
          97 + _random.nextInt(26),
      ]),
  ];

  String some(int count) => [
    for (var n = count; n > 0; n--)
      words[(pow(_random.nextDouble(), 4) * words.length).floor()],
  ].join(' ');
}

Future<void> _fill(MailStorage storage, _Language language) async {
  final store = await storage.openStore();
  final id = (await store.addAccount(inventedAccount())).id;
  final box = await store.box(id);
  final inbox = await box.folder('INBOX', role: FolderRole.inbox);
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
                subject: language.some(6),
                // Everybody at a house of their own, so that nobody is joined.
                sender: 'user@house${i % 700}.example',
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
        i: language.some(i % 20 == 0 ? 1200 : 60 + i % 180),
    });
  }
  // Nobody looks at the senders of all of them meanwhile.
  await storage.opened['mail_1']!.execute('UPDATE mails SET check_due = NULL');
  await store.close();
}

void main() {
  test('$_count mails', () async {
    final part = Platform.environment['PART'] ?? 'fill';
    final folder = Directory(Platform.environment['FOLDER']!);
    final keyFile = File('${folder.path}/key');
    if (part == 'fill') {
      keyFile.writeAsBytesSync((await testKey()).extractBytes());
    }
    final storage = MailStorage(
      folder,
      await testKey(keyFile.readAsBytesSync()),
    );
    addTearDown(storage.closeAll);
    final language = _Language();
    if (part == 'fill') return _fill(storage, language);

    int size(String name) =>
        File('${folder.path}/$name.db').lengthSync() ~/ 1000000;
    if (part == 'rewrite') {
      final store = await storage.openStore();
      addTearDown(store.close);
      await store.box((await store.accounts()).single.id);
      await storage.open('mail_1_search');
      for (final name in ['mail_1', 'mail_1_search']) {
        final before = ProcessInfo.currentRss;
        await _watched(
          'writing $name with ${size(name)} MB anew',
          () => storage.opened[name]!.execute('VACUUM'),
        );
        _say('memory: ${(ProcessInfo.maxRss - before) ~/ 1000000} MB more');
      }
      return;
    }

    // Nobody is there to say that the app is not used, so nothing is written
    // anew.
    final world = SearchWorld(storage, const WordTimes());
    final opening = Stopwatch()..start();
    await world.open();
    addTearDown(() => world.desk.close());
    _say('opening took ${opening.elapsedMilliseconds} ms');
    final words = language.words;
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
    Future<void> ask() async {
      for (final (name, query) in queries) {
        final all = <int>[];
        var hits = 0;
        for (var i = 0; i < 10; i++) {
          final watch = Stopwatch()..start();
          hits = (await world.search.find(query)).hits.length;
          all.add(watch.elapsedMicroseconds);
        }
        all.sort();
        _say(
          '  $name, $hits hits: median ${_ms(all[5])}, slowest of 10 '
          '${_ms(all.last)}',
        );
      }
    }

    final box = world.box();
    switch (part) {
      case 'begin':
        while (await box.words.countDue() > _count - 2000) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        _say('2,000 mails after ${opening.elapsedMilliseconds} ms');
        await _watched('searches while the index is made', ask);
        final before = await box.words.countDue();
        final watch = Stopwatch()..start();
        await _watched(
          'only making the index',
          () => Future<void>.delayed(const Duration(seconds: 30)),
        );
        final done = before - await box.words.countDue();
        _say('${done * 1000 ~/ watch.elapsedMilliseconds} mails in a second');
      case 'finish':
        final watch = Stopwatch()..start();
        while (await box.words.countDue() > 0) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
        _say('the rest took ${watch.elapsed.inSeconds} s');
      case 'search':
        _say('mails ${size('mail_1')} MB, index ${size('mail_1_search')} MB');
        await ask();
        await _watched('searches', ask);
        await world.desk.readNow();
        final talk = world.desk.talks.first.id;
        await _watched('in one conversation', () async {
          for (final (name, query) in queries) {
            final watch = Stopwatch()..start();
            final found = await world.search.findIn(talk, query);
            _say(
              '  $name, ${found.mails.length} hits: '
              '${_ms(watch.elapsedMicroseconds)}',
            );
          }
        });
        await _watched('50 new mails until they can be found', () async {
          final inbox = (await box.folders()).single.id;
          final uid = _count + Random().nextInt(1 << 20);
          final word = 'zz$uid';
          await box.arrive(inbox, {
            for (var i = 1; i <= 50; i++)
              uid + i: inventedMail(uid + i, subject: '$word $i'),
          });
          while ((await world.search.find(
                SearchQuery(word),
                limit: 99,
              )).hits.length <
              50) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
        });
    }
  }, timeout: const Timeout(Duration(hours: 1)));
}
