// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Several addresses of the user in one account: what goes out from which, and
// what is left when one goes. Without a server: the mails wait.
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/talks.dart';
import '../support/waiting.dart';

Matcher _fails(MailFailure failure) =>
    throwsA(isA<MailException>().having((e) => e.failure, 'why', failure));

void main() {
  late MailStorage storage;
  late VaultMailDesk desk;
  late String account;

  Future<void> open() async => desk = await VaultMailDesk.open(
    databases: storage,
    profile: const PersonalProfile(),
  );

  /// With an account at [host], and [letters] in its inbox.
  Future<void> begin(
    List<Letter> letters, {
    String host = 'imap.example.org',
  }) async {
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    final store = await storage.openStore();
    final added = await store.addAccount(
      MailAccount(
        address: 'anna@example.org',
        name: 'Anna',
        userName: 'anna',
        incoming: MailServer(
          host: host,
          port: 993,
          security: TransportSecurity.tls,
        ),
        outgoing: inventedAccount().outgoing,
      ),
    );
    account = added.id;
    final box = await store.box(account);
    await box.arrive(await box.folder('INBOX', role: FolderRole.inbox), {
      for (final (i, letter) in letters.indexed) i + 1: letter.toMail(i + 1),
    });
    await store.close();
    await storage.closeAll();
    await open();
    addTearDown(() => desk.close());
  }

  OwnMailAccount now() => desk.accounts.single;

  Future<String> source(OpenMailTalk talk, MailItem mail) async =>
      utf8.decode(await talk.source(mail.id));

  const shop = OwnMailAddress(
    address: 'shop@example.org',
    name: 'Anna’s shop',
    signature: 'The shop',
  );

  test('each has a name and a signature, and stays', () async {
    await begin(const []);
    expect(now().addresses, ['anna@example.org']);
    await desk.sign(account, 'Anna');
    await desk.saveAlias(account, shop);
    await desk.close();
    await storage.closeAll();
    await open();
    final alias = now().aliases.single;
    expect(alias.address, 'shop@example.org');
    expect(alias.name, 'Anna’s shop');
    expect(alias.signature, 'The shop');
    // What the account itself has is untouched.
    expect(now().address, 'anna@example.org');
    expect(now().signature, 'Anna');

    await desk.saveAlias(
      account,
      OwnMailAddress(id: alias.id, address: 'store@example.org'),
    );
    expect(now().addresses, ['anna@example.org', 'store@example.org']);
    for (final (address, failure) in [
      ('no address', MailFailure.invalidAddress),
      ('anna@Example.org', MailFailure.alreadyAdded),
      ('store@EXAMPLE.org', MailFailure.alreadyAdded),
    ]) {
      await expectLater(
        desk.saveAlias(account, OwnMailAddress(address: address)),
        _fails(failure),
        reason: address,
      );
    }
    await expectLater(
      desk.saveAlias(
        account,
        const OwnMailAddress(id: 'none', address: 'new@example.org'),
      ),
      _fails(MailFailure.gone),
    );
    await desk.removeAlias(account, alias.id);
    expect(now().aliases, isEmpty);
    await expectLater(
      desk.removeAlias(account, alias.id),
      _fails(MailFailure.gone),
    );
  });

  test('the first one does not take the place of the account', () async {
    await begin(const []);
    await desk.saveAlias(account, shop);
    expect(now().aliases, hasLength(1));
    expect(now().signature, isEmpty);
    final id = await desk.write(
      accountId: account,
      to: ['ben@example.net'],
      subject: 'x',
      text: 'Hello',
    );
    final talk = await desk.openTalk(id);
    expect(talk.mails.single.from?.address, 'anna@example.org');
  });

  test('a new mail goes out from the one that was chosen', () async {
    await begin(const []);
    await desk.saveAlias(account, shop);
    final id = await desk.write(
      accountId: account,
      to: ['ben@example.net'],
      subject: 'Order',
      text: 'Hello',
      from: 'shop@example.org',
    );
    final talk = await desk.openTalk(id);
    final mail = talk.mails.single;
    final raw = await source(talk, mail);
    expect(raw, contains('<shop@example.org>'));
    expect(raw, contains('The shop'));
    expect(raw, isNot(contains('anna@example.org')));
    // The server is told the same, and an ID says nothing else.
    final box = desk.boxOf(account);
    expect((await box.entries()).single.work, isA<SendWork>());
    final work = (await box.entries()).single.work as SendWork;
    expect(work.sender, 'shop@example.org');
    expect(mail.isOwn, isTrue);
    expect(mail.answersFrom, 'shop@example.org');
    expect((await desk.takeBackMail(account, mail.id)).text, 'Hello');
    await expectLater(
      desk.write(
        accountId: account,
        to: ['ben@example.net'],
        subject: 'x',
        text: 'x',
        from: 'else@example.org',
      ),
      _fails(MailFailure.gone),
    );
  });

  test('an answer goes out from where the mail was written to', () async {
    await begin(const [
      Letter(from: 'a@example.net', to: 'Shop <SHOP@Example.org>', id: '1@x'),
      Letter(
        from: 'b@example.net',
        to: 'c@example.net',
        cc: 'shop@example.org, anna@example.org',
        id: '2@x',
      ),
      Letter(from: 'd@example.net', to: 'anna@example.org', id: '3@x'),
      // By a blind copy, or through somebody else.
      Letter(from: 'e@example.net', to: 'all@example.net', id: '4@x'),
    ]);
    Future<OpenMailTalk> from(String who) async => desk.openTalk(
      desk.talks.firstWhere((talk) => talk.address.startsWith('$who@')).id,
    );
    expect(
      (await from('a')).mails.single.answersFrom,
      'anna@example.org',
      reason: 'nobody has said yet that it is one of the user',
    );
    await desk.saveAlias(account, shop);
    await desk.readNow();
    for (final (who, expected) in [
      ('a', 'shop@example.org'),
      ('b', 'shop@example.org'),
      ('d', 'anna@example.org'),
      ('e', 'anna@example.org'),
    ]) {
      final talk = await from(who);
      expect(talk.mails.single.answersFrom, expected, reason: who);
      await talk.answer(
        talk.mails.single.id,
        'Thank you',
        to: talk.mails.single.answersTo!.address,
      );
      final answer = talk.mails.first;
      expect(answer.from?.address, expected, reason: who);
      expect(
        await source(talk, answer),
        expected.startsWith('shop')
            ? contains('The shop')
            : isNot(contains('The shop')),
      );
      // Writing once more stays with it.
      expect(answer.answersFrom, expected);
      await talk.close();
    }
    // The own address is nobody who gets a copy.
    final talk = await from('b');
    final asked = talk.mails.last;
    expect([for (final one in asked.others) one.address], ['c@example.net']);
    await talk.answer(
      asked.id,
      'Me',
      to: asked.answersTo!.address,
      from: 'anna@example.org',
    );
    expect(talk.mails.first.from?.address, 'anna@example.org');
  });

  test('what was sent stays when the address goes', () async {
    await begin(const [Letter(from: 'a@example.net', id: '1@x')]);
    await desk.saveAlias(account, shop);
    final id = await desk.write(
      accountId: account,
      to: ['ben@example.net'],
      subject: 'Order',
      text: 'Hello',
      from: 'shop@example.org',
    );
    await desk.removeAlias(account, now().aliases.single.id);
    await desk.readNow();
    expect(now().addresses, ['anna@example.org']);
    final talk = await desk.openTalk(id);
    expect(talk.mails.single.isOwn, isTrue);
    expect(talk.mails.single.answersFrom, 'anna@example.org');
    expect(
      desk.talks.map((talk) => talk.address),
      isNot(contains('shop@example.org')),
    );
    // The same address again is the same one.
    await desk.saveAlias(
      account,
      const OwnMailAddress(address: 'shop@Example.org', name: 'Again'),
    );
    expect(now().aliases.single.name, 'Again');
    expect(talk.talk, isNotNull);
  });

  const hidden = Letter(
    from: 'Hut <news_at_hut_example_org_24abcdefgh1998_1dc45c31@icloud.com>',
    to: 'Hide My Email <dusty.kiwi_0x@icloud.com>',
    id: 'h1@x',
  );

  test('a hidden address is proposed, and never used by itself', () async {
    await begin(const [
      hidden,
      // Its sender is not behind the relay, so Apple has not passed it on.
      Letter(
        from: 'x@example.net',
        to: 'Hide My Email <bait_0x@icloud.com>',
        id: 'h2@x',
      ),
      Letter(from: 'y@example.net', to: 'Anna <other@icloud.com>', id: 'h3@x'),
    ], host: 'imap.mail.me.com');
    expect(await desk.proposedAliases(account), ['dusty.kiwi_0x@icloud.com']);
    expect(now().aliases, isEmpty);
    final talk = await desk.openTalk(
      desk.talks.firstWhere((one) => one.address.contains('_at_')).id,
    );
    expect(talk.mails.single.answersFrom, 'anna@example.org');
    await desk.saveAlias(
      account,
      const OwnMailAddress(address: 'dusty.kiwi_0x@icloud.com'),
    );
    expect(await desk.proposedAliases(account), isEmpty);
  });

  for (final host in ['imap.example.org', 'imap.gmail.com']) {
    test('none is proposed at $host: nobody could write from it', () async {
      await begin(const [hidden], host: host);
      expect(await desk.proposedAliases(account), isEmpty);
    });
  }

  group('with servers:', () {
    setUp(() async {
      storage = await MailStorage.temporary();
      addTearDown(storage.dispose);
    });

    Future<String> write(
      MailSettings Function(String user) at,
      String to,
    ) async {
      final user = someone('from');
      desk = await openDesk(storage);
      addTearDown(desk.close);
      account = (await desk.addAccount(
        confirmed: typedHere,
        address: user,
        password: password,
        settings: at(user),
      )).id;
      await desk.saveAlias(account, shop);
      return desk.write(
        accountId: account,
        to: [to],
        subject: 'Order',
        text: 'Hello',
        from: 'shop@example.org',
      );
    }

    test('it arrives from there', () async {
      final to = someone('to');
      await write(settingsOf, to);
      await comes('it', () async => (await stateOf(to, 'INBOX')).length == 1);
      final reader = await imap(to);
      await reader.select('INBOX');
      final mail = utf8.decode((await reader.wholeMail(1))!);
      reader.close();
      expect(mail, contains('Return-Path: <shop@example.org>'));
      expect(mail, contains('<shop@example.org>'));
    });

    for (final (moment, script) in [
      (
        'at once',
        [
          ['^MAIL', '550 no\r\n'],
        ],
      ),
      (
        'after the recipient',
        [
          [
            '^RCPT',
            '553 5.7.1 <shop@example.org>: Sender address rejected: '
                'not owned by user anna\r\n',
          ],
        ],
      ),
      (
        'after the mail',
        [
          [r'^\.$', '554 5.2.252 SendAsDenied; anna not allowed\r\n'],
        ],
      ),
    ]) {
      test('a server that refuses it $moment is understood', () async {
        final made = await Fault.open({
          'greeting': '220 hello\r\n',
          'script': [
            ['^EHLO', '250-example.org\r\n250 AUTH PLAIN\r\n'],
            ['^AUTH', '235 fine\r\n'],
            ...script,
            ['^(MAIL|RCPT|RSET)', '250 fine\r\n'],
            ['^DATA', '354 go on\r\n'],
          ],
        });
        addTearDown(made.shut);
        final id = await write(
          (user) => settingsOf(user, outgoing: serverAt(made.port)),
          'ben@example.net',
        );
        final talk = await desk.openTalk(id);
        await comes(
          'not sent',
          () => talk.mails.single.sending == MailSendState.notSent,
        );
        expect(talk.mails.single.sendingProblem, MailFailure.senderRefused);
      });
    }
  }, skip: noServers);
}
