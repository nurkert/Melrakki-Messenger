// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Measures 100,000 invented mails in 5,000 conversations. Not a part of the
// checks, because times mean nothing while something else is running:
//     dart test benchmark/conversations_test.dart
// It needs about 1.5 GB of free disk for some minutes.
@Timeout(Duration(minutes: 30))
library;

import 'dart:io';
import 'dart:math';

import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../test/support/invented.dart';
import '../test/support/mail_storage.dart';
import '../test/support/talks.dart';

const _count = 100000;
const _people = 5000;

void _say(String line) => stdout.writeln(line);

Future<void> _measure(
  String name,
  int times,
  Future<void> Function(int i) work, {
  double? limit,
}) async {
  final all = <double>[];
  for (var i = 0; i < times; i++) {
    final watch = Stopwatch()..start();
    await work(i);
    all.add(watch.elapsedMicroseconds / 1000);
  }
  final last = all.last;
  all.sort();
  String ms(double value) => '${value.toStringAsFixed(1)} ms';
  _say(
    '$name: median ${ms(all[all.length ~/ 2])}, 95 % '
    '${ms(all[(all.length * 95) ~/ 100])}, slowest of $times ${ms(all.last)}, '
    'last ${ms(last)}',
  );
  if (limit != null) {
    expect(all[all.length ~/ 2], lessThan(limit), reason: name);
  }
}

/// A few people write much and most write little. Every third mail begins a
/// thread, the others answer in one; every fifth is the user's.
Letter _letter(int i) {
  final random = Random(i);
  final person = (_people * pow(random.nextDouble(), 3)).floor();
  final back = 1 + random.nextInt(4);
  // The threads of a person are numbered, and an answer names all before it.
  final thread = i ~/ 40000;
  final isAnswer = random.nextInt(3) > 0;
  final name = 'p$person@example.net';
  final isOwn = random.nextInt(5) == 0;
  return Letter(
    from: isOwn ? 'Anna <anna@example.org>' : 'Person $person <$name>',
    to: isOwn ? 'Person $person <$name>' : 'anna@example.org',
    id: '$i.invented.message@example.net',
    references: [
      if (isAnswer)
        for (var j = 0; j < back; j++)
          'root.$person.$thread.${random.nextInt(8)}@example.net',
    ],
    subject: 'Invented subject number $i of the mailbox',
  );
}

void main() {
  test('100,000 mails in 5,000 conversations', () async {
    final storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    DateTime now() => start.add(const Duration(days: 200));
    var store = await storage.openStore(now: now);
    final id = (await store.addAccount(inventedAccount())).id;
    var box = await store.box(id);
    final inbox = await box.folder('INBOX');
    final trash = await box.folder('Trash', role: FolderRole.trash);
    // Reading the heads is not what is measured.
    var filling = 0;
    for (var last = _count; last > 0; last -= 500) {
      final mails = {
        for (var i = last; i > last - 500; i--) i: _letter(i).toMail(i),
      };
      final watch = Stopwatch()..start();
      await box.arrive(
        inbox,
        mails,
        flags: last % 3000 == 0 ? MailFlags.none : MailFlags.seen,
      );
      filling += watch.elapsedMicroseconds;
    }
    _say('storing: ${filling ~/ _count} us for each mail, portions of 500');
    final before = await conversationsOf(box, limit: 200);
    _say(
      '${before.length} conversations, the largest with '
      '${before.map((one) => one.count).reduce(max)} mails',
    );
    final size = File('${storage.directory.path}/mail_1.db').lengthSync();
    _say('the file: ${size ~/ 1000000} MB, ${size ~/ _count} B for each mail');
    await store.close();
    await storage.closeAll();

    await _measure('opening the store and the first page', 10, (_) async {
      store = await storage.openStore(now: now);
      box = await store.box(id);
      expect((await box.conversations.page()).conversations, hasLength(50));
      await store.close();
      await storage.closeAll();
    }, limit: 50);

    store = await storage.openStore(now: now);
    box = await store.box(id);
    final talks = box.conversations;
    await _measure('the first 50 conversations', 100, (_) async {
      await talks.page();
    }, limit: 50);
    ConversationCursor? after;
    await _measure('50 conversations, page after page', 90, (_) async {
      final page = await talks.page(after: after);
      after = page.next;
    }, limit: 50);
    final large = [...before]..sort((a, b) => b.count.compareTo(a.count));
    for (final (name, one) in [
      ('the largest conversation', large.first),
      ('a small one', large[3000]),
    ]) {
      await _measure('$name: 50 mails', 50, (_) => talks.mails(one.id));
      await _measure('$name: its lanes', 50, (_) => talks.lanes(one.id));
    }
    MailCursor? older;
    await _measure('the largest one, back page after page', 200, (_) async {
      final page = await talks.mails(large.first.id, older: older);
      older = page.hasOlder ? page.mails.last.cursor : null;
    }, limit: 50);
    final random = Random(1);
    await _measure('a whole thread', 100, (_) async {
      await talks.thread(1 + random.nextInt(_count));
    });
    await _measure(
      'whom to join with the largest one',
      10,
      (_) => talks.candidates(large.first.id),
    );

    var uid = _count;
    await _measure('one new mail, stored and filed', 300, (_) async {
      uid++;
      await box.arrive(inbox, {uid: _letter(uid).toMail(uid)});
    }, limit: 50);
    // The same without any of this work, to see what of it is filing.
    final database = storage.opened['mail_1']!;
    await database.execute('CREATE TABLE plain (id INTEGER PRIMARY KEY)');
    await _measure('one empty change of the file', 100, (_) async {
      await database.transaction((t) async {
        await t.rawInsert('INSERT INTO plain DEFAULT VALUES');
      });
    });
    await database.execute('PRAGMA synchronous = OFF');
    await _measure('one new mail without waiting for the disk', 300, (_) async {
      uid++;
      await box.arrive(inbox, {uid: _letter(uid).toMail(uid)});
    });
    await _measure('a mail marked as read', 100, (i) async {
      await box.enqueue([(i + 1, const FlagWork(add: MailFlags.seen))]);
    });
    await _measure('a mail to the trash and back', 100, (i) async {
      final [entry] = await box.enqueue([
        (500 + i, MoveWork(from: inbox, to: trash)),
      ]);
      await box.cancel([entry]);
    });
    await _measure('the first page while 100 mails arrive', 50, (_) async {
      final arriving = box.arrive(inbox, {
        for (var i = 0; i < 100; i++) ++uid: _letter(uid).toMail(uid),
      });
      await talks.page();
      await arriving;
    });
    await _measure('another own address', 4, (i) async {
      i.isEven
          ? await box.saveIdentity(MailIdentity(address: 'p1@example.net'))
          : await box.removeIdentity((await box.identities()).last.id);
    });

    // One lane of 10,000 mails, and older ones that each join it.
    const mallory = 'mallory@example.com';
    for (var part = 0; part < 21; part++) {
      await box.arrive(inbox, {
        for (var i = 0; i < 500; i++)
          ++uid: Letter(
            from: mallory,
            id: '${part == 0 ? 'old' : 'x$part'}.$i@x',
            references: [if (part > 0) 'hub@x'],
          ).toMail(uid),
      });
    }
    await _measure('an older lane joins one of 10,000 mails', 20, (i) async {
      await box.arrive(inbox, {
        ++uid: Letter(
          from: mallory,
          references: ['hub@x', 'old.${499 - i}@x'],
        ).toMail(uid),
      });
    });
    await _measure('one of them turns out to be false', 20, (i) async {
      final last = (await talks.withPerson(mallory))!.newest!.id;
      await box.saveVerdict(
        last,
        SenderVerdict(VerdictResult.failed, checked: start),
      );
    });
    await _measure('everything made anew', 1, (_) async {
      await talks.rebuildConversations();
    });
    _say('memory at the end: ${ProcessInfo.currentRss ~/ 1000000} MB');
    await store.close();
  });
}
