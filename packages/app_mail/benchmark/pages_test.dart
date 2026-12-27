// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Measures a mailbox of 100,000 invented mails. Not a part of the checks,
// because times mean nothing while something else is running:
//     dart test benchmark/pages_test.dart
// It needs about 1.5 GB of free disk for a minute.
@Timeout(Duration(minutes: 20))
library;

import 'dart:io';
import 'dart:math';

import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../test/support/invented.dart';
import '../test/support/mail_storage.dart';

const _count = 100000;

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
  all.sort();
  String ms(double value) => '${value.toStringAsFixed(1)} ms';
  _say(
    '$name: median ${ms(all[all.length ~/ 2])}, '
    'slowest of $times ${ms(all.last)}',
  );
  if (limit != null) expect(all.last, lessThan(limit), reason: name);
}

/// With a header block of about 4 KB, as a mail that several servers signed.
NewMail _mail(int i) => inventedMail(
  i,
  subject: 'Invented subject number $i of the mailbox',
  sender: 'user${i % 700}@example.net',
  messageId: '<$i.invented@example.net>',
  size: 30000 + i % 5000,
  filler: 50,
);

void main() {
  test('100,000 mails', () async {
    final storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    DateTime now() => start.add(const Duration(days: 200));
    var store = await storage.openStore(now: now);
    final id = (await store.addAccount(inventedAccount())).id;
    var box = await store.box(id);
    final inbox = await box.folder('INBOX');
    final archive = await box.folder('Archive');
    final filling = Stopwatch()..start();
    // The newest ones come first, as in a first sync.
    for (var last = _count; last > 0; last -= 500) {
      await box.applyNews(
        FolderNews(
          folderId: inbox,
          uidValidity: 1,
          arrived: [
            for (var i = last; i > last - 500; i--)
              ArrivedMail(
                i,
                i % 5 == 0 ? MailFlags.none : MailFlags.seen,
                _mail(i),
              ),
          ],
        ),
      );
    }
    _say(
      'storing: ${filling.elapsedMilliseconds * 1000 ~/ _count} us for each '
      'mail, in portions of 500',
    );
    await store.close();
    await storage.closeAll();
    final size = File('${storage.directory.path}/mail_1.db').lengthSync();
    _say('the file: ${size ~/ 1000000} MB, ${size ~/ _count} B for each mail');

    await _measure('opening the store and the first page', 10, (_) async {
      store = await storage.openStore(now: now);
      box = await store.box(id);
      expect((await box.page(inbox)).mails, hasLength(50));
      await store.close();
      await storage.closeAll();
    }, limit: 200);

    store = await storage.openStore(now: now);
    box = await store.box(id);
    MailCursor? after;
    await _measure('50 mails, page after page', 2000, (_) async {
      final page = await box.page(inbox, after: after);
      expect(page.mails, hasLength(50));
      after = page.next;
    }, limit: 200);
    expect(after, isNull);
    final random = Random(1);
    await _measure('50 mails anywhere', 200, (_) async {
      final time = start.add(Duration(minutes: 100 + random.nextInt(_count)));
      final page = await box.page(
        inbox,
        after: (time: time.millisecondsSinceEpoch, id: 0),
      );
      expect(page.mails, hasLength(50));
    }, limit: 200);
    await _measure('200 mails anywhere', 50, (_) async {
      final time = start.add(Duration(minutes: 300 + random.nextInt(_count)));
      await box.page(
        inbox,
        after: (time: time.millisecondsSinceEpoch, id: 0),
        limit: 200,
      );
    }, limit: 200);
    await _measure('folders with their numbers', 20, (_) => box.folders());
    await _measure('all known UIDs', 5, (_) => box.knownUids(inbox));
    var uid = _count;
    await _measure('one new mail', 50, (_) async {
      uid++;
      await box.arrive(inbox, {uid: _mail(uid)});
    });
    await _measure('copies of 500 mails', 10, (i) async {
      await box.arrive(archive, {
        for (var j = 1; j <= 500; j++) i * 500 + j: _mail(i * 500 + j),
      });
    });
    expect((await box.allMails(after: _count + 40)), hasLength(10));
    await _measure('marking a mail', 50, (i) async {
      await box.enqueue([(i + 1, const FlagWork(add: MailFlags.seen))]);
    });
    await _measure('a page while mails arrive', 200, (_) async {
      final arriving = box.arrive(inbox, {
        for (var i = 0; i < 100; i++) ++uid: _mail(uid),
      });
      await box.page(inbox);
      await arriving;
    }, limit: 200);
    await _measure('a new UIDVALIDITY', 1, (_) async {
      await box.openFolder(inbox, 2);
    });
    // Nothing is forgotten before the folder was read to its end.
    await box.applyNews(
      FolderNews(folderId: inbox, uidValidity: 2, uidNext: 1),
    );
    await _measure('forgetting what is in no folder', 1, (_) async {
      await box.forgetLost(DateTime(2100));
    });
    expect(await box.allMails(), hasLength(lessThan(200)));
    await _measure('removing the account', 1, (_) => store.removeAccount(id));
    await store.close();
  });
}
