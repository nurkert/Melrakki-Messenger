// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/waiting.dart';

void main() {
  if (noServers case final why?) {
    test('against servers', () {}, skip: why);
    return;
  }
  late MailStorage storage;
  late VaultMailDesk desk;
  late String user;

  setUp(() async {
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    desk = await openDesk(storage);
    addTearDown(() => desk.close());
    user = someone('bert');
  });

  Future<OwnMailAccount> add(String user, {MailServer? incoming}) async {
    final account = await desk.addAccount(
      confirmed: typedHere,
      address: user,
      password: password,
      settings: settingsOf(user, incoming: incoming),
      name: 'Bert Tal',
    );
    await comes('$user is online', () {
      final now = desk.accounts.singleWhere((one) => one.id == account.id);
      return now.state == MailAccountState.online && !now.isFirstSync;
    });
    return account;
  }

  Future<OpenMailFolder> open(MailFolderKind kind, {String? name}) async {
    final folder = await desk.openFolder(
      (await desk.folders())
          .firstWhere(
            (one) => one.kind == kind && (name == null || one.name == name),
          )
          .id,
    );
    addTearDown(folder.close);
    await comes('the server was asked', () => !folder.isReading);
    expect(folder.problem, isNull);
    return folder;
  }

  List<String> subjects(OpenMails open) => [
    for (final mail in open.mails) mail.subject,
  ];

  for (final old in [false, true]) {
    final name = old ? 'old' : 'dovecot';
    group('with the server $name', () {
      final at = old ? 'OLD_IMAPS' : 'IMAPS';
      // Without UIDPLUS what was moved stays, marked as deleted.
      Future<List<List<String>>> there(String folder) async => [
        for (final mail in await stateOf(user, folder, server: name))
          if (!'$mail'.contains('Deleted')) mail,
      ];

      test('a mail goes to spam and comes back, on the server too', () async {
        final here = server(at);
        await makeFolders(user, ['Sent', 'Trash', 'Junk'], at: here);
        await deliver(user, [
          inventedMail(to: user, subject: 'One'),
          inventedMail(to: user, subject: 'Two'),
        ], at: here);
        final told = <MailNews>[];
        final listening = desk.news.listen(told.add);
        addTearDown(listening.cancel);
        await add(user, incoming: here);
        await comes('both', () => desk.talks.singleOrNull?.count == 2);
        final talk = await desk.openTalk(desk.talks.single.id);
        addTearDown(talk.close);

        final one = talk.mails.singleWhere((mail) => mail.subject == 'One');
        final step = await talk.putAway(MailShelf.spam, mailId: one.id);
        expect(step.count, 1);
        expect(subjects(talk), ['Two']);
        await comes('spam there', () async => (await there('Junk')).isNotEmpty);
        expect('${await there('Junk')}', contains(r'$Junk'));
        await comes(
          'gone there',
          () async => (await there('INBOX')).length == 1,
        );

        final spam = await open(MailFolderKind.spam);
        await comes('spam here', () => spam.mails.length == 1);
        final MailItem(:isSpam, :mayCheck, :isOwn) = spam.mails.single;
        expect((isSpam, mayCheck, isOwn), (true, false, false));
        expect(spam.folder!.unread, 1);
        expect(spam.shelvesFor(one.id), [MailShelf.back, MailShelf.trash]);

        // Taken back after the server has done it: as if nothing had been.
        await step.takeBack();
        await comes(
          'back there',
          () async => (await there('INBOX')).length == 2,
        );
        await comes('both again', () => talk.mails.length == 2);
        await comes('no spam', () => spam.mails.isEmpty);
        expect('${await there('INBOX')}', isNot(contains('unk')));

        // And by "Not spam", which the server hears of.
        await talk.putAway(MailShelf.spam);
        await comes('all', () async => (await there('Junk')).length == 2);
        await comes('none left', () => desk.talks.isEmpty);
        await comes('all here', () => spam.mails.length == 2);
        final two = spam.mails.singleWhere((mail) => mail.subject == 'Two');
        expect((await spam.move(two.id, MailShelf.back)).count, 1);
        expect(subjects(spam), ['One']);
        await comes(
          'not spam there',
          () async => '${await there('INBOX')}'.contains(r'$NotJunk'),
        );
        expect('${await there('INBOX')}', isNot(contains(r'$Junk')));
        await comes('its line', () => desk.talks.singleOrNull?.count == 1);

        // From spam to the trash, and from there to where it belongs.
        await spam.move(spam.mails.single.id, MailShelf.trash);
        await comes('trash', () async => (await there('Trash')).length == 1);
        final trash = await open(MailFolderKind.trash);
        await comes('trash here', () => trash.mails.length == 1);
        await trash.move(trash.mails.single.id, MailShelf.back);
        await comes('two lines', () => desk.talks.singleOrNull?.count == 2);
        await comes('inbox', () async => (await there('INBOX')).length == 2);
        expect('${await there('INBOX')}', isNot(contains(r'$Junk')));
        // One that came into spam while the app was open.
        await deliver(
          user,
          [inventedMail(to: user, subject: 'Late', from: 'zoe@example.net')],
          folder: 'Junk',
          at: here,
        );
        await comes('the late one', () => spam.mails.length == 1);
        await spam.move(spam.mails.single.id, MailShelf.back);
        await comes('its own line', () => desk.talks.length == 2);
        // What comes straight into the inbox afterwards is news, so the one from
        // spam had its time.
        await deliver(user, [
          inventedMail(to: user, subject: 'Real', from: 'zoe@example.net'),
        ], at: here);
        bool isTold(String subject) => told.any(
          (news) => news.talks.any(
            (talk) => talk.unread.any(
              (mail) =>
                  mail.subject == subject && talk.arrived.contains(mail.id),
            ),
          ),
        );
        await comes('the real one', () => isTold('Real'));
        expect(isTold('Late'), isFalse);
        // Nothing of all this was news.
        for (final subject in ['One', 'Two']) {
          expect(isTold(subject), isFalse);
        }
      });

      test('a folder shows its newest mails and loads on', () async {
        final here = server(at);
        await makeFolders(user, ['Work', 'Junk'], at: here);
        await deliver(
          user,
          [
            for (var i = 0; i < 230; i++)
              inventedMail(to: user, subject: '$i', body: 'x\r\n'),
          ],
          folder: 'Work',
          at: here,
        );
        await add(user, incoming: here);
        await desk.lookForFolders();
        final listed = (await desk.folders()).singleWhere(
          (one) => one.kind == MailFolderKind.own,
        );
        expect((listed.name, listed.unread), ('Work', 230));

        final told = <int>[];
        final work = await desk.openFolder(listed.id);
        addTearDown(work.close);
        final listening = work.updates.listen(
          (_) => told.add(work.folder!.unread),
        );
        addTearDown(listening.cancel);
        await comes('the server was asked', () => !work.isReading);
        expect(work.mails, hasLength(50));
        expect(work.hasOlder, isTrue);
        expect(desk.talks, isEmpty, reason: 'a look changes nothing');
        expect(work.folder!.unread, 230);
        while (work.hasOlder) {
          await work.loadOlder();
        }
        expect(subjects(work).toSet(), {for (var i = 0; i < 230; i++) '$i'});
        expect(work.mails, hasLength(230));
        final times = [for (final mail in work.mails) mail.time];
        expect(times, [...times]..sort((a, b) => b.compareTo(a)));
        expect(desk.talks, isEmpty);
        await comes('all counted', () => work.folder!.unread == 230);

        expect(told, isNotEmpty);
        expect(told.toSet(), {230}, reason: 'what comes is not counted twice');
        await listening.cancel();

        await work.mark(work.mails.first.id, isRead: true);
        await comes('one less', () => work.folder!.unread == 229);
        await comes(
          'read there',
          () async => '${await there('Work')}'.contains('Seen'),
        );
        // What another program puts there comes too.
        await deliver(
          user,
          [inventedMail(to: user, subject: 'New')],
          folder: 'Work',
          at: here,
        );
        await comes('the new one', () => subjects(work).contains('New'));
      });
    });
  }

  test('folders in any language, with names that want to deceive', () async {
    await makeFolders(user, [
      for (final name in [
        'Корзина', 'Courrier indésirable', 'Entwürfe', //
        'Projekte & Pläne', 'Spam', '猫', 'Sp\u200Bam\u202E',
      ])
        name,
    ]);
    await add(user);
    await desk.lookForFolders();
    final folders = await desk.folders();
    final own = {
      for (final one in folders)
        if (one.kind == MailFolderKind.own) one.name,
    };
    expect(
      own,
      containsAll([
        'Корзина', 'Courrier indésirable', 'Entwürfe', 'Projekte & Pläne', //
        '猫', 'Spam',
      ]),
    );
    // One that only looks like spam is called the same, and is another one.
    expect(
      folders.where((one) => one.name == 'Spam'),
      hasLength(greaterThan(1)),
    );
    for (final name in own) {
      expect(name, cleanName(name));
    }
  });

  test('two accounts keep their folders and mails apart', () async {
    final other = someone('mia');
    for (final who in [user, other]) {
      await makeFolders(who, ['Junk', 'Trash']);
      await deliver(who, [
        inventedMail(to: who, subject: 'Spam of $who'),
      ], folder: 'Junk');
    }
    final first = await add(user), second = await add(other);
    final spams = [
      for (final one in await desk.folders())
        if (one.kind == MailFolderKind.spam) one,
    ];
    expect([for (final one in spams) one.accountId], [first.id, second.id]);
    final opened = [for (final one in spams) await desk.openFolder(one.id)];
    for (final (i, who) in [user, other].indexed) {
      await comes(who, () => opened[i].mails.isNotEmpty);
      expect(subjects(opened[i]), ['Spam of $who']);
    }
    await opened.first.move(opened.first.mails.single.id, MailShelf.back);
    await comes('one line', () => desk.talks.length == 1);
    expect(desk.talks.single.accountId, first.id);
    expect(opened.last.mails, hasLength(1));
    await desk.removeAccount(first.id);
    await expectLater(
      desk.openFolder(spams.first.id),
      throwsA(isA<MailException>()),
    );
    expect(
      {for (final one in await desk.folders()) one.accountId},
      {second.id},
    );
  });

  test('a mail in spam from somebody one has written to is found', () async {
    await makeFolders(user, ['Sent', 'Junk']);
    await deliver(
      user,
      [
        inventedMail(
          from: 'Bert <$user>',
          to: 'Lea <Lea@Example.net>',
          subject: 'Mine',
        ),
      ],
      folder: 'Sent',
      flags: MailFlags.seen,
    );
    await deliver(user, [
      inventedMail(from: 'Lea <lea@example.NET>', to: user, subject: 'Hers'),
      inventedMail(from: 'Lea <lea@example.org>', to: user, subject: 'Other'),
      inventedMail(from: 'lea@example.net <x@example.com>', to: user),
      inventedMail(from: 'Me <$user>', to: user, subject: 'Me?'),
      inventedMail(from: 'Zoe <zoe@example.com>', to: user, subject: 'Zoe'),
    ], folder: 'Junk');
    await add(user);
    Future<List<String>> known([Set<String> people = const {}]) async => [
      for (final one in await desk.knownInSpam(people: people))
        one.mail.subject,
    ];
    await comes('hers', () async => (await known()).isNotEmpty);
    await comes('all of spam', () async {
      final spam = (await desk.folders()).firstWhere(
        (one) => one.kind == MailFolderKind.spam,
      );
      return spam.unread == 5;
    });
    expect(await known(), ['Hers']);
    expect(await known({'zoe@example.com'}), unorderedEquals(['Hers', 'Zoe']));
    expect((await desk.knownInSpam()).single.mail.isSpam, isTrue);

    final spam = await open(MailFolderKind.spam);
    final hers = spam.mails.singleWhere((mail) => mail.subject == 'Hers');
    expect(utf8.decode(await spam.source(hers.id)), contains('Hello'));
    await spam.mark(hers.id, isRead: true);
    expect(await known(), isEmpty);
  });
}
