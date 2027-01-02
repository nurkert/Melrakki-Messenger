// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The question whose notes about senders count: when it is asked, and what
// becomes of the mails after each answer. Without a server, but for the last
// group: the account has no password, so its line never connects.
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/body_reader.dart' show readHeadOnly;
import 'package:app_mail/src/desk/vault_mail_desk.dart' show HeldAccount;
import 'package:test/test.dart';

import '../support/invented.dart' hide inventedMail;
import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/signed.dart';
import '../support/waiting.dart';

const _pass = 'spf=pass smtp.mailfrom=a@';

/// A mail of a shop of its own, as `mx.example.com` has taken it.
String _shop(int i, {String server = 'mx.example.com', String more = ''}) =>
    'Authentication-Results: $server; ${_pass}shop$i.org; '
    'dmarc=pass header.from=shop$i.org\r\n'
    'Received: from a by mx.example.com id $i\r\n$more'
    'From: Shop $i <a@shop$i.org>\r\nTo: bert@example.com\r\n'
    'Subject: shop $i\r\n\r\nHello\r\n';

void main() {
  late MailStorage storage;
  late VaultMailDesk desk;
  late List<String> asked;
  late DateTime now;
  var uid = 0;

  Future<void> openDeskHere() async => desk = await VaultMailDesk.open(
    databases: storage,
    profile: const PersonalProfile(),
    keys: KeyRecords(
      ask: (name, {required limit}) {
        asked.add(name);
        return (
          answer: Future.value(honestServer(name)),
          done: Future<void>.value(),
        );
      },
      now: () => now,
    ),
    now: () => now,
  );

  MailBox box() => desk.boxOf(desk.accounts.single.id);
  HeldAccount held() => desk.held.single;
  MailChecker? checker() => desk.accounts.single.checker;

  Future<int> arrive(String mail, {DateTime? received}) async {
    final raw = latin1.encode(mail);
    final end = mail.indexOf('\r\n\r\n') + 4;
    final head = Uint8List.sublistView(raw, 0, end);
    final inbox = (await box().folders()).singleWhere((f) => f.path == 'INBOX');
    await box().arrive(inbox.id, {
      ++uid: readHeadOnly(head)!
          .toNewMail(head: head, size: raw.length, received: received ?? start),
    });
    final id = (await box().allMails()).last.id;
    await box().saveRaw(id, Stream.value(raw));
    return id;
  }

  /// As the line does it whenever it has looked for mails.
  Future<void> look() async {
    await held().seekChecker(now);
    await held().check.checkDue();
  }

  Future<SenderMark> markOf(int id) async => (await box().mail(id))!.senderMark;

  Future<void> answer(CheckerAnswer answer) async {
    await desk.answerChecker(
      desk.accounts.single.id,
      checker()!.server,
      answer,
    );
    await held().forgetOld();
  }

  setUp(() async {
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    now = start.add(const Duration(hours: 1));
    asked = [];
    uid = 0;
    final store = await storage.openStore(now: () => now);
    final account = await store.addAccount(
      MailAccount(
        address: 'bert@example.com',
        userName: 'bert',
        incoming: MailServer(
          host: 'imap.example.com',
          port: 993,
          security: TransportSecurity.tls,
        ),
        outgoing: inventedAccount().outgoing,
      ),
    );
    final mails = await store.box(account.id);
    await mails.saveIdentity(MailIdentity(address: 'bert@example.com'));
    await mails.folder('INBOX', role: FolderRole.inbox);
    await store.close();
    await storage.closeAll();
    await openDeskHere();
    addTearDown(() => desk.close());
  });

  Future<List<int>> shops([int count = 12]) async => [
    for (var i = 0; i < count; i++) await arrive(_shop(i)),
  ];

  test('nothing is trusted without a yes, and a yes confirms what rested '
      'without asking for keys', () async {
    final all = await shops();
    // Long here, and signed: its name server would hear of it now.
    final old = await arrive(
      signedMails['good']!,
      received: now.subtract(const Duration(days: 40)),
    );
    final oldShop = await arrive(
      _shop(50),
      received: now.subtract(const Duration(days: 40)),
    );
    await look();
    expect(
      checker(),
      const MailChecker('mx.example.com', isOfProvider: true, asks: true),
    );
    expect(held().account.trustedServers, isEmpty);
    for (final id in [...all, oldShop]) {
      expect(await markOf(id), SenderMark.notConfirmed);
    }
    expect(await markOf(old), SenderMark.notChecked);

    await answer(CheckerAnswer.yes);
    await look();
    expect(
      checker(),
      const MailChecker('mx.example.com', isOfProvider: true, isTrusted: true),
    );
    for (final id in [...all, oldShop]) {
      expect(await markOf(id), SenderMark.none);
      expect(
        (await box().mail(id))!.verdict!.basis,
        VerdictBasis.providerHeader,
      );
    }
    expect(await markOf(old), SenderMark.notChecked);
    expect(asked, isEmpty);
    expect(held().account.hasOldVerdicts, isFalse);
  });

  test(
    'a mail that rested without a verdict is looked at after a yes',
    () async {
      await shops();
      // Signed and long here, so nobody was asked for its key.
      final id = await arrive(
        taken(
          signedMails['good']!,
          '${_pass}example.org; dmarc=pass header.from=example.org',
        ),
        received: now.subtract(const Duration(days: 40)),
      );
      await look();
      expect((await box().mail(id))!.verdict, isNull);
      expect(await box().checks.due(now), isEmpty);
      await answer(CheckerAnswer.yes);
      await look();
      expect(
        (await box().mail(id))!.verdict?.basis,
        VerdictBasis.providerHeader,
      );
      expect(await markOf(id), SenderMark.none);
      expect(asked, isEmpty);
    },
  );

  test('a no holds, also over a restart, until another name comes', () async {
    await shops();
    await look();
    await answer(CheckerAnswer.no);
    expect(checker()!.asks, isFalse);
    // Later is no way back to the question.
    await answer(CheckerAnswer.later);
    await desk.close();
    await storage.closeAll();
    await openDeskHere();
    now = now.add(const Duration(days: 300));
    await look();
    expect(checker(), const MailChecker('mx.example.com', isOfProvider: true));

    for (var i = 100; i < 280; i++) {
      await arrive(
        _shop(i, server: 'in.example.net'),
        received: start.add(const Duration(days: 2)),
      );
    }
    now = now.add(const Duration(hours: 2));
    await look();
    expect(
      checker(),
      const MailChecker('in.example.net', isOfProvider: false, asks: true),
    );
    // Somebody can change his mind.
    await answer(CheckerAnswer.yes);
    expect(checker()!.isTrusted, isTrue);
  });

  test(
    'only what the server got last counts, and nothing of the user',
    () async {
      final inbox = (await box().folders()).single;
      Future<void> come(
        int count,
        DateTime received,
        String Function(int i) mail,
      ) => box().arrive(inbox.id, {
        for (var i = 0; i < count; i++)
          ++uid: () {
            final text = mail(i);
            final head = latin1.encode(
              text.substring(0, text.indexOf('\r\n\r\n') + 4),
            );
            return readHeadOnly(head)!
                .toNewMail(head: head, size: text.length, received: received);
          }(),
      });
      await come(180, start, _shop);
      // From elsewhere, and only here later than the others.
      await come(
        100,
        start.subtract(const Duration(days: 60)),
        (i) => 'From: a@old$i.org\r\nSubject: $i\r\n\r\n',
      );
      await come(
        60,
        start.add(const Duration(minutes: 1)),
        (i) => 'From: bert@example.com\r\nSubject: $i\r\n\r\n',
      );
      // The line may have looked in between.
      await held().seekChecker(now, isNew: true);
      expect(checker()?.server, 'mx.example.com');
    },
  );

  test('"later" asks again after a week', () async {
    await shops();
    await look();
    await answer(CheckerAnswer.later);
    expect(checker()!.asks, isFalse);
    now = now.add(const Duration(days: 6));
    expect(checker()!.asks, isFalse);
    now = now.add(const Duration(days: 1));
    expect(checker()!.asks, isTrue);
  });

  test('what is taken back confirms nothing any more', () async {
    final [id, ...] = await shops();
    await look();
    await answer(CheckerAnswer.yes);
    await look();
    expect(await markOf(id), SenderMark.none);
    await answer(CheckerAnswer.no);
    expect(checker(), const MailChecker('mx.example.com', isOfProvider: true));
    expect(await markOf(id), SenderMark.notChecked);
    await look();
    expect(await markOf(id), SenderMark.notConfirmed);
  });

  test('whoever is stopped between the answer and the mails goes on when the '
      'vault opens', () async {
    final [id, ...] = await shops();
    await look();
    await answer(CheckerAnswer.yes);
    await look();
    // As if the app had ended right after the account was written.
    await held().save((now) => now.withoutTrustIn('mx.example.com'));
    expect(await markOf(id), SenderMark.none);
    await desk.close();
    await storage.closeAll();
    await openDeskHere();
    await comes('the old words go', () => !held().account.hasOldVerdicts);
    expect(await markOf(id), SenderMark.notChecked);
    expect(held().account.hasOldVerdicts, isFalse);
  });

  test('forged notes confirm nothing after a yes', () async {
    await shops();
    await look();
    await answer(CheckerAnswer.yes);
    const says = '${_pass}example.org; dmarc=pass header.from=example.org\r\n';
    const from = 'From: a@example.org\r\n\r\nHello\r\n';
    const taken = 'Received: from a by mx.example.com id 9\r\n';
    for (final (what, mail) in [
      (
        'below the place of the provider',
        '${taken}Authentication-Results: mx.example.com; $says$from',
      ),
      (
        'the name twice',
        'Authentication-Results: mx.example.com; dkim=none\r\n$taken'
            'Authentication-Results: mx.example.com; $says$from',
      ),
      (
        'in capitals, below another server',
        'Authentication-Results: in.example.net; dkim=none\r\n$taken'
            'Authentication-Results: MX.EXAMPLE.COM; $says$from',
      ),
      (
        'a name that looks alike',
        'Authentication-Results: mx.examp1e.com; $says$taken$from',
      ),
      (
        'a name that begins like it',
        'Authentication-Results: mx.example.com.example.net; $says$taken$from',
      ),
    ]) {
      final id = await arrive(mail);
      await look();
      expect(await markOf(id), SenderMark.notConfirmed, reason: what);
    }
    // The same with the name in other capitals, but at its place.
    final real = await arrive(
      'authentication-results: MX.Example.COM; $says$taken$from',
    );
    await look();
    expect(await markOf(real), SenderMark.none);
  });

  test('nobody is asked on arrival once the switch is off, and what rested '
      'is looked at once it is on', () async {
    final account = desk.accounts.single.id;
    expect(desk.accounts.single.asksForKeys, isTrue);
    await desk.askForKeys(account, isOn: false);
    final id = await arrive(signedMails['good']!);
    final old = await arrive(
      signedMails['a way out']!,
      received: now.subtract(const Duration(days: 40)),
    );
    await look();
    expect(asked, isEmpty);
    expect(await markOf(id), SenderMark.notChecked);
    await desk.close();
    await storage.closeAll();
    await openDeskHere();
    expect(desk.accounts.single.asksForKeys, isFalse);
    await desk.askForKeys(account, isOn: true);
    await look();
    expect(await markOf(id), SenderMark.none);
    expect(asked, hasLength(1));
    expect(await markOf(old), SenderMark.notChecked);
  });

  test('an answer to another name than the one that is there is refused, and '
      'one about an account that has gone', () async {
    await shops();
    await look();
    final id = desk.accounts.single.id;
    Future<void> say(String account, String server) =>
        desk.answerChecker(account, server, CheckerAnswer.yes);
    final isGone = throwsA(
      isA<MailException>().having((e) => e.failure, 'why', MailFailure.gone),
    );
    await expectLater(say(id, 'mx.example.net'), isGone);
    await expectLater(say('other', 'mx.example.com'), isGone);
    expect(held().account.trustedServers, isEmpty);
  });

  test('what comes together is all kept', () async {
    await shops();
    await look();
    final id = desk.accounts.single.id;
    await Future.wait([
      desk.rename(id, 'Bert'),
      desk.answerChecker(id, 'mx.example.com', CheckerAnswer.yes),
      desk.rename(id, 'Bert Tal'),
    ]);
    await held().forgetOld();
    await desk.close();
    await storage.closeAll();
    await openDeskHere();
    expect(desk.accounts.single.name, 'Bert Tal');
    expect(checker()!.isTrusted, isTrue);
  });

  group('with a server', () {
    test(
      'the question comes by itself, and a yes takes the marks away',
      () async {
        final storage = await MailStorage.temporary();
        addTearDown(storage.dispose);
        final keys = <String>[];
        final desk = await openDesk(
          storage,
          keys: KeyRecords(
            ask: (name, {required limit}) {
              keys.add(name);
              return (
                answer: Future.value(honestServer(name)),
                done: Future<void>.value(),
              );
            },
          ),
        );
        addTearDown(desk.close);
        final user = someone('bert');
        await deliver(user, [
          for (var i = 0; i < 12; i++) latin1.encode(_shop(i)),
        ]);
        await desk.addAccount(
          confirmed: typedHere,
          address: user,
          password: password,
          settings: settingsOf(user),
        );
        MailChecker? checker() => desk.accounts.single.checker;
        await comes('the question', () => checker()?.asks ?? false);
        expect(checker()!.server, 'mx.example.com');
        expect(checker()!.isOfProvider, isFalse);
        bool all(SenderMark mark) =>
            desk.talks.length == 12 &&
            desk.talks.every((talk) => talk.newest.mark == mark);
        await comes('nobody confirms them', () => all(SenderMark.notConfirmed));
        await desk.answerChecker(
          desk.accounts.single.id,
          'mx.example.com',
          CheckerAnswer.yes,
        );
        await comes('all are confirmed', () => all(SenderMark.none));
        await desk.answerChecker(
          desk.accounts.single.id,
          'mx.example.com',
          CheckerAnswer.no,
        );
        await comes('and not any more', () => all(SenderMark.notConfirmed));
        expect(checker()!.asks, isFalse);
        expect(keys, isEmpty);
      },
    );
  }, skip: noServers);
}
