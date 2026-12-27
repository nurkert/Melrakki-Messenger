// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Whatever comes from a server or a sender has an end and stays what it is.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import 'support/invented.dart';
import 'support/mail_storage.dart';

void main() {
  test('an address is never cut into another one', () {
    // Cut at the limit it would be the one of a bank.
    const bank = '@bank.example.com';
    final long =
        '${'a' * (MailLimits.address - bank.length)}$bank.evil.example.net';
    expect(MailAddress.of(long), isNull);
    for (final wrong in ['', 'a\r\nb@example.org', 'a\u0000@b', '\uD800@b']) {
      expect(MailAddress.of(wrong), isNull);
    }
    final right = MailAddress.of('"a b"@example.org', 'A\u202Egnol name\n')!;
    expect((right.address, right.name), ('"a b"@example.org', 'Agnol name'));
  });

  test('names of mails and folders are left out or refused, not cut', () {
    final mail = NewMail(
      head: Uint8List(1),
      size: 1,
      received: start,
      messageId: 'x' * (MailLimits.messageId + 1),
      providerId: 'x' * (MailLimits.providerId + 1),
    );
    expect((mail.messageId, mail.providerId), (null, null));
    expect(
      () => ListedFolder(path: 'x' * (MailLimits.folderPath + 1)),
      refuses(RefusalReason.tooLong),
    );
    for (final path in ['', 'a\nb', '\uDC00']) {
      expect(() => ListedFolder(path: path), refuses());
    }
    expect(ListedFolder(path: 'a', delimiter: '//').delimiter, isNull);
  });

  test('texts to be shown are cleaned and cut', () {
    final many = [
      for (var i = 0; i < 5000; i++) MailAddress.of('$i@example.org')!,
    ];
    final mail = NewMail(
      head: Uint8List(MailLimits.head * 3),
      size: -5,
      received: start,
      subject: '${'😀' * 900}\u0000',
      to: many,
      cc: many,
    );
    expect(mail.subject.length, lessThanOrEqualTo(MailLimits.subject + 1));
    expect(utf8.decode(utf8.encode(mail.subject)), mail.subject);
    expect((mail.to.length, mail.cc.length), (100, 100));
    expect(mail.peopleCount, 10000);
    expect((mail.head.length, mail.size), (MailLimits.head, 0));
    expect(
      () => NewMail(head: Uint8List(0), size: 1, received: start),
      refuses(),
    );
  });

  test('a part keeps its extension, and an odd type is none', () {
    MailPart part(String path, {String type = 'text/plain', String? name}) =>
        MailPart(path: path, type: type, name: name ?? '', size: 1 << 60);
    final long = part('1', name: '../${'a' * 5000}.pdf\u202Eexe');
    expect(long.name, endsWith('.pdfexe'));
    expect(long.name.length, lessThan(110));
    expect(long.size, 1 << 52);
    for (final type in ['', 'a', 'a/b c', 'a/b\n', '${'a' * 130}/b']) {
      expect(part('1', type: type).type, 'application/octet-stream');
    }
    for (final path in [
      '',
      '0',
      '1.',
      '1..2',
      '1.2 BODY',
      '1.2]\r\n',
      'TEXT',
    ]) {
      expect(() => part(path), refuses());
    }
    expect(part('1.20.3').path, '1.20.3');
  });

  test('numbers that no server can mean are refused', () {
    for (final wrong in <Object Function()>[
      () => FolderNews(folderId: 1, uidValidity: 0),
      () => FolderNews(folderId: 1, uidValidity: 1 << 32),
      () => FolderNews(folderId: 1, uidValidity: 1, gone: [(0, 1)]),
      () => FolderNews(folderId: 1, uidValidity: 1, gone: [(1, 1 << 32)]),
      () =>
          FolderNews(folderId: 1, uidValidity: 1, flags: {-1: MailFlags.none}),
      () => FolderNews(folderId: 1, uidValidity: 1, uidNext: 0),
      () => FolderNews(folderId: 1, uidValidity: 1, modSeq: -1),
      () => ArrivedCopy(0, MailFlags.none, 1),
    ]) {
      expect(wrong, refuses());
    }
  });

  test('all of it fits into the database and comes back', () async {
    final storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    final store = await storage.openStore();
    addTearDown(store.close);
    final box = await store.box((await store.addAccount(inventedAccount())).id);
    final inbox = await box.folder('INBOX', uidValidity: MailLimits.uid);
    // Any byte can stand in a head, and signs of SQL and JSON in a text.
    const odd = 'Robert\'); DROP TABLE mails;-- "\\ %_ ? \u{1F600} ü';
    final head = Uint8List.fromList([for (var i = 0; i < 4096; i++) i & 0xFF]);
    await box.applyNews(
      FolderNews(
        folderId: inbox,
        uidValidity: MailLimits.uid,
        arrived: [
          ArrivedMail(
            MailLimits.uid,
            const MailFlags.fromBits(0xFFFF),
            NewMail(
              head: head,
              size: 1 << 60,
              received: DateTime(1492),
              written: DateTime(200000),
              messageId: odd,
              from: MailAddress.of(odd, odd),
              cc: [MailAddress.of(odd, odd)!],
              subject: odd,
            ),
          ),
        ],
        gone: [(MailLimits.uid, 1)],
        uidNext: MailLimits.uid,
        modSeq: 0x7FFFFFFFFFFFFFFF,
      ),
    );
    final [mail] = await box.allMails();
    expect(mail.subject, odd);
    expect(mail.messageId, odd);
    expect(mail.from, MailAddress.of(odd, odd));
    expect(mail.cc, [mail.from]);
    expect(mail.size, 1 << 52);
    expect(mail.received.millisecondsSinceEpoch, 0);
    expect(mail.written!.toUtc().year, 9999);
    expect(await box.head(mail.id), head);
    expect((await box.folders()).single.modSeq, 0x7FFFFFFFFFFFFFFF);
    final [place] = await box.placesOf(mail.id);
    expect((place.uid, place.flags.bits), (MailLimits.uid, 0xFF));
    // More parts than are kept: their number stays right.
    await box.saveContent(
      mail.id,
      preview: odd * 50,
      parts: [
        for (var i = 1; i <= MailLimits.parts + 9; i++)
          MailPart(path: '$i', type: 'text/plain', name: odd, size: i),
      ],
    );
    expect(await box.partsOf(mail.id), hasLength(MailLimits.parts));
    final read = (await box.mail(mail.id))!;
    expect(read.attachments, MailLimits.parts + 9);
    expect(read.preview!.runes.length, lessThanOrEqualTo(301));
    expect((await box.page(inbox, limit: 1 << 40)).mails, hasLength(1));
    expect(await box.allMails(limit: -1), hasLength(1));
  });

  test('a mail is read by whoever still has the store only', () async {
    final storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    final store = await storage.openStore();
    final box = await store.box((await store.addAccount(inventedAccount())).id);
    await box.arrive(await box.folder('INBOX'), {1: inventedMail(1)});
    await box.savePart(1, '1', Stream.value([1, 2]));
    final bytes = (await box.part(1, '1'))!;
    await store.close();
    await expectLater(bytes.read(0, 1), failsWith(AccountFailure.wrongState));
  });
}
