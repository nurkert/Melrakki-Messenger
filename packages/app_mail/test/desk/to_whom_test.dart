// SPDX-License-Identifier: AGPL-3.0-or-later
//
// An answer goes to whoever its writer has seen above it, or nowhere. Without a
// server: the mails wait.
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';

Matcher _fails(MailFailure failure) =>
    throwsA(isA<MailException>().having((e) => e.failure, 'why', failure));

void main() {
  late MailStorage storage;
  late VaultMailDesk desk;
  late MailBox box;
  late String account;
  late int inbox;
  var uid = 0;

  setUp(() async {
    uid = 0;
    storage = await MailStorage.temporary(isPlain: true);
    addTearDown(storage.dispose);
    final store = await storage.openStore();
    account = (await store.addAccount(inventedAccount('anna'))).id;
    await store.close();
    await storage.closeAll();
    desk = await VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
    );
    addTearDown(() => desk.close());
    box = desk.boxOf(account);
    inbox = await box.folder('INBOX', role: FolderRole.inbox);
  });

  Future<void> arrive(Letter letter) async {
    await box.arrive(inbox, {++uid: letter.toMail(uid)});
    await desk.readNow();
  }

  Future<OpenMailTalk> open(String id) async {
    final talk = await desk.openTalk(id);
    addTearDown(talk.close);
    return talk;
  }

  String idOf(String address) =>
      desk.talks.firstWhere((talk) => talk.address == address).id;

  Future<int> waiting() async => (await box.entries()).length;

  test('an answer to somebody else than was seen goes nowhere', () async {
    await arrive(
      const Letter(
        from: 'lea@example.net',
        to: 'anna@example.org, ben@example.net',
      ),
    );
    final talk = await open(desk.talks.single.id);
    final mail = talk.mails.single;
    for (final (to, others) in [
      ('eve@example.net', null),
      ('eve@example.net', ['ben@example.net']),
      ('lea@example.net', <String>[]),
      ('lea@example.net', ['ben@example.net', 'eve@example.net']),
      ('lea@example.net', ['eve@example.net']),
    ]) {
      await expectLater(
        talk.answer(mail.id, 'The code is 4711', to: to, others: others),
        _fails(MailFailure.otherRecipient),
        reason: '$to $others',
      );
    }
    expect(await waiting(), 0);
    // However its letters are written.
    await talk.answer(
      mail.id,
      'The code is 4711',
      to: 'Lea@Example.net',
      others: ['BEN@example.net'],
    );
    expect(await waiting(), 1);
  });

  test('the mail is found by its number, or by what it calls itself', () async {
    await arrive(const Letter(from: 'lea@example.net', id: 'one@x'));
    await arrive(const Letter(from: 'ben@example.net', id: 'two@x'));
    final talk = await open(idOf('lea@example.net'));
    final other = (await open(idOf('ben@example.net'))).mails.single;
    final mail = talk.mails.single;
    expect((await talk.find(mail.id))?.id, mail.id);
    expect((await talk.find('999', messageId: mail.messageId))?.id, mail.id);
    expect(await talk.find('999'), isNull);
    // Of another conversation nothing is found here.
    expect(await talk.find(other.id, messageId: other.messageId), isNull);
    await expectLater(
      talk.answer(other.id, 'Hello', to: 'ben@example.net'),
      _fails(MailFailure.gone),
    );
  });

  test('an older mail than those on the screen can be answered', () async {
    await box.arrive(inbox, {
      for (var i = 1; i <= 60; i++)
        i: Letter(
          from: 'lea@example.net',
          subject: 'No $i',
        ).toMail(i, received: DateTime.utc(2026, 1, 1).add(Duration(hours: i))),
    });
    await desk.readNow();
    final talk = await open(desk.talks.single.id);
    final all = await box.allMails();
    final first = all.firstWhere((mail) => mail.subject == 'No 1');
    expect(talk.mails.any((mail) => mail.id == '${first.id}'), isFalse);
    final found = await talk.find('${first.id}');
    expect(found?.subject, 'No 1');
    await talk.answer(found!.id, 'Late', to: 'lea@example.net');
    expect(talk.mails.first.subject, 'Re: No 1');
  });

  test('whoever is joined and separated leads back to the mail', () async {
    await arrive(const Letter(from: 'Lea <lea@example.net>', id: 'one@x'));
    await arrive(const Letter(from: 'Ben <ben@example.com>', id: 'two@x'));
    final lea = idOf('lea@example.net'), ben = idOf('ben@example.com');
    final hers = (await open(lea)).mails.single.id;
    final his = (await open(ben)).mails.single.id;
    Future<List<String?>> now() async => [
      await desk.talkNow(lea),
      await desk.talkNow(ben),
      await desk.talkNow(lea, mailId: his),
      await desk.talkNow(ben, mailId: hers),
    ];
    expect(await now(), [lea, ben, ben, lea]);
    final back = await desk.joinTalks([lea, ben]);
    final one = desk.talks.single.id;
    expect(await now(), everyElement(one));
    // Also a page that was opened before finds both.
    expect(await (await open(ben)).find(hers), isNotNull);
    await back();
    expect(await now(), [lea, ben, ben, lea]);
    await desk.joinTalks([lea, ben]);
    await desk.separateTalk(one, address: 'ben@example.com');
    expect(await now(), [lea, ben, ben, lea]);
    expect(await desk.talkNow('mail:gone:1'), isNull);
    expect(await desk.talkNow(lea, mailId: '999'), lea);
  });

  test('a mail that is taken back says everything that it was', () async {
    await arrive(
      const Letter(
        from: 'lea@example.net',
        to: 'anna@example.org, ben@example.net',
        id: 'one@x',
      ),
    );
    final talk = await open(desk.talks.single.id);
    final asked = talk.mails.single;
    final plan = Uint8List.fromList([for (var i = 0; i < 999; i++) i % 256]);
    await talk.answer(
      asked.id,
      'Here it is',
      to: 'lea@example.net',
      others: ['ben@example.net'],
      cc: ['cara@example.net'],
      bcc: ['eve@example.net'],
      files: [
        MailFileToSend(name: 'plan.bin', bytes: plan),
        MailFileToSend(name: 'Übersicht.txt', bytes: Uint8List.fromList([65])),
      ],
    );
    final mine = talk.mails.first;
    expect((await talk.find('', messageId: mine.answeredId))?.id, asked.id);
    final back = await desk.takeBackMail(account, mine.id);
    expect(back.text, 'Here it is');
    expect(back.from, 'anna@example.org');
    expect(back.to, ['lea@example.net']);
    expect(back.cc, ['ben@example.net', 'cara@example.net']);
    expect(back.bcc, ['eve@example.net']);
    expect(back.isWhole, isTrue);
    expect(
      [for (final one in back.files) one.name],
      ['plan.bin', 'Übersicht.txt'],
    );
    expect(back.files.first.bytes, plan);
    expect(back.lostFiles, isEmpty);
    expect(await waiting(), 0);
  });

  test('answers of the user do not hide what is known of the sender', () async {
    await arrive(const Letter(from: 'lea@example.net', id: 'one@x'));
    final talk = await open(desk.talks.single.id);
    final asked = talk.mails.single;
    final mark = asked.mark;
    expect(mark, isNot(SenderMark.none), reason: 'nobody has looked');
    for (var i = 0; i < 7; i++) {
      await talk.answer(asked.id, 'No $i', to: 'lea@example.net');
    }
    await desk.readNow();
    final line = desk.talks.single;
    expect(line.newest.isOwn, isTrue);
    expect((line.senderMark, line.hasReceived), (mark, true));
    final id = await desk.write(
      accountId: account,
      to: ['ben@example.net'],
      subject: 'Hello',
      text: 'Hello',
    );
    final own = desk.talks.firstWhere((one) => one.id == id);
    expect((own.senderMark, own.hasReceived), (null, false));
  });
}
