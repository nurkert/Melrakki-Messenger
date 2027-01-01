// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Measures how 10,000 mails of an app without common conversations are filed
// anew: how long the start waits for it, and the list meanwhile. Not a part of
// the checks, because times mean nothing while something else is running:
//     dart test benchmark/older_file_test.dart
@Timeout(Duration(minutes: 10))
library;

import 'dart:async';
import 'dart:io';

import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../test/support/invented.dart';
import '../test/support/mail_storage.dart';
import '../test/support/older_files.dart';
import '../test/support/talks.dart';

const _count = 10000;

Letter _letter(int i) => Letter(
  from: switch (i % 10) {
    < 4 => 'Hut <noreply${i % 7}@n${i % 90}.example.net>',
    < 6 => 'Person ${i % 400} <p${i % 400}@example.com>',
    < 7 => 'info${i % 3}_at_example_com_24abcdefgh1998_1dc45c31@icloud.com',
    < 9 => 'Weekly ${i % 50} <weekly${i % 50}@example.com>',
    _ => 'Anna <anna@example.org>',
  },
  to: 'anna@example.org, p${i % 400}@example.com',
  id: '$i.invented.message@example.net',
  references: ['${i ~/ 40}.${i % 10}.root@example.net'],
  list: i % 10 == 8 ? '<l${i % 50}.example.com>' : null,
  isNewsletter: true,
  unsubscribe: i.isEven ? '<https://example.net/u>' : null,
  subject: 'Invented subject number $i of the mailbox',
);

void main() {
  test('10,000 mails are filed anew', () async {
    final storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    DateTime now() => start.add(const Duration(days: 200));
    var store = await storage.openStore(now: now);
    final id = (await store.addAccount(inventedAccount())).id;
    var box = await store.box(id);
    final inbox = await box.folder('INBOX');
    for (var at = 0; at < _count; at += 500) {
      await box.arrive(inbox, {
        for (var i = at + 1; i <= at + 500; i++) i: _letter(i).toMail(i),
      });
    }
    final wanted = await talksOf(box);
    stdout.writeln('${wanted.length} conversations');
    await store.close();
    await storage.closeAll();
    await storage.inspect('mail_1', (db) async {
      await asOfVersion(db, 4);
      await db.execute('UPDATE links SET read_with = 1');
    });

    final watch = Stopwatch()..start();
    store = await storage.openStore(now: now);
    box = await store.box(id);
    await box.conversations.page();
    stdout.writeln('the list is there after ${watch.elapsedMilliseconds} ms');
    var isDone = false;
    unawaited(box.regrouped.whenComplete(() => isDone = true));
    var slowest = 0;
    while (!isDone) {
      final one = Stopwatch()..start();
      await box.conversations.page();
      if (one.elapsedMilliseconds > slowest) slowest = one.elapsedMilliseconds;
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    stdout.writeln(
      'all is filed after ${watch.elapsedMilliseconds} ms, '
      'the list waited $slowest ms at most',
    );
    expect(await talksOf(box), wanted);
    await store.close();
  });
}
