// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Hands that do whatever comes to their mind, and a model so simple that it can
// be believed. After each step the list, the open conversation and the folders
// of the server say the same as the model.
//   sh tool/with_mail_server.sh sh -c 'cd app && flutter test test/mail_hands'
//     SEED=17 STEPS=300 ... flutter test test/mail_hands/random_test.dart
library;

import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/mail_hands.dart';

/// A mail as everybody should see it.
final class _Mail {
  _Mail(
    this.person,
    this.subject,
    this.words, {
    this.isOwn = false,
    required this.folder,
    this.isHere = true,
  }) : isSeen = isOwn;

  final String person, subject, words;
  final bool isOwn;
  String folder;
  bool isSeen;

  /// Whether the app can know it: what comes while it has no connection is only
  /// on the server.
  bool isHere;

  bool get isShown => isHere && folder != 'Trash';
  String get line => '$subject: $words';
}

/// People who are one conversation, at first each for himself.
final class _Talk {
  _Talk(this.people);

  final Set<String> people;

  @override
  String toString() => people.join('+');
}

final class _World {
  _World(this.seed, this.hands)
    : random = Random(seed),
      addresses = {
        for (final name in _names) name: someone(name.toLowerCase()),
      };

  static const _names = ['Ada', 'Ben', 'Lea', 'Mira', 'Omar', 'Zoe'];

  final int seed;
  final MailHands hands;
  final Random random;
  final Map<String, String> addresses;
  late final Line incoming, outgoing;
  final log = <String>[];

  /// The oldest first.
  final mails = <_Mail>[];
  final talks = [
    for (final name in _names) _Talk({name}),
  ];
  final kept = {for (final place in KeptPlace.values) place: <_Talk>[]};
  _Talk? open;

  /// The user has marked something as unread in the open one and looks at it.
  var staysUnread = false;
  var isOnline = true;
  var _count = 0;

  bool chance(int percent) => random.nextInt(100) < percent;
  T one<T>(Iterable<T> of) => of.elementAt(random.nextInt(of.length));

  // The model

  _Talk talkOf(_Mail mail) =>
      talks.firstWhere((talk) => talk.people.contains(mail.person));

  List<_Mail> shownIn(_Talk talk) => [
    for (final mail in mails)
      if (mail.isShown && talkOf(mail) == talk) mail,
  ];

  /// The conversations as the list has to show them.
  List<_Talk> get rows {
    final all = [
      for (final talk in talks)
        if (shownIn(talk).isNotEmpty) talk,
    ];
    int newest(_Talk talk) => mails.indexOf(shownIn(talk).last);
    bool isKept(_Talk talk) => kept.values.any((some) => some.contains(talk));
    return [
      ...kept[KeptPlace.top]!.where(all.contains),
      ...all.where((talk) => !isKept(talk)).toList()
        ..sort((a, b) => newest(b) - newest(a)),
      ...kept[KeptPlace.end]!.where(all.contains),
    ];
  }

  int unreadIn(_Talk talk) =>
      shownIn(talk).where((mail) => !mail.isSeen).length;

  KeptPlace? placeOf(_Talk talk) => [
    for (final place in KeptPlace.values)
      if (kept[place]!.contains(talk)) place,
  ].firstOrNull;

  /// Whoever looks at a conversation has read it.
  void _look() {
    final talk = open;
    if (talk == null || staysUnread) return;
    for (final mail in shownIn(talk)) {
      mail.isSeen = true;
    }
  }

  // The same on the screen and on the server

  List<String> get _expected => [
    for (final talk in rows)
      '${placeOf(talk)?.name ?? 'list'} '
          '${_line(shownIn(talk).last.line)} ${unreadIn(talk)}',
  ];

  /// Without a connection the words of a mail can be missing.
  String _line(String line) => isOnline ? line : line.split(': M').first;

  /// What stands at the top and at the end shows no words, but says them.
  List<String> get _shown => [
    for (final row in hands.rows)
      '${row.place?.name ?? 'list'} ${_line(_lineOf(row))} ${row.unread}',
  ];

  String _lineOf(ShownRow row) {
    for (final mail in mails.reversed) {
      if (row.preview.contains(mail.line)) return mail.line;
    }
    for (final mail in mails.reversed) {
      if (row.preview.contains(mail.subject)) return mail.subject;
    }
    return row.preview;
  }

  Finder rowOf(_Talk talk) {
    final at = rows.indexOf(talk);
    return hands.tile(hands.rows[at].name);
  }

  String nameOf(_Talk talk) => hands.rows[rows.indexOf(talk)].name;

  List<String> _inFolder(String folder) => [
    for (final mail in mails)
      if (mail.folder == folder) '${mail.subject} ${mail.isSeen}',
  ]..sort();

  Future<void> compare() async {
    _look();
    await hands.comes(
      'the list\n  ${_expected.join('\n  ')}\nand not\n  '
      '${_shown.join('\n  ')}\n',
      () => '$_expected' == '$_shown',
    );
    for (final row in rows) {
      // Nobody is called like somebody else.
      expect(row.people, contains(nameOf(row)));
    }
    if (open case final talk?) {
      final expected = [for (final mail in shownIn(talk)) mail.line]..sort();
      await hands.comes('the open conversation: $expected', () {
        return hands.cards.length == expected.length &&
            expected.every(
              (line) => said(line.split(': ').last).evaluate().isNotEmpty,
            );
      });
    } else {
      await hands.comes('no conversation', () => hands.cards.isEmpty);
    }
    expect(find.text('Not sent'), findsNothing);
    if (!isOnline) return;
    var there = '';
    String folders() => {
      for (final folder in const ['INBOX', 'Archive', 'Trash', 'Sent'])
        folder: _inFolder(folder),
    }.toString();
    try {
      await hands.comes('the folders of the server', () async {
        there = await hands.elsewhere(
          (program) async => {
            for (final folder in const ['INBOX', 'Archive', 'Trash', 'Sent'])
              folder: [
                for (final mail in await program.mails(folder))
                  '${mail.subject} ${mail.isSeen}',
              ]..sort(),
          }.toString(),
        );
        return there == folders();
      });
    } on TestFailure {
      fail('the server has\n  $there\ninstead of\n  ${folders()}');
    }
  }

  // What hands can do

  Future<void> arrive() async {
    final name = one(_names);
    final mail = _Mail(
      name,
      'S${++_count}',
      'M$_count.',
      folder: 'INBOX',
      isHere: isOnline,
    );
    log.add('$name writes ${mail.subject}');
    await hands.arrives(
      letter(
        from: '$name <${addresses[name]}>',
        to: hands.me,
        subject: mail.subject,
        body: mail.words,
      ),
    );
    mails.add(mail);
  }

  Future<void> openOne() async {
    final talk = one(rows);
    log.add('open $talk');
    if (open == talk) await leave();
    await hands.press(rowOf(talk));
    open = talk;
    staysUnread = false;
  }

  Future<void> leave() async {
    log.add('leave');
    await hands.leaveTalk();
    open = null;
    staysUnread = false;
  }

  Future<void> answer() async {
    final talk = open!;
    final to = shownIn(talk).last;
    final words = 'M${++_count}.';
    log.add('answer ${to.person} ${to.subject} with $words');
    if (hands.composer.evaluate().isEmpty) await hands.pressText('Answer');
    await hands.nextSecond();
    await hands.send(words);
    await hands.comes('the field is empty', () => hands.typed.isEmpty);
    final subject = to.subject.startsWith('Re: ')
        ? to.subject
        : 'Re: ${to.subject}';
    mails.add(_Mail(to.person, subject, words, isOwn: true, folder: 'Sent'));
    if (isOnline) {
      await hands.comes(
        'it has gone',
        () => hands.cards.every((card) => !card.isPending),
      );
    }
  }

  Future<void> markTalk() async {
    final talk = one(rows);
    final isRead = unreadIn(talk) == 0;
    if (isRead && shownIn(talk).every((mail) => mail.isOwn)) return;
    log.add('mark $talk as ${isRead ? 'unread' : 'read'}');
    await hands.inMenu(
      nameOf(talk),
      isRead ? 'Mark as unread' : 'Mark as read',
    );
    if (isRead) {
      shownIn(talk).lastWhere((mail) => !mail.isOwn).isSeen = false;
      if (open == talk) open = null;
    } else {
      for (final mail in shownIn(talk)) {
        mail.isSeen = true;
      }
    }
  }

  Future<void> markOne() async {
    final some = shownIn(open!)
        .where((mail) => !mail.isOwn && mail.isSeen)
        .toList();
    if (some.isEmpty) return;
    final mail = one(some);
    log.add('mark ${mail.subject} as unread');
    await hands.inMenuOf(mail.words, 'Mark as unread');
    mail.isSeen = false;
    staysUnread = true;
  }

  /// Nothing that still waits to be sent: it is at no place yet.
  bool _isOut(Iterable<_Mail> some) =>
      isOnline || some.every((mail) => !mail.isOwn);

  Future<void> putAway({required bool isOne}) async {
    final talk = isOne ? open! : one(rows);
    final to = chance(50) ? 'Archive' : 'Trash';
    bool goes(_Mail mail) =>
        to == 'Trash' ? mail.folder != 'Trash' : mail.folder == 'INBOX';
    final some = shownIn(talk).where(goes).toList();
    if (some.isEmpty || !_isOut(shownIn(talk))) return;
    final going = isOne ? [one(some)] : some;
    log.add('$to for ${isOne ? going.single.words : talk}');
    final entry = to == 'Trash' ? 'Move to trash' : 'Archive';
    final before = {for (final mail in going) mail: mail.folder};
    isOne
        ? await hands.inMenuOf(going.single.words, entry)
        : await hands.inMenu(nameOf(talk), entry);
    await hands.shows(
      '${going.length} mail${going.length == 1 ? '' : 's'} '
      '${to == 'Trash' ? 'moved to the trash' : 'archived'}',
    );
    for (final mail in going) {
      mail.folder = to;
    }
    if (!isOne && open == talk) open = null;
    if (chance(40)) {
      log.add('undo');
      await hands.pressText('Undo');
      before.forEach((mail, folder) => mail.folder = folder);
    }
    if (open == talk && shownIn(talk).isEmpty) await leave();
  }

  Future<void> keep() async {
    final talk = one(rows);
    final now = placeOf(talk);
    final place = one(KeptPlace.values);
    final name = place == KeptPlace.top ? 'top' : 'end';
    // Beside one that shows no mail now nobody can say where it will stand.
    if (!kept[place]!.every(rows.contains)) return;
    log.add('$talk ${now == place ? 'from' : 'to'} the $name');
    await hands.inMenu(
      nameOf(talk),
      now == place ? 'Remove from the $name' : 'Keep at the $name',
    );
    kept[now]?.remove(talk);
    if (now != place) kept[place]!.add(talk);
  }

  Future<void> moveKept() async {
    final place = one(KeptPlace.values);
    final some = kept[place]!;
    if (some.length < 2 || !some.every(rows.contains)) return;
    final at = 1 + random.nextInt(some.length - 1);
    log.add('${some[at]} forward at the ${place.name}');
    await hands.inMenu(nameOf(some[at]), 'Move forward');
    some.insert(at - 1, some.removeAt(at));
  }

  Future<void> join() async {
    final free = rows.where((talk) => placeOf(talk) == null).toList()
      ..shuffle(random);
    if (free.length < 2) return;
    final [talk, other, ...] = free;
    // Joined, it is another one that is looked at, and that is read.
    if (staysUnread) await leave();
    log.add('join $talk with $other');
    final name = nameOf(other);
    await hands.inMenu(nameOf(talk), 'Join with …');
    final row = find.descendant(
      of: find.byType(AppPersonRow),
      matching: words(name),
    );
    await hands.comes('$name to choose', () => row.evaluate().isNotEmpty);
    await hands.press(row);
    await hands.comes(
      'the dialog is closed',
      () => find.byType(AppDialog).evaluate().isEmpty,
    );
    final both = _Talk({...talk.people, ...other.people});
    talks
      ..remove(talk)
      ..remove(other)
      ..add(both);
    if (open == talk || open == other) open = both;
  }

  Future<void> separate() async {
    final some = rows
        .where(
          (talk) =>
              talk.people.length > 1 &&
              placeOf(talk) == null &&
              talk != open &&
              // Somebody all of whose mails are in the trash has no address here.
              talk.people.every(
                (name) => shownIn(talk).any((mail) => mail.person == name),
              ),
        )
        .toList();
    if (some.isEmpty) return;
    final talk = one(some);
    log.add('separate $talk');
    await hands.inMenu(nameOf(talk), 'Separate');
    talks
      ..remove(talk)
      ..addAll([
        for (final name in talk.people) _Talk({name}),
      ]);
  }

  Future<void> cut() async {
    log.add('cut');
    await hands.real(() async {
      await incoming.cut();
      await outgoing.cut();
    });
    isOnline = false;
  }

  Future<void> mend() async {
    log.add('mend');
    await hands.real(() async {
      await incoming.mend();
      await outgoing.mend();
    });
    isOnline = true;
    for (final mail in mails) {
      mail.isHere = true;
    }
  }

  Future<void> lock() async {
    final isEnd = chance(40);
    log.add(isEnd ? 'restart' : 'lock');
    if (open != null) await leave();
    isEnd ? await hands.restart() : await hands.lock();
    if (!isEnd) await hands.unlock();
  }

  /// Another program of the same user.
  Future<void> elsewhere() async {
    final some = mails.where((mail) => mail.folder == 'INBOX').toList();
    if (some.isEmpty) return;
    final mail = one(some);
    final what = random.nextInt(3);
    log.add('elsewhere ${['mark', 'archive', 'trash'][what]} ${mail.subject}');
    await hands.elsewhere((program) async {
      final there = await program.mails();
      final uid = there.firstWhere((one) => one.subject == mail.subject).uid;
      switch (what) {
        case 0:
          await program.mark([uid], isSeen: !mail.isSeen);
          mail.isSeen = !mail.isSeen;
        case 1:
          await program.move([uid], mail.folder = 'Archive');
        case _:
          await program.move([uid], mail.folder = 'Trash');
      }
    });
    if (open case final talk? when shownIn(talk).isEmpty) await leave();
  }

  Future<void> step() {
    final hasRows = rows.isNotEmpty;
    final isIn = open != null && shownIn(open!).isNotEmpty;
    final all = <(int, Future<void> Function())>[
      (hasRows ? 5 : 50, arrive),
      if (hasRows) ...[
        (5, openOne),
        (3, markTalk),
        (2, () => putAway(isOne: false)),
        (3, keep),
        (2, moveKept),
        (2, join),
        (2, separate),
      ],
      if (isIn) ...[
        (4, answer),
        (2, leave),
        (2, markOne),
        (3, () => putAway(isOne: true)),
      ],
      if (isOnline) ...[(1, cut), (3, elsewhere)] else (6, mend),
      (1, lock),
    ];
    var at = random.nextInt(all.fold(0, (sum, one) => sum + one.$1));
    for (final (weight, go) in all) {
      if (at < weight) return go();
      at -= weight;
    }
    throw StateError('nothing to do');
  }
}

void main() {
  final seeds = switch (Platform.environment['SEED']) {
    final seed? => [int.parse(seed)],
    null => [1, 2, 3],
  };
  final steps = int.parse(Platform.environment['STEPS'] ?? '100');
  for (final seed in seeds) {
    testWidgets(
      'whatever hands do, the screen and the server say the same: $seed',
      (tester) async {
        final hands = await MailHands.open(
          tester,
          // So high that whoever opens a conversation sees all of it.
          size: const Size(1280, 6000),
          // Some undo before the server hears of it, some after.
          undo: Duration(milliseconds: seed.isEven ? 1 : 1500),
        );
        final world = _World(seed, hands);
        world
          ..incoming = await hands.line('imaps')
          ..outgoing = await hands.line('smtps');
        await hands.addAccount(
          incoming: world.incoming.port,
          outgoing: world.outgoing.port,
        );
        try {
          for (var i = 0; i < steps; i++) {
            await world.step();
            await world.compare();
          }
          if (!world.isOnline) {
            await world.mend();
            await world.compare();
          }
        } on Object catch (error, stack) {
          Error.throwWithStackTrace(
            TestFailure(
              'SEED=$seed\n${world.log.indexed.map((one) => '${one.$1} ${one.$2}').join('\n')}\n'
              '$error',
            ),
            stack,
          );
        }
      },
      skip: noServers != null,
      timeout: const Timeout(Duration(minutes: 15)),
    );
  }
}
