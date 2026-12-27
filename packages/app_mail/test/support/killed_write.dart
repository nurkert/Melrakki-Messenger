// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Does one kind of write and kills itself at a given point before one of the
// calls to the databases, or right after the write is confirmed. Started by
// killed_test.dart as: killed_write <folder> <key> <write> <point>
// With "stream" it writes until somebody kills it, with "first" it makes the
// files.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_mail/app_mail.dart';
import 'package:app_vault/testing.dart';

import 'invented.dart';
import 'mail_storage.dart';
import 'mail_writes.dart';

Future<void> main(List<String> arguments) async {
  final [folder, key, write, last] = arguments;
  var left = int.parse(last);
  var isCounting = write == 'dropOldAtStart' || write == 'first';
  Future<Never> die() async {
    Process.killPid(pid, ProcessSignal.sigkill);
    return Completer<Never>().future;
  }

  final storage = MailStorage(
    Directory(folder),
    await testKey(base64Decode(key)),
    point: () async {
      if (isCounting && left-- <= 0) await die();
    },
  );
  final store = await openFor(write, storage);
  if (write == 'first') {
    await store.box((await store.addAccount(inventedAccount())).id);
    stdout.writeln('confirmed');
    await stdout.flush();
    await die();
  }
  final box = await store.box((await store.accounts()).first.id);
  if (write == 'stream') return _write(box);
  isCounting = true;
  await mailWrites[write]!(store, box);
  isCounting = false;
  stdout.writeln('confirmed');
  await stdout.flush();
  await die();
}

/// Says each number after it is stored: a mail, its bytes, and an entry that
/// begins.
Future<void> _write(MailBox box) async {
  for (var i = 100; ; i++) {
    final mail = inventedMail(i, subject: '$i');
    await box.applyNews(
      FolderNews(
        folderId: 1,
        uidValidity: 1,
        arrived: [ArrivedMail(i, MailFlags.none, mail)],
        uidNext: i + 1,
      ),
    );
    final id = (await box.placesInTest(i))!;
    await box.saveRaw(
      id,
      Stream.fromIterable([mail.head, List.filled(100, 65)]),
    );
    final [entry] = await box.enqueue([
      (id, const FlagWork(add: MailFlags.seen)),
    ]);
    await box.begin([entry]);
    stdout.writeln('$i $id $entry');
    await stdout.flush();
  }
}

extension on MailBox {
  /// The mail with the UID [uid] of the first folder, which came last.
  Future<int?> placesInTest(int uid) async {
    final page = await this.page(1, limit: 1);
    final id = page.mails.single.mail.id;
    return (await placesOf(id)).any((p) => p.uid == uid) ? id : null;
  }
}
