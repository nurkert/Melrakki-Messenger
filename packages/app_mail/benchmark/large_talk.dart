// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What a conversation with very many mails costs: to read it to the end, to put
// it away, to take that back, and one new mail in it. Says how long each took,
// for how long the isolate of the screen stood still, and the memory. Compiled
// as the app is, alone on the computer, and not a part of the checks:
//
//     dart build cli -t benchmark/large_talk.dart -o build/large
//     build/large/bundle/bin/large_talk make <folder> <count>
//     build/large/bundle/bin/large_talk all <folder>
//     build/large/bundle/bin/large_talk one <folder>
//
// `all` and `one` change the folder, so each needs one of its own.

// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_vault/testing.dart';

import '../test/support/invented.dart';
import '../test/support/mail_storage.dart';
import '../test/support/talks.dart';

/// Runs [work], and says for how long nothing else had its turn meanwhile, and
/// how long the list of conversations needed at the worst.
Future<T> _measure<T>(
  String name,
  Future<T> Function() work, {
  Future<void> Function()? list,
}) async {
  final watch = Stopwatch()..start();
  var gap = 0, last = 0, slowest = 0, most = 0;
  var isOver = false;
  void look() {
    final now = watch.elapsedMicroseconds;
    gap = max(gap, now - last);
    last = now;
    most = max(most, ProcessInfo.currentRss);
    if (!isOver) Timer.run(look);
  }

  Future<void> useList() async {
    while (!isOver) {
      final before = watch.elapsedMilliseconds;
      await list!();
      slowest = max(slowest, watch.elapsedMilliseconds - before);
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  Timer.run(look);
  final using = list == null ? null : useList();
  final result = await work();
  final all = watch.elapsedMilliseconds;
  isOver = true;
  await using;
  stdout.writeln(
    '$name: $all ms, screen still for ${(gap / 1000).toStringAsFixed(1)} ms, '
    '${list == null ? '' : 'list at most $slowest ms, '}'
    '${most ~/ 1000000} MB',
  );
  return result;
}

Future<void> _make(MailStorage storage, int count) async {
  final store = await storage.openStore();
  final box = await store.box((await store.addAccount(inventedAccount())).id);
  final inbox = await box.folder('INBOX', role: FolderRole.inbox);
  await box.folder('Trash', role: FolderRole.trash);
  await box.folder('Archive', role: FolderRole.archive);
  for (var at = 0; at < count; at += 1000) {
    await box.arrive(inbox, {
      for (var i = at + 1; i <= at + 1000; i++)
        i: Letter(
          from: 'Tracker <tracker@example.com>',
          id: '$i@x',
          subject: 'Number $i',
        ).toMail(i),
    });
  }
  await store.close();
  await storage.closeAll();
}

/// Everything is read but one new mail.
Future<void> _addOne(MailStorage storage) async {
  final store = await storage.openStore();
  final box = await store.box((await store.accounts()).first.id);
  final inbox = (await box.folders()).firstWhere((one) => one.path == 'INBOX');
  final last = (await box.knownUids(inbox.id)).keys.last;
  final db = storage.opened['mail_1']!;
  await db.execute('UPDATE mails SET is_unread = 0');
  await db.execute('UPDATE filed SET is_unread = 0');
  await db.execute('UPDATE places SET flags = 1, shown_flags = 1');
  await box.arrive(inbox.id, {
    last + 1: const Letter(
      from: 'Tracker <tracker@example.com>',
      id: 'new@x',
      subject: 'New',
    ).toMail(last + 1),
  });
  await store.close();
  await storage.closeAll();
}

Future<void> main(List<String> args) async {
  final [what, folder, ...rest] = args;
  final storage = MailStorage(
    Directory(folder)..createSync(recursive: true),
    await testKey(Uint8List.fromList(List.filled(32, 7))),
  );
  if (what == 'make') return _make(storage, int.parse(rest.single));
  if (what == 'one') await _addOne(storage);
  final desk = await _measure(
    'open',
    () => VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
    ),
  );
  final box = desk.boxOf(desk.accounts.single.id);
  final open = await desk.openTalk(desk.talks.single.id);
  stdout.writeln('${open.talk!.count} mails, ${open.talk!.unread} unread');
  Future<void> list() => box.conversations.page();
  await _measure('mark as read', open.markRead, list: list);
  await _measure('until all show it', () => box.allShown, list: list);
  await desk.readNow();
  stdout.writeln('${desk.talks.single.unread} unread');
  if (what == 'all') {
    for (final shelf in [MailShelf.archive, MailShelf.trash]) {
      final step = await _measure(
        shelf.name,
        () => open.putAway(shelf),
        list: list,
      );
      final left = step.until.difference(DateTime.now()).inMilliseconds;
      stdout.writeln('$left ms are left to take it back');
      await _measure('undo', step.takeBack, list: list);
      await _measure('until all show it', () => box.allShown, list: list);
    }
    stdout.writeln('${(await box.entries()).length} entries left');
  }
  await open.close();
  await desk.close();
  await storage.closeAll();
}
