// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Measures the worst that somebody can send. Not a part of the checks:
//     dart test benchmark/costly_test.dart
@Timeout(Duration(minutes: 30))
library;

import 'dart:io';
import 'dart:math';

import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../test/support/invented.dart';
import '../test/support/mail_storage.dart';
import '../test/support/talks.dart';

void main() {
  late MailStorage storage;
  late MailStore store;
  late MailBox box;
  late int inbox, trash;
  var uid = 0;

  setUp(() async {
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    store = await storage.openStore(
      now: () => start.add(const Duration(days: 200)),
    );
    addTearDown(() => store.close());
    box = await store.box((await store.addAccount(inventedAccount())).id);
    inbox = await box.folder('INBOX');
    trash = await box.folder('Trash', role: FolderRole.trash);
    uid = 0;
  });

  Future<void> fill(int count, Letter Function(int i) letter) async {
    for (var at = 0; at < count; at += 500) {
      await box.arrive(inbox, {
        for (var i = at; i < at + 500 && i < count; i++)
          ++uid: letter(i).toMail(uid),
      });
    }
  }

  Future<void> measure(
    String name,
    int times,
    Future<void> Function(int i) work,
  ) async {
    final all = <double>[];
    for (var i = 0; i < times; i++) {
      final watch = Stopwatch()..start();
      await work(i);
      all.add(watch.elapsedMicroseconds / 1000);
    }
    all.sort();
    stdout.writeln(
      '$name: median ${all[times ~/ 2].toStringAsFixed(1)} ms, '
      'slowest of $times ${all.last.toStringAsFixed(1)}',
    );
  }

  Future<void> inLane(String name) async {
    await measure('$name: one goes to the trash', 20, (i) async {
      await box.enqueue([(1000 + i, MoveWork(from: inbox, to: trash))]);
    });
    await measure('$name: one is found to be false', 20, (i) async {
      await box.saveVerdict(
        2000 + i,
        SenderVerdict(VerdictResult.failed, checked: start),
      );
    });
    await measure('$name: one more', 20, (i) async {
      await box.arrive(inbox, {
        ++uid: const Letter(references: ['hub@x']).toMail(uid),
      });
    });
    await measure('$name: an older one joins it, and goes', 5, (i) async {
      await box.arrive(inbox, {
        ++uid: Letter(references: ['hub@x', '$i@x']).toMail(uid),
      });
      await box.saveVerdict(
        (await box.conversations.withPerson('bob@example.net'))!.newest!.id,
        SenderVerdict(VerdictResult.failed, checked: start),
      );
    });
  }

  test('a person with 20,000 mails in one lane', () async {
    await fill(
      20000,
      (i) => Letter(id: '$i@x', references: [if (i >= 100) 'hub@x']),
    );
    await inLane('20,000');
  });

  test('a list with 100,000 mails, each naming 50', () async {
    Letter letter(int i) => Letter(
      list: '<talk.example>',
      id: '$i@x',
      references: [
        'hub@x',
        for (var j = i - 48; j <= i; j++)
          if (j > 0) '$j@x',
      ],
    );
    final watch = Stopwatch()..start();
    await fill(100000, letter);
    stdout.writeln('storing: ${watch.elapsedMilliseconds / 100000} ms each');
    await measure('100,000: one goes to the trash', 10, (i) async {
      await box.enqueue([(50000 + i * 100, MoveWork(from: inbox, to: trash))]);
    });
    await measure('100,000: one more', 10, (i) async {
      await box.arrive(inbox, {++uid: letter(uid).toMail(uid)});
    });
    await measure('100,000: many go at once', 1, (i) async {
      await box.enqueue([
        for (var i = 0; i < 1000; i++)
          (60001 + i, MoveWork(from: inbox, to: trash)),
      ]);
    });
  });

  test('20,000 mails that say to be from the user name one', () async {
    await fill(
      20000,
      (i) => Letter(
        from: 'anna@example.org',
        to: 'bob@example.net',
        id: '$i@x',
        references: const ['hub@x'],
      ),
    );
    await measure('what they name arrives', 10, (i) async {
      await box.arrive(inbox, {++uid: const Letter(id: 'hub@x').toMail(uid)});
    });
    await measure('another address of the user', 2, (i) async {
      final ids = [for (final one in await box.identities()) one.id];
      var isDone = false;
      final work =
          (i.isEven
                  ? box.saveIdentity(MailIdentity(address: 'bob@example.net'))
                  : box.removeIdentity(ids.last))
              .whenComplete(() => isDone = true);
      var longest = 0;
      while (!isDone) {
        final watch = Stopwatch()..start();
        await box.conversations.page();
        longest = max(longest, watch.elapsedMilliseconds);
      }
      await work;
      stdout.writeln('  the longest wait for a page meanwhile: $longest ms');
    });
  });

  test('1,000 mails at once', () async {
    await fill(20000, (i) => Letter(from: 'p${i % 500}@example.net'));
    await measure('1,000 new mails', 10, (_) async {
      final mails = {
        for (var i = 0; i < 1000; i++)
          ++uid: Letter(
            from: 'p${i % 700}@example.net',
            id: '$uid@x',
            references: ['${uid - 700}@x'],
          ).toMail(uid),
      };
      final watch = Stopwatch()..start();
      final arriving = box.arrive(inbox, mails);
      await box.conversations.page();
      stdout.writeln('  a page meanwhile: ${watch.elapsedMilliseconds} ms');
      await arriving;
      stdout.writeln('  stored: ${watch.elapsedMilliseconds} ms');
    });
  });
}
