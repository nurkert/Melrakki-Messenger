// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Looks through the bytes of all files for the words of what was deleted. The
// files have no encryption here, but else they are those of the app.
@Timeout(Duration(minutes: 10))
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_core/stored.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/search/word_feed.dart' show WordTimes;
import 'package:test/test.dart';

import '../support/mail_storage.dart';
import '../support/search_world.dart';

/// Another one goes through other mails: `SEED=7 dart test test/search`.
final _seed = int.parse(Platform.environment['SEED'] ?? '20270102');

/// Words of letters in no order, which stand nowhere else. The index leaves out
/// what a word has in common with the one before it, so only the last
/// [_length] letters are looked for.
const _length = 8;

final class _Marks {
  final _random = Random(_seed);
  final _mails = <int, List<String>>{};

  /// For the subject, the sender, the text and a file of the mail [name].
  List<String> of(int name) => _mails[name] ??= [
    for (var i = 0; i < 4; i++)
      String.fromCharCodes([
        for (var j = 0; j < _length + 4; j++) 97 + _random.nextInt(26),
      ]),
  ];

  /// Which of [names] have left something in a file of [folder], and where.
  Set<String> leftOf(Directory folder, Iterable<int> names) {
    int keyOf(List<int> letters) =>
        letters.fold(0, (key, letter) => key << 8 | letter);
    final wanted = {
      for (final name in names)
        for (final (part, word) in of(name).indexed)
          keyOf(ascii.encode(word.substring(word.length - _length))):
              'part $part of $name',
    };
    final left = <String>{};
    for (final file in folder.listSync().whereType<File>()) {
      var key = 0;
      for (final byte in file.readAsBytesSync()) {
        // Large and small letters are the same.
        key = key << 8 | (byte >= 65 && byte <= 90 ? byte + 32 : byte);
        if (wanted[key] case final found?) {
          left.add('${file.uri.pathSegments.last}: $found');
        }
      }
    }
    return left;
  }
}

const _atOnce = WordTimes(
  quiet: Duration.zero,
  often: Duration.zero,
  look: Duration(milliseconds: 20),
);

void main() {
  late _Marks marks;
  late Random random;
  setUp(() {
    marks = _Marks();
    random = Random(_seed);
  });

  /// Mails with the names from [first] on, by their numbers in the store.
  Future<Map<int, int>> fill(
    SearchWorld world,
    int count, {
    int first = 0,
    int account = 0,
  }) async {
    final ordinary = [
      for (var i = 0; i < 400; i++) 'word${random.nextInt(999)}',
    ];
    String some(int most) => [
      for (var n = random.nextInt(most); n > 0; n--)
        ordinary[random.nextInt(ordinary.length)],
    ].join(' ');
    final mails = {
      for (var name = first; name < first + count; name++)
        name: await world.mail(
          '${some(3)} ${marks.of(name)[0]}',
          account: account,
          from: '${marks.of(name)[1]} <p$name@example.net>',
          isRead: false,
        ),
    };
    // Their texts are read in any order, so rows move from page to page.
    for (final name in [...mails.keys]..shuffle(random)) {
      // Some are short, and some are longer than a page of the file.
      final words =
          '${some(200)} ${marks.of(name)[2]} ${some(name % 7 == 0 ? 1500 : 9)}';
      await world
          .box(account)
          .saveContent(
            mails[name]!,
            preview: words,
            words: words,
            parts: [
              MailPart(
                path: '2',
                type: 'application/pdf',
                name: '${marks.of(name)[3]}.pdf',
                size: 9,
              ),
            ],
          );
    }
    return mails;
  }

  Future<SearchWorld> begin(
    MailStorage storage, {
    List<String> people = const ['anna'],
    WordTimes times = _atOnce,
  }) async {
    addTearDown(storage.dispose);
    final world = await SearchWorld.begin(
      storage,
      people: people,
      times: times,
    );
    addTearDown(() => world.desk.close());
    return world;
  }

  test('the words of a deleted mail are in no file', () async {
    final world = await begin(await MailStorage.temporary(isPlain: true));
    final folder = world.storage.directory;
    final mails = await fill(world, 300);
    await world.ready();
    final names = [...mails.keys]..shuffle(random);
    for (final name in names.take(20)) {
      final left = marks.leftOf(folder, [name]).join();
      for (var part = 0; part < 4; part++) {
        expect(left, contains('part $part'), reason: 'this can find it');
      }
    }
    for (final (from, to) in [(0, 1), (1, 20), (20, 150)]) {
      final some = names.sublist(from, to);
      await world.delete({for (final name in some) mails[name]!});
      await world.ready();
      await world.tidy();
      expect(marks.leftOf(folder, some), isEmpty, reason: '$from to $to');
    }
    for (final name in names.sublist(150, 170)) {
      for (final word in marks.of(name)) {
        expect(await world.hits(word), hasLength(1));
      }
    }
  });

  test('nor if the app ends at any moment in between', () async {
    // A copy of the folder is what a kill at that moment leaves.
    final ends = <MailStorage>[];
    var countdown = -1;
    final first = await MailStorage.temporary(isPlain: true);
    late final MailStorage storage;
    storage = MailStorage(
      first.directory,
      first.key,
      isPlain: true,
      point: () async {
        if (countdown-- != 0) return;
        ends.add(storage.snapshot());
        countdown = random.nextInt(40);
      },
    );
    final world = await begin(storage);
    final mails = await fill(world, 120);
    await world.ready();
    final gone = [for (var name = 0; name < 120; name += 3) name];
    countdown = 0;
    await world.delete({for (final name in gone) mails[name]!});
    await world.ready();
    await world.tidy();
    countdown = -1;
    expect(ends.length, greaterThan(5));
    for (final end in ends) {
      addTearDown(end.dispose);
      final later = SearchWorld(end, _atOnce);
      await later.open();
      // As the next look at the server does, if it had not come to that.
      await later.delete({for (final name in gone) mails[name]!});
      await later.ready();
      await later.tidy();
      expect(marks.leftOf(end.directory, gone), isEmpty);
      expect(await later.hits(marks.of(1)[2]), hasLength(1));
      await later.close();
      expect(marks.leftOf(end.directory, gone), isEmpty);
    }
  });

  test('of a removed account no word is left, and all of the other', () async {
    final world = await begin(
      await MailStorage.temporary(isPlain: true),
      people: ['anna', 'ben'],
    );
    final folder = world.storage.directory;
    await fill(world, 60);
    await fill(world, 60, first: 100, account: 1);
    final mine = [for (var name = 0; name < 60; name++) name];
    expect(marks.leftOf(folder, mine), isNotEmpty);
    // Its index can still be in the making.
    await world.desk.removeAccount(world.desk.accounts.first.id);
    expect(marks.leftOf(folder, mine), isEmpty);
    expect(
      world.storage.fileNames.where((name) => name.startsWith('mail_1')),
      isEmpty,
    );
    await world.ready();
    for (final name in [100, 130, 159]) {
      expect(await world.hits(marks.of(name)[2]), hasLength(1));
    }
    expect(await world.hits(marks.of(3)[2]), isEmpty);
  });

  test('nor if the app ends while the account is removed', () async {
    final storage = await MailStorage.temporary(isPlain: true);
    final world = await begin(storage, people: ['anna', 'ben']);
    await fill(world, 40);
    await world.ready();
    // Nobody gets to the files any more.
    storage.failure = Exception('ended');
    await expectLater(
      world.desk.removeAccount(world.desk.accounts.first.id),
      throwsA(anything),
    );
    final end = storage.snapshot();
    storage.failure = null;
    addTearDown(end.dispose);
    final all = [for (var name = 0; name < 40; name++) name];
    expect(marks.leftOf(end.directory, all), isNotEmpty);
    final later = SearchWorld(end, _atOnce);
    await later.open();
    expect(later.desk.accounts, hasLength(1));
    expect(marks.leftOf(end.directory, all), isEmpty);
    await later.close();
  });

  /// A mail is deleted, and the index knows it.
  Future<SearchWorld> deleted(WordTimes times, {bool isQuiet = true}) async {
    final world = await begin(
      await MailStorage.temporary(isPlain: true),
      times: times,
    );
    world.isQuiet = isQuiet;
    final mails = await fill(world, 20);
    await world.ready();
    await world.delete({mails[0]!});
    await world.ready();
    return world;
  }

  /// For as long as it would be done many times over, it is not.
  Future<void> waits(SearchWorld world) async {
    for (var i = 0; i < 20; i++) {
      for (final name in ['mail_1', 'mail_1_search']) {
        expect(await isUntidy(world.storage.opened[name]!), isTrue);
      }
      await Future<void>.delayed(const Duration(milliseconds: 15));
    }
  }

  const soon = Duration(milliseconds: 10);

  test('the files are written anew only while nobody uses the app', () async {
    final world = await deleted(
      const WordTimes(quiet: Duration.zero, look: soon),
      isQuiet: false,
    );
    await waits(world);
    world.isQuiet = true;
    await world.tidy();
  });

  test('not before a minute without anything new', () async {
    final world = await deleted(const WordTimes(look: soon));
    await waits(world);
    world.ahead = const Duration(seconds: 61);
    await world.tidy();
  });

  test('a large file once a day, the first time at once', () async {
    final world = await deleted(
      const WordTimes(quiet: Duration.zero, small: 1, look: soon),
    );
    await world.tidy();
    await world.delete({2});
    await world.ready();
    await waits(world);
    world.ahead = const Duration(days: 1, minutes: 1);
    await world.tidy();
  });

  test('not without room on the disk, and never a huge one', () async {
    final world = await deleted(
      const WordTimes(quiet: Duration.zero, look: soon),
      isQuiet: false,
    );
    for (final free in [null, 200 << 20]) {
      world.storage.free = free;
      world.isQuiet = true;
      await waits(world);
      world.isQuiet = false;
    }
    final huge = await deleted(
      const WordTimes(quiet: Duration.zero, look: soon, most: 1),
    );
    await waits(huge);
  });
}
