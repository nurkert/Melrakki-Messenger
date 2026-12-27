// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The bytes of mails as they came: whole, in parts, with an end, and never
// those of another mail.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/store/raw_store.dart';
import 'package:test/test.dart';

import 'support/invented.dart';
import 'support/mail_storage.dart';

void main() {
  late MailStorage storage;
  late MailStore store;
  late MailBox box;
  var now = start;

  Future<void> open({int budget = 1 << 30}) async {
    store = await storage.openStore(now: () => now, budget: budget);
    final accounts = await store.accounts();
    box = await store.box(
      accounts.isEmpty
          ? (await store.addAccount(inventedAccount())).id
          : accounts.single.id,
    );
  }

  setUp(() async {
    now = start.add(const Duration(days: 20));
    storage = await MailStorage.temporary();
  });
  tearDown(() async {
    await store.close();
    await storage.dispose();
  });

  /// A mail of [size] bytes with a header block that is stored.
  Uint8List bytesOf(int mail, int size) => Uint8List(size)
    ..setAll(0, [for (var i = 0; i < size; i++) (i * 7 + mail) & 0xFF])
    ..setAll(0, inventedHead(mail));

  Future<void> arrive(int count) async => box.arrive(
    await box.folder('INBOX'),
    {for (var i = 1; i <= count; i++) i: inventedMail(i)},
  );

  Stream<List<int>> chunks(Uint8List bytes, int size) async* {
    for (var at = 0; at < bytes.length; at += size) {
      yield Uint8List.sublistView(
        bytes,
        at,
        at + size < bytes.length ? at + size : bytes.length,
      );
    }
  }

  Future<Uint8List> readAll(MailBytes bytes) async {
    final all = BytesBuilder();
    await bytes.pieces().forEach(all.add);
    return all.takeBytes();
  }

  test('they come back byte for byte, whole and from the middle', () async {
    await open();
    await arrive(4);
    const mib = RawStore.pieceSize;
    for (final (mail, size, chunk) in [
      (1, 1000, 7),
      (2, mib, 100000),
      (3, 2 * mib + 1, 3 * mib),
      (4, 3 * mib - 1, 512 * 1024),
    ]) {
      final bytes = bytesOf(mail, size);
      await box.saveRaw(mail, chunks(bytes, chunk));
      final raw = (await box.raw(mail))!;
      expect(raw.length, size);
      expect(await readAll(raw), bytes);
      for (final (at, length) in [
        (0, 10),
        (size - 5, 100),
        (size, 1),
        (-3, 4),
        (5, -1),
        if (size > mib) (mib - 3, 6),
      ]) {
        final from = at < 0 ? 0 : at;
        final end = (from + (length < 0 ? 0 : length)).clamp(0, size);
        expect(
          await raw.read(at, length),
          Uint8List.sublistView(bytes, from, end),
        );
      }
    }
  });

  test('those of another mail are refused', () async {
    await open();
    await arrive(2);
    for (final bytes in [
      bytesOf(2, 1000),
      inventedHead(1).sublist(0, 50),
      Uint8List(0),
    ]) {
      await expectLater(box.saveRaw(1, chunks(bytes, 9)), refuses());
    }
    expect(await box.raw(1), isNull);
    for (final work in [
      () => box.saveRaw(9, chunks(bytesOf(9, 900), 900)),
      () => box.savePart(9, '1', Stream.value([1])),
    ]) {
      await expectLater(work(), refuses(RefusalReason.notFound));
    }
    await expectLater(box.savePart(1, '', Stream.value([1])), refuses());
  });

  test('a whole mail takes the place of its parts', () async {
    await open();
    await arrive(1);
    await box.savePart(1, '1', Stream.value([1, 2, 3]));
    await box.savePart(1, '2.1', Stream.value([4]));
    await box.savePart(1, '1', Stream.value([5, 6]));
    expect(await readAll((await box.part(1, '1'))!), [5, 6]);
    expect(await readAll((await box.part(1, '2.1'))!), [4]);
    await box.saveRaw(1, Stream.value(bytesOf(1, 900)));
    expect(await box.part(1, '1'), isNull);
    expect((await box.raw(1))!.length, 900);
  });

  test('one without end is given up, and nothing of it stays', () async {
    await open();
    await arrive(1);
    var given = 0;
    Stream<List<int>> endless() async* {
      yield inventedHead(1);
      final chunk = Uint8List(4 * 1024 * 1024);
      while (true) {
        given += chunk.length;
        yield chunk;
      }
    }

    await expectLater(
      box.saveRaw(1, endless()),
      refuses(RefusalReason.tooLong),
    );
    expect(given, lessThan(MailLimits.bytes + 8 * 1024 * 1024));
    await box.rawStore.cleaned;
    final db = storage.opened['mail_1_raw']!;
    for (final table in ['files', 'pieces', 'unfinished']) {
      expect(await db.query(table), isEmpty, reason: table);
    }
  });

  test('what was not used for the longest time makes room', () async {
    await open(budget: 3000);
    await arrive(5);
    Future<List<int>> kept() async {
      await box.rawStore.cleaned;
      return [
        for (var i = 1; i <= 5; i++)
          if (await box.rawStore.find(i, RawStore.wholeMail) != null) i,
      ];
    }

    for (var i = 1; i <= 3; i++) {
      await box.saveRaw(i, Stream.value(bytesOf(i, 1000)));
      now = now.add(const Duration(hours: 2));
    }
    expect(await kept(), [1, 2, 3]);
    final second = (await box.raw(2))!;
    await box.raw(1);
    now = now.add(const Duration(hours: 2));
    await box.saveRaw(4, Stream.value(bytesOf(4, 1000)));
    expect(await kept(), [1, 2, 4]);
    // What is about to be sent is nowhere else, however old.
    final outgoing = inventedMail(90, size: 2900);
    final sent = await box.send(
      outgoing,
      Stream.value(bytesOf(90, 2900)),
      SendWork(sender: 'a@example.org', recipients: ['b@example.net']),
    );
    now = now.add(const Duration(days: 9));
    await box.saveRaw(5, Stream.value(bytesOf(5, 1000)));
    expect(await kept(), isEmpty);
    expect((await box.raw(sent.mailId))!.length, 2900);
    // Whoever still reads one learns that it is gone.
    await expectLater(second.read(0, 10), refuses(RefusalReason.notFound));
  });

  test('of a mail that goes meanwhile nothing stays', () async {
    await open();
    await arrive(2);
    for (final isLate in [false, true]) {
      final id = isLate ? 2 : 1;
      final bytes = bytesOf(id, 900);
      final loading = StreamController<List<int>>();
      final saving = expectLater(
        box.saveRaw(id, loading.stream),
        refuses(RefusalReason.notFound),
      );
      loading.add(bytes.sublist(0, 500));
      await pumpEventQueue();
      final [folder] = await box.folders();
      await box.applyNews(
        FolderNews(folderId: folder.id, uidValidity: 1, gone: [(id, id)]),
      );
      if (isLate) {
        // Past the store of the bytes, as if both came at the same moment.
        await storage.opened['mail_1']!.execute(
          'DELETE FROM heads WHERE mail_id = 2',
        );
        await storage.opened['mail_1']!.execute(
          'DELETE FROM mails WHERE id = 2',
        );
      } else {
        await box.forgetLost(now);
      }
      loading.add(bytes.sublist(500));
      await loading.close();
      await saving;
      await box.rawStore.cleaned;
      expect(await box.rawStore.mailIds(), isEmpty);
    }
  });

  test('bytes without a mail go with the next start', () async {
    await open();
    await arrive(2);
    await box.saveRaw(1, Stream.value(bytesOf(1, 900)));
    await box.saveRaw(2, Stream.value(bytesOf(2, 900)));
    // As if the app had ended between the two files.
    final db = storage.opened['mail_1']!;
    for (final (table, column) in [
      ('places', 'mail_id'),
      ('heads', 'mail_id'),
      ('mails', 'id'),
    ]) {
      await db.execute('DELETE FROM $table WHERE $column = 1');
    }
    await store.close();
    await storage.closeAll();
    await open();
    await box.rawStore.cleaned;
    expect(await box.rawStore.mailIds(), {2});
    // And its number is not given to another one.
    final [folder] = await box.folders();
    await box.arrive(folder.id, {9: inventedMail(9)});
    expect((await box.allMails()).last.id, 3);
  });
}
