// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';

/// Folders and moves without a server: what waits for one, and what shows at
/// once.
void main() {
  late MailStorage storage;
  late VaultMailDesk desk;
  late MailBox box;
  late String account;
  late int inbox, sent, junk, trash, all, work;
  var uid = 0;
  final now = DateTime.utc(2026, 12, 2);

  setUp(() async {
    uid = 0;
    storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    final store = await storage.openStore();
    account = (await store.addAccount(inventedAccount('anna'))).id;
    await store.close();
    await storage.closeAll();
    // Without a password it asks no server.
    desk = await VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
      now: () => now,
    );
    addTearDown(() => desk.close());
    box = desk.boxOf(account);
    inbox = await box.folder('INBOX', role: FolderRole.inbox);
    sent = await box.folder('Sent', role: FolderRole.sent);
    junk = await box.folder('Junk', role: FolderRole.junk);
    trash = await box.folder('Trash', role: FolderRole.trash);
    all = await box.folder('All', role: FolderRole.all);
    work = await box.folder('Work');
  });

  Future<void> arrive(
    int folder,
    Letter letter, {
    MailFlags flags = MailFlags.none,
  }) => box.arrive(folder, {
    ++uid: letter.toMail(uid, received: now.subtract(Duration(hours: uid))),
  }, flags: flags);

  Future<List<MoveWork>> waiting() async => [
    for (final entry in await box.entries())
      if (entry.work case final MoveWork work) work,
  ];

  Future<OpenMailFolder> open(int folder) async {
    final opened = await desk.openFolder('$account:$folder');
    addTearDown(opened.close);
    return opened;
  }

  Matcher fails(MailFailure failure) => throwsA(
    isA<MailException>().having((error) => error.failure, 'what', failure),
  );

  final isJunk = MailFlags(const [MailFlag.junk]);
  final isNotJunk = MailFlags(const [MailFlag.notJunk]);

  test('spam takes what others wrote, and never an own mail', () async {
    await arrive(inbox, const Letter(subject: 'His'), flags: isNotJunk);
    await arrive(
      sent,
      const Letter(
        from: 'Anna <anna@example.org>',
        to: 'bob@example.net',
        subject: 'Mine',
      ),
    );
    await desk.readNow();
    final talk = await desk.openTalk(desk.talks.single.id);
    addTearDown(talk.close);
    expect(talk.mails, hasLength(2));
    final step = await talk.putAway(MailShelf.spam);
    expect(step.count, 1);
    expect(talk.mails.single.subject, 'Mine');
    final move = (await waiting()).single;
    expect((move.from, move.to), (inbox, junk));
    expect((move.add, move.remove), (isJunk, isNotJunk));

    // As long as it waits, nothing of it stays.
    await step.takeBack();
    expect(await waiting(), isEmpty);
    expect((await box.allMails()), hasLength(2));
  });

  test('what the server has done already is undone with its marks', () async {
    await arrive(inbox, const Letter(), flags: isNotJunk);
    await desk.readNow();
    final talk = await desk.openTalk(desk.talks.single.id);
    addTearDown(talk.close);
    final step = await talk.putAway(MailShelf.spam);
    // Not in the queue any more, as after the server has done it.
    await box.cancel([(await box.entries()).single.id]);
    await step.takeBack();
    final back = (await waiting()).single;
    expect((back.from, back.to), (junk, inbox));
    expect((back.add, back.remove), (isNotJunk, isJunk));
    // Once is enough.
    await step.takeBack();
    expect(await waiting(), hasLength(1));
  });

  test('a mail goes back to where it belongs', () async {
    await arrive(junk, const Letter(subject: 'Spam'), flags: isJunk);
    await arrive(trash, const Letter(subject: 'Old'));
    final spam = await open(junk);
    final id = spam.mails.single.id;
    expect(spam.mails.single.isSpam, isTrue);
    await spam.move(id, MailShelf.back);
    expect(spam.mails, isEmpty);
    final first = (await waiting()).single;
    expect((first.from, first.to), (junk, inbox));
    expect((first.add, first.remove), (isNotJunk, isJunk));
    await expectLater(spam.move(id, MailShelf.back), fails(MailFailure.gone));

    final bin = await open(trash);
    await expectLater(
      bin.move(bin.mails.single.id, MailShelf.spam),
      fails(MailFailure.refused),
    );
    await bin.move(bin.mails.single.id, MailShelf.back);
    final second = (await waiting()).last;
    expect(
      (second.from, second.to, second.add),
      (trash, inbox, MailFlags.none),
    );
  });

  test('a folder that only shows other mails is not moved from', () async {
    await arrive(inbox, const Letter(id: 'one@x'));
    final mail = (await box.allMails()).single;
    final known = (await box.folders()).firstWhere((one) => one.id == all);
    final validity = known.uidValidity ?? 7;
    await box.openFolder(all, validity);
    await box.applyNews(
      FolderNews(
        folderId: all,
        uidValidity: validity,
        arrived: [ArrivedCopy(1, MailFlags.none, mail.id)],
      ),
    );
    await desk.readNow();
    final talk = await desk.openTalk(desk.talks.single.id);
    addTearDown(talk.close);
    await talk.putAway(MailShelf.trash);
    expect((await waiting()).map((move) => move.from), [inbox]);
  });

  test('without a folder for spam nothing moves', () async {
    await arrive(inbox, const Letter());
    await box.chooseRole(junk, FolderRole.flagged);
    await desk.readNow();
    final talk = await desk.openTalk(desk.talks.single.id);
    addTearDown(talk.close);
    await expectLater(
      talk.putAway(MailShelf.spam),
      fails(MailFailure.noFolder),
    );
    expect(await waiting(), isEmpty);
  });

  test('a stranger in spam who says he is the user stays a stranger', () async {
    await arrive(junk, const Letter(from: 'Anna <anna@example.org>'));
    await arrive(
      junk,
      const Letter(
        from: 'Lea <lea@example.net>',
        unsubscribe: '<https://example.net/u>',
      ),
    );
    final spam = await open(junk);
    expect(spam.mails.any((mail) => mail.isOwn || mail.mayCheck), isFalse);
    expect(spam.mails.every((mail) => mail.subscription == null), isTrue);
    expect(await desk.knownInSpam(), isEmpty);
    expect(
      (await desk.knownInSpam(people: {'LEA@example.NET'})).single.mail.from,
      const MailContact('lea@example.net', 'Lea'),
    );
  });

  test(
    'a look changes no conversation, until that loads older mails',
    () async {
      final archive = await box.folder('Archive', role: FolderRole.archive);
      await arrive(inbox, const Letter(subject: 'New'));
      await arrive(archive, const Letter(subject: 'Kept'));
      Future<void> look(int folder, int uid, String subject) => box.applyNews(
        FolderNews(
          folderId: folder,
          uidValidity: 1,
          isLook: true,
          arrived: [
            ArrivedMail(
              uid,
              MailFlags.none,
              Letter(subject: subject)
                  .toMail(uid, received: now.subtract(Duration(days: uid))),
            ),
          ],
        ),
      );
      await look(archive, 90, 'Old');
      await look(work, 91, 'Own');
      await look(all, 92, 'All');
      await desk.readNow();
      final talk = desk.talks.single;
      expect((talk.count, talk.unread), (2, 2));
      expect((await open(archive)).mails, hasLength(2));
      expect((await open(work)).mails.single.subject, 'Own');

      expect(await box.looked(archive), [90]);
      await box.showLooked(archive, [90]);
      await desk.readNow();
      expect(desk.talks.single.count, 3);
      expect(await box.looked(archive), isEmpty);
    },
  );

  test('what is in no folder any more goes, but not an own mail', () async {
    await arrive(inbox, const Letter(subject: 'His'));
    await arrive(sent, const Letter(from: 'anna@example.org', to: 'z@x.test'));
    await desk.readNow();
    expect(desk.talks, hasLength(2));
    for (final folder in [inbox, sent]) {
      await box.applyNews(
        FolderNews(folderId: folder, uidValidity: 1, gone: const [(1, 9)]),
      );
    }
    await desk.readNow();
    expect(desk.talks, hasLength(2), reason: 'it can be on its way');
    await box.hideLost(await box.lost());
    await desk.readNow();
    expect(desk.talks.single.newest.isOwn, isTrue);
    // It was only late.
    final his = (await box.allMails()).first;
    await box.applyNews(
      FolderNews(
        folderId: inbox,
        uidValidity: 1,
        arrived: [ArrivedCopy(12, MailFlags.none, his.id)],
      ),
    );
    await desk.readNow();
    expect(desk.talks, hasLength(2));
  });

  test('the user can say which folder is for spam', () async {
    await box.chooseRole(junk, FolderRole.flagged);
    await arrive(work, const Letter());
    expect((await open(work)).mails.single.isSpam, isFalse);
    await desk.chooseSpam(account, '$account:$work');
    final spam = (await desk.folders()).first;
    expect(
      (spam.kind, spam.name, spam.isChosen),
      (MailFolderKind.spam, 'Work', true),
    );
    expect((await open(work)).mails.single.isSpam, isTrue);
    await desk.chooseSpam(account, null);
    expect(
      (await desk.folders()).map((one) => one.kind),
      isNot(contains(MailFolderKind.spam)),
    );
    await expectLater(
      desk.chooseSpam(account, 'other:$work'),
      fails(MailFailure.noFolder),
    );
  });

  test('the folders have an order, and the inbox is none of them', () async {
    expect(
      [for (final one in await desk.folders()) (one.kind, one.name)],
      [
        (MailFolderKind.spam, 'Junk'),
        (MailFolderKind.trash, 'Trash'),
        (MailFolderKind.sent, 'Sent'),
        (MailFolderKind.all, 'All'),
        (MailFolderKind.own, 'Work'),
      ],
    );
    await expectLater(desk.openFolder('nobody:1'), fails(MailFailure.gone));
    await expectLater(desk.openFolder('x'), fails(MailFailure.noFolder));
  });
}
