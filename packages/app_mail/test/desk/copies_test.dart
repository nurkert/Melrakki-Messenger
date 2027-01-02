// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Who gets a copy, in sight of the others and without it.
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart' hide inventedMail;
import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';
import '../support/waiting.dart';

List<String> _of(List<MailContact> people) => [
  for (final one in people) one.address,
];

void main() {
  late MailStorage storage;
  setUp(() async {
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
  });

  group('in the vault,', () {
    late VaultMailDesk desk;
    late String account;

    Future<void> open() async => desk = await VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
    );

    setUp(() async {
      final store = await storage.openStore();
      account = (await store.addAccount(inventedAccount())).id;
      final box = await store.box(account);
      await box.arrive(await box.folder('INBOX', role: FolderRole.inbox), {
        1: const Letter(
          from: 'lea@example.net',
          to: 'anna@example.org, ben@example.net',
          id: '1@x',
        ).toMail(1),
      });
      await store.close();
      await storage.closeAll();
      await open();
      addTearDown(() => desk.close());
    });

    Future<Set<String>> recipients() async => {
      for (final entry in await desk.boxOf(account).entries())
        ...(entry.work as SendWork).recipients,
    };

    test('a blind one is told to the server and stands nowhere', () async {
      final id = await desk.write(
        accountId: account,
        to: ['cara@example.net'],
        cc: ['dora@example.net'],
        bcc: ['Hidden@example.net', 'other@example.com'],
        subject: 'Plans',
        text: 'Hello',
        files: [MailFileToSend(name: 'a.txt', bytes: utf8.encode('x'))],
      );
      expect(await recipients(), {
        'cara@example.net', 'dora@example.net', //
        'Hidden@example.net', 'other@example.com',
      });
      final talk = await desk.openTalk(id);
      var mail = talk.mails.single;
      final raw = utf8.decode(await talk.source(mail.id)).toLowerCase();
      expect(raw, contains('dora@example.net'));
      // Not "bcc" alone: the ID of a mail is made of such letters.
      for (final word in ['bcc:', 'hidden', 'example.com']) {
        expect(raw, isNot(contains(word)));
      }
      // The user still knows, also after a start. An answer goes to those in
      // sight.
      await desk.close();
      await storage.closeAll();
      await open();
      final again = await desk.openTalk(id);
      mail = again.mails.single;
      expect(_of(mail.bcc), ['Hidden@example.net', 'other@example.com']);
      expect(_of(mail.cc), ['dora@example.net']);
      expect(mail.peopleCount, 2);
      expect(_of(mail.others), ['dora@example.net']);
      await again.answer(
        mail.id,
        'More',
        to: mail.answersTo!.address,
        others: [for (final one in mail.others) one.address],
      );
      expect(
        (await desk.boxOf(account).entries()).last.work,
        isA<SendWork>().having((work) => work.recipients, 'recipients', [
          'cara@example.net',
          'dora@example.net',
        ]),
      );
    });

    test('everybody gets it once, in sight if he is', () async {
      final id = await desk.write(
        accountId: account,
        to: ['cara@example.net', 'cara@EXAMPLE.net'],
        cc: ['dora@example.net', 'cara@example.net'],
        bcc: ['dora@Example.net', 'eve@example.net'],
        subject: 'Plans',
        text: 'Hello',
      );
      final mail = (await desk.openTalk(id)).mails.single;
      expect(_of(mail.to), ['cara@example.net']);
      expect(_of(mail.cc), ['dora@example.net']);
      expect(_of(mail.bcc), ['eve@example.net']);
      expect(await recipients(), hasLength(3));
    });

    test('an answer can have copies of its own', () async {
      final talk = await desk.openTalk(desk.talks.single.id);
      final asked = talk.mails.single;
      await talk.answer(
        asked.id,
        'Yes',
        to: asked.answersTo!.address,
        others: [for (final one in asked.others) one.address],
        cc: ['cara@example.net', 'ben@example.net'],
        bcc: ['lea@example.net', 'eve@example.net'],
      );
      final answer = talk.mails.first;
      expect(_of(answer.to), ['lea@example.net']);
      expect(_of(answer.cc), ['ben@example.net', 'cara@example.net']);
      expect(_of(answer.bcc), ['eve@example.net']);
    });

    test('nothing goes out if one of them is no address', () async {
      for (final (to, cc, bcc) in [
        (<String>[], <String>[], <String>['eve@example.net']),
        (['cara@example.net'], ['nobody'], <String>[]),
        (['cara@example.net'], <String>[], ['a@b@c']),
      ]) {
        await expectLater(
          desk.write(
            accountId: account,
            to: to,
            cc: cc,
            bcc: bcc,
            subject: 'x',
            text: 'x',
          ),
          throwsA(
            isA<MailException>().having(
              (e) => e.failure,
              'why',
              MailFailure.invalidAddress,
            ),
          ),
        );
      }
      expect(await recipients(), isEmpty);
    });
  });

  test('over a real server nobody learns of a blind copy', () async {
    final user = someone('from');
    final [to, copy, blind, hidden] = [
      for (final who in ['to', 'copy', 'blind', 'hidden']) someone(who),
    ];
    await makeFolders(user, ['Sent']);
    final desk = await openDesk(storage);
    addTearDown(desk.close);
    final account = (await desk.addAccount(
      confirmed: typedHere,
      address: user,
      password: password,
      settings: settingsOf(user),
    )).id;
    final id = await desk.write(
      accountId: account,
      to: [to],
      cc: [copy],
      bcc: [blind, hidden],
      subject: 'Plans',
      text: 'Hello',
    );
    Future<String> mailOf(String who, String folder) async {
      await comes(
        'the mail for $who',
        () async => (await stateOf(who, folder)).length == 1,
      );
      final session = await imap(who);
      await session.select(folder);
      final raw = utf8.decode((await session.wholeMail(1))!);
      session.close();
      return raw;
    }

    for (final (who, folder) in [
      (to, 'INBOX'), (copy, 'INBOX'), (blind, 'INBOX'), (hidden, 'INBOX'), //
      (user, 'Sent'),
    ]) {
      final raw = await mailOf(who, folder);
      expect(raw, contains(to));
      expect(raw, contains(copy));
      for (final other in [blind, hidden]) {
        // A server can write into a copy for whom that one is.
        if (other != who) expect(raw, isNot(contains(other)), reason: who);
      }
      expect(raw.toLowerCase(), isNot(contains('\nbcc:')));
    }
    // What came back from the folder for sent mails is the same mail.
    final talk = await desk.openTalk(id);
    await comes(
      'its copy',
      () async => (await desk.boxOf(account).entries()).isEmpty,
    );
    expect(_of(talk.mails.single.bcc), [blind, hidden]);
  }, skip: noServers);
}
