// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What the vault knows of a server: folders, mails and their places.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import 'support/invented.dart';
import 'support/mail_storage.dart';

void main() {
  late MailStorage storage;
  late MailStore store;
  late MailBox box;
  var now = start.add(const Duration(days: 20));

  setUp(() async {
    now = start.add(const Duration(days: 20));
    storage = await MailStorage.temporary();
    store = await storage.openStore(now: () => now);
    box = await store.box((await store.addAccount(inventedAccount())).id);
  });
  tearDown(() async {
    await store.close();
    await storage.dispose();
  });

  Future<int> mailCount() async => (await box.allMails()).length;

  test('one mail is stored once and has many places', () async {
    final inbox = await box.folder('INBOX');
    final archive = await box.folder('Archive', uidValidity: 7);
    final mail = inventedMail(1, messageId: '<a@example.net>');
    await box.arrive(inbox, {4: mail}, flags: MailFlags.seen);
    await box.arrive(archive, {9: mail}, uidValidity: 7);
    final [stored] = await box.allMails();
    expect(
      [
        for (final place in await box.placesOf(stored.id))
          (place.folderId, place.uidValidity, place.uid, place.flags),
      ],
      [(inbox, 1, 4, MailFlags.seen), (archive, 7, 9, MailFlags.none)],
    );
    expect(await box.head(stored.id), mail.head);
    expect(stored.subject, 'Invented');
    expect(stored.from, MailAddress.of('bob@example.net', 'Bob'));
    expect(stored.to.single.address, 'anna@example.org');
    expect(stored.messageId, '<a@example.net>');
    expect(stored.received.toUtc(), mail.received);
  });

  group('a copy is', () {
    test('never found by its Message-ID alone', () async {
      final inbox = await box.folder('INBOX');
      const id = '<known@example.net>';
      final honest = inventedMail(1, subject: 'Honest', messageId: id);
      // The forger knows everything that a recipient of the honest mail sees,
      // and gives it the same length and date.
      final forged = inventedMail(
        2,
        subject: 'Forged',
        messageId: id,
        size: honest.size,
        received: honest.received,
      );
      for (final (uid, mail) in [(1, honest), (2, forged)]) {
        await box.arrive(inbox, {uid: mail});
      }
      expect(await box.subjects(inbox), unorderedEquals(['Honest', 'Forged']));
      // The other way round nothing is replaced either.
      final other = await box.folder('Other');
      await box.arrive(other, {1: forged, 2: honest});
      expect(await box.subjects(other), unorderedEquals(['Honest', 'Forged']));
      expect(await mailCount(), 2);
    });

    test('not one with another size or another byte in its head', () async {
      final inbox = await box.folder('INBOX');
      final mail = inventedMail(1);
      final other = Uint8List.fromList(mail.head);
      other[other.length - 5] ^= 1;
      NewMail like(Uint8List head, int size) =>
          NewMail(head: head, size: size, received: mail.received);
      await box.arrive(inbox, {
        1: like(mail.head, 500),
        2: like(mail.head, 501),
        3: like(other, 500),
        4: like(mail.head, 500),
      });
      expect(await mailCount(), 3);
      await box.arrive(inbox, {5: like(mail.head, 501), 6: like(other, 500)});
      expect(await mailCount(), 3);
    });

    test('also one that a server got at another time', () async {
      final inbox = await box.folder('INBOX');
      final mail = inventedMail(1, messageId: '<a@example.net>');
      final later = inventedMail(
        1,
        messageId: '<a@example.net>',
        received: start.add(const Duration(days: 9)),
      );
      await box.arrive(inbox, {1: mail});
      await box.arrive(await box.folder('Archive'), {1: later});
      final [only] = await box.allMails();
      expect(only.received.toUtc(), mail.received);
    });

    test('told by the ID of the provider, which counts for more', () async {
      final inbox = await box.folder('INBOX');
      final mail = inventedMail(1, providerId: 'p1');
      await box.arrive(inbox, {
        1: mail,
        // The provider says that they are two, though they look the same.
        2: inventedMail(1, providerId: 'p2'),
        3: inventedMail(1, providerId: 'p1'),
      });
      expect(await mailCount(), 2);
      await box.arrive(inbox, {4: inventedMail(1, providerId: 'p2')});
      expect(await mailCount(), 2);
      final known = await box.mailsOfProvider({
        'p1': mail.size,
        'p2': mail.size,
        'p3': 1,
      });
      expect(known.keys, ['p1', 'p2']);
      final archive = await box.folder('Archive');
      await box.applyNews(
        FolderNews(
          folderId: archive,
          uidValidity: 1,
          arrived: [ArrivedCopy(5, MailFlags.none, known['p2']!)],
        ),
      );
      expect(await box.placesOf(known['p2']!), hasLength(3));
      expect(await box.mailsOfProvider({}), isEmpty);
    });

    test('found among any number of forged ones, and stays quick', () async {
      final inbox = await box.folder('INBOX');
      const id = '<a@example.net>';
      final forged = {
        for (var i = 1; i <= 3 * MailLimits.candidates; i++)
          i: inventedMail(1000 + i, messageId: id, size: 900),
      };
      await box.arrive(inbox, forged);
      final mail = inventedMail(1, messageId: id, size: 900);
      await box.arrive(inbox, {500: mail});
      expect(await mailCount(), forged.length + 1);
      // Its time leads to it.
      await box.arrive(await box.folder('Archive'), {1: mail});
      expect(await mailCount(), forged.length + 1);
    });

    test('never found by a head that was cut', () async {
      final inbox = await box.folder('INBOX');
      final head = Uint8List(MailLimits.head + 10)..fillRange(0, 1000, 65);
      final mail = NewMail(head: head, size: 1 << 20, received: start);
      await box.arrive(inbox, {1: mail});
      await box.arrive(inbox, {2: mail});
      expect(await mailCount(), 2);
      final [first, _] = await box.allMails();
      expect(await box.head(first.id), hasLength(MailLimits.head));
      // Told again under its UID it is still the same.
      await box.arrive(inbox, {1: mail}, flags: MailFlags.seen);
      expect(await mailCount(), 2);
      expect((await box.placesOf(first.id)).single.flags, MailFlags.seen);
      // The ID of a provider is enough together with what is known of it.
      final named = [
        for (final byte in [66, 67])
          NewMail(
            head: Uint8List.fromList(head)..[0] = byte,
            size: 1 << 20,
            received: start,
            providerId: 'p',
          ),
      ];
      await box.arrive(inbox, {3: named[0], 4: named[1], 5: named[0]});
      await box.arrive(inbox, {6: named[1]});
      expect(await mailCount(), 4);
    });

    test('refused if the mail does not exist', () async {
      final inbox = await box.folder('INBOX');
      await expectLater(
        box.applyNews(
          FolderNews(
            folderId: inbox,
            uidValidity: 1,
            arrived: [
              ArrivedMail(1, MailFlags.none, inventedMail(1)),
              ArrivedCopy(2, MailFlags.none, 77),
            ],
          ),
        ),
        refuses(RefusalReason.notFound),
      );
      expect(await mailCount(), 0);
    });
  });

  group('a new UIDVALIDITY', () {
    test('voids every UID, and the mails are recognised again', () async {
      final inbox = await box.folder('INBOX');
      final mails = {for (var i = 1; i < 6; i++) i: inventedMail(i)};
      await box.arrive(inbox, mails);
      await box.applyNews(
        FolderNews(folderId: inbox, uidValidity: 1, uidNext: 6, modSeq: 40),
      );
      final before = await box.allMails();
      await box.saveContent(before.first.id, preview: 'Known already');
      expect(await box.openFolder(inbox, 1), isFalse);
      expect((await box.folders()).single.uidNext, 6);

      expect(await box.openFolder(inbox, 2), isTrue);
      final [folder] = await box.folders();
      expect(
        (folder.uidValidity, folder.uidNext, folder.modSeq, folder.count),
        (2, null, null, 0),
      );
      expect(await box.knownUids(inbox), isEmpty);
      // The same numbers mean other mails now.
      await box.arrive(inbox, {
        for (var i = 1; i < 6; i++) i: mails[6 - i]!,
      }, uidValidity: 2);
      final after = await box.allMails();
      expect(after.map((m) => m.id), before.map((m) => m.id));
      expect(after.first.preview, 'Known already');
      expect((await box.placesOf(before.first.id)).single.uid, 5);
    });

    test('keeps out what still counts under the old one', () async {
      final inbox = await box.folder('INBOX');
      await box.arrive(inbox, {1: inventedMail(1)});
      await box.openFolder(inbox, 2);
      await box.arrive(inbox, {1: inventedMail(2)}, uidValidity: 2);
      for (final news in [
        FolderNews(folderId: inbox, uidValidity: 1, gone: [(1, 9)]),
        FolderNews(folderId: inbox, uidValidity: 1, flags: {1: MailFlags.seen}),
      ]) {
        await expectLater(
          box.applyNews(news),
          failsWith(AccountFailure.wrongState),
        );
      }
      expect(await box.knownUids(inbox), {1: MailFlags.none});
    });

    test('is needed before anything else is told of a folder', () async {
      await box.setFolders([ListedFolder(path: 'INBOX')]);
      final [folder] = await box.folders();
      expect(folder.uidValidity, isNull);
      await expectLater(
        box.arrive(folder.id, {1: inventedMail(1)}),
        failsWith(AccountFailure.wrongState),
      );
    });

    test('is guarded by the database itself', () async {
      final inbox = await box.folder('INBOX');
      await box.arrive(inbox, {1: inventedMail(1)});
      final db = storage.opened['mail_1']!;
      await expectLater(
        db.execute('UPDATE folders SET uid_validity = 5'),
        throwsA(anything),
      );
      await expectLater(
        db.execute('UPDATE places SET uid_validity = 5'),
        throwsA(anything),
      );
    });
  });

  test('news told twice change nothing', () async {
    final inbox = await box.folder('INBOX');
    final news = FolderNews(
      folderId: inbox,
      uidValidity: 1,
      arrived: [
        for (var i = 1; i < 4; i++)
          ArrivedMail(i, MailFlags.none, inventedMail(i)),
      ],
      flags: {2: MailFlags.seen, 99: MailFlags.seen},
      gone: [(3, 3)],
    );
    await box.applyNews(news);
    // What came counts after what went.
    expect(await box.knownUids(inbox), hasLength(3));
    final before = await dumpOf(storage.opened['mail_1']!);
    await box.applyNews(
      FolderNews(
        folderId: inbox,
        uidValidity: 1,
        arrived: news.arrived,
        flags: news.flags,
      ),
    );
    expect(await dumpOf(storage.opened['mail_1']!), before);
  });

  test('mails that left all folders go when it is said, no sooner', () async {
    final inbox = await box.folder('INBOX');
    final archive = await box.folder('Archive');
    final moved = inventedMail(1), deleted = inventedMail(2);
    await box.arrive(inbox, {1: moved, 2: deleted});
    final [first, second] = await box.allMails();
    await box.saveRaw(
      second.id,
      Stream.fromIterable([deleted.head, utf8.encode('text')]),
    );
    // Another program moves one and deletes the other.
    await box.applyNews(
      FolderNews(folderId: inbox, uidValidity: 1, gone: [(1, 2)]),
    );
    expect(await mailCount(), 2);
    await box.arrive(archive, {1: moved});
    await box.forgetLost(now.subtract(const Duration(seconds: 1)));
    expect(await mailCount(), 2);
    await box.forgetLost(now);
    expect((await box.allMails()).single.id, first.id);
    expect(await box.raw(second.id), isNull);
    expect(await box.head(second.id), isNull);
  });

  group('the order', () {
    test('is that of the server, whatever the sender claims', () async {
      final inbox = await box.folder('INBOX');
      await box.arrive(inbox, {
        1: inventedMail(1, subject: 'one', written: DateTime(2099)),
        2: inventedMail(2, subject: 'two', written: DateTime(1970)),
        3: inventedMail(3, subject: 'three'),
      });
      expect(await box.subjects(inbox), ['three', 'two', 'one']);
      expect((await box.allMails()).first.written, DateTime(2099));
    });

    test('has no mail that stays at the top for ever', () async {
      final inbox = await box.folder('INBOX');
      await box.arrive(inbox, {
        1: inventedMail(1, subject: 'far', received: DateTime(2099)),
      });
      now = now.add(const Duration(days: 1));
      await box.arrive(inbox, {
        2: inventedMail(2, subject: 'next', received: now),
      });
      expect(await box.subjects(inbox), ['next', 'far']);
    });

    test('has every mail once while others come and go', () async {
      final inbox = await box.folder('INBOX');
      // Many at the same moment.
      await box.arrive(inbox, {
        for (var i = 1; i <= 60; i++)
          i: inventedMail(
            i,
            subject: '$i',
            received: start.add(Duration(minutes: i ~/ 7)),
          ),
      });
      final before = await box.subjects(inbox);
      final seen = <String>[];
      MailCursor? after;
      var uid = 100;
      do {
        final page = await box.page(inbox, after: after, limit: 7);
        seen.addAll(page.mails.map((one) => one.mail.subject));
        after = page.next;
        // One comes at the top, an old one at the end, and the last one of this
        // page goes.
        await box.arrive(inbox, {
          uid++: inventedMail(uid, subject: 'new', received: now),
        });
        final last = page.mails.last.mail.id;
        final [place] = await box.placesOf(last);
        await box.applyNews(
          FolderNews(
            folderId: inbox,
            uidValidity: 1,
            gone: [(place.uid, place.uid)],
          ),
        );
      } while (after != null);
      expect(seen, before);
    });

    test('shows a mail once that a folder has twice', () async {
      final inbox = await box.folder('INBOX');
      final mail = inventedMail(1);
      await box.arrive(inbox, {1: mail}, flags: MailFlags.seen);
      await box.arrive(inbox, {2: mail}, flags: MailFlags([MailFlag.flagged]));
      final page = await box.page(inbox);
      // Unread wins, or one would be missed.
      expect(page.mails.single.flags, MailFlags([MailFlag.flagged]));
      final [folder] = await box.folders();
      expect((folder.count, folder.unread), (1, 1));
      await box.applyNews(
        FolderNews(folderId: inbox, uidValidity: 1, flags: {2: MailFlags.seen}),
      );
      expect((await box.page(inbox)).mails.single.flags, MailFlags.seen);
      expect((await box.folders()).single.unread, 0);
    });
  });

  group('folders', () {
    Future<List<String>> paths() async => [
      for (final folder in await box.folders()) folder.path,
    ];

    test('keep their mails when the server renames them', () async {
      await box.setFolders([
        ListedFolder(path: 'A', serverId: 'a'),
        ListedFolder(path: 'B', serverId: 'b'),
        ListedFolder(path: 'C'),
      ]);
      final [a, b, c] = await box.folders();
      await box.openFolder(a.id, 1);
      await box.arrive(a.id, {1: inventedMail(1)});
      // Two of them with each other's name.
      await box.setFolders([
        ListedFolder(path: 'B', serverId: 'a', delimiter: '/'),
        ListedFolder(path: 'A', serverId: 'b'),
        ListedFolder(path: 'C', serverId: 'c'),
      ]);
      final [newA, newB, newC] = await box.folders();
      expect((newA.id, newB.id, newC.id), (b.id, a.id, c.id));
      expect((newB.count, newB.delimiter), (1, '/'));
      // The same name with another ID is another folder.
      await box.setFolders([ListedFolder(path: 'B', serverId: 'z')]);
      final [other] = await box.folders();
      expect(other.id, isNot(a.id));
      expect(other.count, 0);
      expect(await mailCount(), 1);
    });

    test('have a role each, and the user decides', () async {
      await box.setFolders([
        ListedFolder(path: 'Bin', role: FolderRole.trash),
        ListedFolder(path: 'Deleted', role: FolderRole.trash),
        ListedFolder(path: 'Papierkorb'),
      ]);
      Future<List<(FolderRole?, bool)>> roles() async => [
        for (final folder in await box.folders())
          (folder.role, folder.isRoleChosen),
      ];
      expect(await roles(), [
        (FolderRole.trash, false),
        (null, false),
        (null, false),
      ]);
      final [_, second, third] = await box.folders();
      await box.chooseRole(third.id, FolderRole.trash);
      expect(await roles(), [
        (null, false),
        (null, false),
        (FolderRole.trash, true),
      ]);
      await box.chooseRole(second.id, FolderRole.trash);
      expect((await roles())[2], (null, false));
      await box.chooseRole(second.id, null);
      expect((await roles())[0], (FolderRole.trash, false));
      await expectLater(
        box.chooseRole(99, FolderRole.sent),
        refuses(RefusalReason.notFound),
      );
    });

    test('that the server says twice count once', () async {
      await box.setFolders([
        ListedFolder(path: 'A', role: FolderRole.sent, canOpen: false),
        ListedFolder(path: 'A'),
      ]);
      final [folder] = await box.folders();
      expect((folder.role, folder.canOpen), (FolderRole.sent, false));
      expect(await paths(), ['A']);
    });

    test('without end are refused', () async {
      await box.setFolders([ListedFolder(path: 'A')]);
      await expectLater(
        box.setFolders([
          for (var i = 0; i <= MailLimits.folders; i++)
            ListedFolder(path: '$i'),
        ]),
        refuses(RefusalReason.tooLong),
      );
      expect(await paths(), ['A']);
    });
  });

  test('what reading a mail has shown stays with it', () async {
    final inbox = await box.folder('INBOX');
    await box.arrive(inbox, {1: inventedMail(1)});
    final [mail] = await box.allMails();
    expect((mail.preview, mail.attachments, mail.verdict), (null, null, null));
    await box.saveContent(
      mail.id,
      preview: 'First\nwords',
      parts: [
        MailPart(path: '2', type: 'Application/PDF', name: 'a.pdf', size: 9),
        MailPart(
          path: '1.2',
          type: 'image/png',
          size: 5,
          contentId: 'logo',
          isInline: true,
        ),
      ],
    );
    final verdict = SenderVerdict(
      VerdictResult.verified,
      basis: VerdictBasis.providerHeader,
      domain: 'example.net',
      checked: DateTime(2026, 12, 2),
      wasAskedFor: true,
    );
    await box.saveVerdict(mail.id, verdict);
    final read = (await box.mail(mail.id))!;
    expect((read.preview, read.attachments), ('First words', 1));
    expect(read.verdict, verdict);
    expect(read.verdict.hashCode, verdict.hashCode);
    final [pdf, logo] = await box.partsOf(mail.id);
    expect((pdf.path, pdf.type, pdf.name), ('2', 'application/pdf', 'a.pdf'));
    expect((logo.contentId, logo.isInline), ('logo', true));
    await box.saveContent(mail.id, preview: '');
    expect(await box.partsOf(mail.id), isEmpty);
    for (final work in [
      () => box.saveContent(99, preview: ''),
      () => box.saveVerdict(99, verdict),
    ]) {
      await expectLater(work(), refuses(RefusalReason.notFound));
    }
    expect(await box.mail(99), isNull);
  });
}
