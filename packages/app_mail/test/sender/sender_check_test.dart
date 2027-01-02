// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/body_reader.dart' show readHeadOnly;
import 'package:app_mail_native/app_mail_native.dart'
    show TxtAnswer, noTxtAnswer;
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/signed.dart';
import '../support/waiting.dart';

typedef Why = VerdictReason;

void main() {
  late MailStorage storage;
  late MailStore store;
  late MailAccount account;
  late MailBox box;
  late SenderCheck check;
  late int inbox, sent, junk;
  late List<String> asked;
  late TxtAnswer Function(String name) server;
  var now = start;
  var uid = 0;

  setUp(() async {
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    now = start.add(const Duration(hours: 1));
    uid = 0;
    store = await storage.openStore(now: () => now);
    addTearDown(store.close);
    account = await store.addAccount(inventedAccount('bert'));
    box = await store.box(account.id);
    await box.saveIdentity(
      MailIdentity(address: 'bert@example.com', name: 'Bert Tal'),
    );
    inbox = await box.folder('INBOX');
    sent = await box.folder('Sent', role: FolderRole.sent);
    junk = await box.folder('Junk', role: FolderRole.junk);
    asked = [];
    server = honestServer;
    check = SenderCheck(
      box,
      () async => account,
      keys: KeyRecords(
        ask: (name, {required limit}) {
          asked.add(name);
          return (answer: Future.value(server(name)), done: Future.value());
        },
        now: () => now,
      ),
      now: () => now,
    );
  });

  /// Lets [mail] arrive, and with [isWhole] its text as well.
  Future<int> arrive(
    String mail, {
    int? folder,
    bool isWhole = true,
    DateTime? received,
    MailFlags flags = MailFlags.none,
  }) async {
    final raw = latin1.encode('Received: id ${++uid}\r\n$mail');
    final end = latin1.decode(raw).indexOf('\r\n\r\n') + 4;
    final head = Uint8List.sublistView(raw, 0, end);
    await box.arrive(folder ?? inbox, {
      uid: readHeadOnly(head)!
          .toNewMail(head: head, size: raw.length, received: received ?? start),
    }, flags: flags);
    final id = (await box.allMails()).last.id;
    if (isWhole) await box.saveRaw(id, Stream.value(raw));
    return id;
  }

  Future<int> write(String to, {String from = 'bert@example.com'}) => arrive(
    'From: $from\r\nTo: $to\r\nSubject: a\r\n\r\n',
    folder: sent,
    isWhole: false,
  );

  Future<SenderVerdict> verdictOf(
    int id, [
    CheckOccasion occasion = CheckOccasion.arrival,
  ]) async {
    final (:end, :verdict) = await check.check(id, occasion);
    expect(end, CheckEnd.judged);
    expect((await box.mail(id))!.verdict, verdict);
    return verdict!;
  }

  final good = signedMails['good']!;

  test('a verdict is stored with its reasons, once', () async {
    final id = await arrive(good);
    expect((await box.mail(id))!.senderMark, SenderMark.notChecked);
    final verdict = await verdictOf(id);
    expect(
      (verdict.result, verdict.basis, verdict.domain, verdict.wasAskedFor),
      (VerdictResult.verified, VerdictBasis.ownCheck, 'example.org', false),
    );
    expect(verdict.covered, containsAll(['from', 'subject']));
    expect(verdict.coversUnsubscribe, isFalse);
    expect((await box.mail(id))!.senderMark, SenderMark.none);
    await verdictOf(id);
    await verdictOf(id, CheckOccasion.opening);
    expect(asked, ['s2048._domainkey.example.org.']);

    final other = await arrive('From: a@example.org\r\n\r\n');
    expect((await verdictOf(other)).reasons, [Why.noProof]);
    expect((await box.mail(other))!.senderMark, SenderMark.notConfirmed);
    expect(await box.checks.due(now), isEmpty);

    final way = await arrive(signedMails['a way out']!);
    expect((await verdictOf(way)).coversUnsubscribe, isTrue);
    final open = await arrive(signedMails['a way out, open']!);
    expect((await verdictOf(open)).coversUnsubscribe, isFalse);
  });

  group('who may be asked', () {
    test('on arrival by itself, unless the account says no', () async {
      final id = await arrive(good);
      account = MailAccount(
        id: account.id,
        address: account.address,
        userName: account.userName,
        incoming: account.incoming,
        outgoing: account.outgoing,
        checksSenders: false,
      );
      expect(await check.check(id, CheckOccasion.arrival), (
        end: CheckEnd.waitsForUser,
        verdict: null,
      ));
      expect(asked, isEmpty);
      expect(await box.checks.due(now), isEmpty, reason: 'it rests');
      expect((await verdictOf(id, CheckOccasion.request)).wasAskedFor, isTrue);
      expect(asked, hasLength(1));
    });

    test('not for mails that were there long before', () async {
      final id = await arrive(
        good,
        received: now.subtract(const Duration(days: 8)),
      );
      final (:end, verdict: _) = await check.check(id, CheckOccasion.arrival);
      expect(end, CheckEnd.waitsForUser);
      expect(asked, isEmpty);
    });

    test('on opening only for somebody the user has written to', () async {
      final id = await arrive(
        good,
        received: now.subtract(const Duration(days: 8)),
      );
      final (:end, verdict: _) = await check.check(id, CheckOccasion.opening);
      expect(end, CheckEnd.waitsForUser);
      expect(asked, isEmpty);
      // Somebody else who claims to be the user does not open the door.
      await arrive('From: bert@example.com\r\nTo: anna@example.org\r\n\r\n');
      expect(await box.checks.hasWrittenTo('anna@example.org'), isFalse);
      await write('Anna <ANNA@example.org>');
      expect(await box.checks.hasWrittenTo('anna@example.org'), isTrue);
      final verdict = await verdictOf(id, CheckOccasion.opening);
      expect(verdict.result, VerdictResult.verified);
      expect(asked, hasLength(1));
    });

    test('on arrival also where somebody has opened the mail before', () async {
      final id = await arrive(good);
      // That it was opened is no reason to ask, and none not to.
      final (:end, verdict: _) = await check.check(id, CheckOccasion.opening);
      expect(end, CheckEnd.waitsForUser);
      expect(asked, isEmpty);
      expect(await box.checks.due(now), [id]);
      await check.checkDue();
      expect((await box.mail(id))!.senderMark, SenderMark.none);
      expect(asked, hasLength(1));
    });

    test('never for the spam folder, whoever presses', () async {
      final id = await arrive(good, folder: junk);
      final marked = await arrive(
        good,
        flags: MailFlags(const [MailFlag.junk]),
      );
      final moved = await arrive(good);
      await box.enqueue([(moved, MoveWork(from: inbox, to: junk))]);
      await write('anna@example.org');
      for (final mail in [id, marked, moved]) {
        for (final occasion in CheckOccasion.values) {
          expect(await check.check(mail, occasion), (
            end: CheckEnd.isSpam,
            verdict: null,
          ));
        }
      }
      expect(asked, isEmpty);
      expect(await box.checks.due(now), isNot(contains(id)));
      // What the provider says needs no question.
      account = _trusting(account);
      final spam = await arrive(
        taken(
          'From: a@example.org\r\n\r\n',
          'dmarc=fail (p=REJECT) header.from=example.org',
        ),
        folder: junk,
      );
      expect((await verdictOf(spam)).result, VerdictResult.failed);
      expect(asked, isEmpty);
    });

    test('nobody for a mail that no answer could confirm', () async {
      await write('Anna Berg <anna@example.org>');
      for (final name in ['a known name', 'digit for a letter', 'rn for m']) {
        await verdictOf(
          await arrive(signedMails[name]!),
          CheckOccasion.request,
        );
      }
      expect(asked, isEmpty);
    });
  });

  test('without the text the mail waits for it', () async {
    final raw = latin1.encode('Received: id 1\r\n$good');
    final id = await arrive(good, isWhole: false);
    expect(await check.checkDue(), {id});
    expect(await box.checks.due(now), isEmpty);
    await box.saveRaw(id, Stream.value(raw));
    expect(await box.checks.due(now), [id]);
    expect(await check.checkDue(), isEmpty);
    expect((await box.mail(id))!.verdict!.result, VerdictResult.verified);
  });

  test('a silent name server is asked again, less and less often', () async {
    server = (_) => noTxtAnswer;
    final id = await arrive(good);
    expect((await verdictOf(id)).reasons, [Why.noAnswer]);
    expect(await box.checks.due(now), isEmpty);
    var questions = 1;
    while (true) {
      now = now.add(const Duration(minutes: 61));
      if ((await box.checks.due(now)).isEmpty) {
        if (now.difference(start) > const Duration(days: 9)) break;
        continue;
      }
      await verdictOf(id);
      questions++;
    }
    expect(asked, hasLength(questions));
    expect(questions, inInclusiveRange(5, 12));

    server = honestServer;
    final verdict = await verdictOf(id, CheckOccasion.request);
    expect(verdict.result, VerdictResult.verified);
    // What was confirmed stays so.
    server = (_) => noTxtAnswer;
    now = now.add(const Duration(days: 1));
    expect(await verdictOf(id, CheckOccasion.request), verdict);
  });

  test('a slow look by itself does not replace what came meanwhile', () async {
    final id = await arrive(good);
    final answer = Completer<TxtAnswer>();
    final slow = SenderCheck(
      box,
      () async => account,
      keys: KeyRecords(
        ask: (name, {required limit}) {
          asked.add(name);
          return (answer: answer.future, done: Future.value());
        },
        now: () => now,
      ),
      now: () => now,
    );
    final arrival = slow.check(id, CheckOccasion.arrival);
    await comes('it asks', () async => asked.isNotEmpty);
    now = now.add(const Duration(seconds: 5));
    final own = await verdictOf(id, CheckOccasion.request);
    expect(own.result, VerdictResult.verified);
    // The network says that there is no key.
    answer.complete(noTxtAnswer);
    final (:end, :verdict) = await arrival;
    expect((end, verdict), (CheckEnd.judged, own));
    expect((await box.mail(id))!.verdict, own);
  });

  test('a network that says "none" to everything is not believed', () async {
    server = (_) => noTxt;
    final id = await arrive(good);
    expect((await verdictOf(id)).reasons, [Why.noKey]);
    expect(await box.checks.due(now), isEmpty);
    now = now.add(const Duration(hours: 3));
    expect(await box.checks.due(now), [id]);
    server = honestServer;
    expect((await verdictOf(id)).result, VerdictResult.verified);
  });

  test('mails that nobody can look at do not keep others waiting', () async {
    final last = await arrive(good, received: start);
    for (var i = 0; i < 120; i++) {
      final received = start.add(Duration(minutes: 1 + i));
      final id = await arrive(
        good,
        received: received,
        flags: MailFlags(i.isEven ? const [MailFlag.junk] : const []),
      );
      if (i.isEven) {
        expect(await box.checks.due(now), isNot(contains(id)));
        continue;
      }
      // It lies in both folders.
      final head = (await box.head(id))!;
      await box.arrive(junk, {
        uid: readHeadOnly(head)!.toNewMail(
          head: head,
          size: (await box.mail(id))!.size,
          received: received,
        ),
      });
      expect(await box.placesOf(id), hasLength(2));
    }
    await check.checkDue();
    expect((await box.mail(last))!.verdict?.result, VerdictResult.verified);
    expect(asked, hasLength(1));
  });

  test('those that say they are from the user are looked at first', () async {
    final a = await arrive(good);
    final own = await arrive('From: Bert@example.com\r\nTo: a@b.org\r\n\r\n');
    final b = await arrive(good, received: start.add(const Duration(hours: 1)));
    expect(await box.checks.due(now), [own, b, a]);
    expect((await verdictOf(own)).reasons, [Why.noProof, Why.saysItIsYou]);
    // His own do not need it.
    final mine = await write('anna@example.org');
    expect(await box.checks.due(now), isNot(contains(mine)));
    expect((await box.mail(mine))!.senderMark, SenderMark.none);
    expect(await check.check(mine, CheckOccasion.request), (
      end: CheckEnd.isFromUser,
      verdict: null,
    ));
    // What others have put into the folder is not the user's.
    final foreign = await write('x@example.net', from: 'eve@example.net');
    expect((await box.mail(foreign))!.wasSent, isFalse);
    expect(await box.checks.hasWrittenTo('x@example.net'), isFalse);
  });

  group('names', () {
    test('of somebody the user knows, at another address', () async {
      final id = await arrive(signedMails['a known name']!);
      expect((await verdictOf(id)).result, VerdictResult.verified);
      await write('"Berg, Anna" <anna@example.org>');
      final other = await arrive(signedMails['a known name']!);
      final verdict = await verdictOf(other);
      expect(verdict.result, VerdictResult.unverified);
      expect(verdict.reasons, [Why.knownName]);
      // Once the user has written there, both are known.
      await write('Anna Berg <anna.berg@example.net>');
      expect((await box.mail(other))!.verdict, isNull);
      expect(await box.checks.due(now), [other]);
      expect((await verdictOf(other)).result, VerdictResult.verified);
    });

    test('of offices, which every company has, say nothing', () async {
      await write('Support <support@example.org>');
      await write('No-Reply <noreply@example.org>');
      for (final name in ['Support', 'SUPPORT', 'no reply']) {
        expect(
          await box.checks.oddNames(MailAddress.of('x@example.net', name)!),
          isEmpty,
          reason: name,
        );
      }
      await write('Support Anna <anna@example.org>');
      expect(
        await box.checks.oddNames(
          MailAddress.of('x@example.net', 'Anna, Support')!,
        ),
        {Why.knownName},
      );
    });

    test('also if the provider has confirmed the domain', () async {
      account = _trusting(account);
      await write('Anna Berg <anna@example.org>');
      final verdict = await verdictOf(
        await arrive(
          taken(
            'From: Anna Berg <x@example.net>\r\n\r\n',
            'dmarc=pass header.from=example.net',
          ),
        ),
      );
      expect(verdict.result, VerdictResult.unverified);
      expect(verdict.basis, VerdictBasis.providerHeader);
      expect(verdict.reasons, [Why.knownName]);
    });

    test('in every way that looks the same', () async {
      await write('Anna Paul <anna@example.org>');
      Future<Set<Why>> odd(String name, [String at = 'x@example.net']) =>
          box.checks.oddNames(MailAddress.of(at, name)!);
      for (final name in [
        'Anna Paul', 'ANNA PAUL', 'Paul, Anna', 'anna.paul', 'Anna  Pau1', //
        'Ann\u0430 Paul', 'Anna PauI', 'Anna\u200B Paul', '"Anna Paul"',
      ]) {
        expect(await odd(name), {Why.knownName}, reason: name);
      }
      for (final name in ['Anna', 'Paul', 'Anna Pauli', '', 'Al']) {
        expect(await odd(name), isEmpty, reason: name);
      }
      expect(await odd('Anna Paul', 'info@example.org'), isEmpty);
      expect(await odd('Anna Paul', 'anna@example.org'), isEmpty);
      expect(await odd('Bert Tal'), {Why.knownName}, reason: 'the user');
      expect(await odd('Bert Tal', 'bert@example.com'), isEmpty);
    });

    test(
      'at the same provider of personal mail are different people',
      () async {
        await write('Anna Paul <anna@gmail.com>');
        expect(
          await box.checks.oddNames(
            MailAddress.of('eve@gmail.com', 'Anna Paul')!,
          ),
          {Why.knownName},
        );
      },
    );

    test('of domains that look like known ones', () async {
      await write('anna@example.org');
      Future<Set<Why>> odd(String domain) =>
          box.checks.oddNames(MailAddress.of('x@$domain')!);
      for (final domain in [
        'examp1e.org', 'exarnple.org', 'xn--exmple-4nf.org', //
        'mail.examp1e.org', 'example.org.example.net',
        'example.org.mail.example.net', 'examp1e.org.example.net',
        // The user's own.
        'exarnple.com',
      ]) {
        expect(await odd(domain), {Why.lookalikeDomain}, reason: domain);
      }
      for (final domain in [
        'example.org', 'mail.example.org', 'example.net', 'example.com', //
        'examples.org',
      ]) {
        expect(await odd(domain), isEmpty, reason: domain);
      }
      for (final name in ['digit for a letter', 'domain in a longer one']) {
        final verdict = await verdictOf(await arrive(signedMails[name]!));
        expect(verdict.result, VerdictResult.unverified);
        expect(verdict.reasons, [Why.lookalikeDomain], reason: name);
      }
    });

    test('are forgotten with the mail', () async {
      final id = await write('Anna Paul <anna@example.org>');
      await box.applyNews(
        FolderNews(folderId: sent, uidValidity: 1, gone: [(1, 99)]),
      );
      await box.folder('INBOX');
      for (final folder in await box.folders()) {
        await box.applyNews(
          FolderNews(folderId: folder.id, uidValidity: 1, uidNext: 100),
        );
      }
      await box.forgetLost(now.add(const Duration(days: 1)));
      expect(await box.mail(id), isNull);
      expect(await box.checks.hasWrittenTo('anna@example.org'), isFalse);
    });
  });

  test('a mail the user sends from here makes its people known', () async {
    final raw = utf8.encode(
      'From: bert@example.com\r\nTo: anna@example.org\r\n\r\nHi\r\n',
    );
    final head = Uint8List.sublistView(raw, 0, raw.length - 4);
    final (:mailId, entryId: _) = await box.send(
      readHeadOnly(head)!
          .toNewMail(head: head, size: raw.length, received: start),
      Stream.value(raw),
      SendWork(sender: 'bert@example.com', recipients: ['anna@example.org']),
    );
    expect((await box.mail(mailId))!.wasSent, isTrue);
    expect(await box.checks.hasWrittenTo('anna@example.org'), isTrue);
  });

  test(
    'a folder that becomes the one for sent mails counts from then on',
    () async {
      final other = await box.folder('Gesendet');
      await arrive(
        'From: bert@example.com\r\nTo: anna@example.org\r\n\r\n',
        folder: other,
      );
      expect(await box.checks.hasWrittenTo('anna@example.org'), isFalse);
      await box.chooseRole(other, FolderRole.sent);
      expect(await box.checks.hasWrittenTo('anna@example.org'), isTrue);
    },
  );

  test('a new address of the user makes older mails his', () async {
    await write('anna@example.org', from: 'b.tal@example.com');
    expect(await box.checks.hasWrittenTo('anna@example.org'), isFalse);
    await box.saveIdentity(MailIdentity(address: 'b.tal@example.com'));
    expect(await box.checks.hasWrittenTo('anna@example.org'), isTrue);
  });

  test('verdicts by a server go when nobody trusts it any more', () async {
    account = _trusting(account);
    final byHeader = await arrive(
      taken(
        'From: a@example.org\r\n\r\n',
        'dmarc=pass header.from=example.org',
      ),
    );
    // The place is wrong in this test: `arrive` puts a line above.
    expect((await verdictOf(byHeader)).result, VerdictResult.verified);
    final own = await arrive(good);
    await verdictOf(own);
    account = await store.accounts().then((all) => all.single);
    await box.checks.forgetVerdicts();
    expect((await box.mail(byHeader))!.verdict, isNull);
    expect((await box.mail(own))!.verdict!.result, VerdictResult.verified);
    expect((await verdictOf(byHeader)).reasons, [Why.noProof]);
  });

  test(
    'one mail that cannot be checked does not keep the others away',
    () async {
      final others = [await arrive('From: a@example.org\r\n\r\n')];
      final bad = await arrive(good);
      others.add(await arrive('From: b@example.org\r\n\r\n'));
      server = (_) => throw StateError('invented');
      await check.checkDue();
      for (final id in others) {
        expect((await box.mail(id))!.verdict, isNotNull);
      }
      // It has another turn in the next round.
      expect((await box.mail(bad))!.verdict, isNull);
      expect(await box.checks.due(now), [bad]);
    },
  );

  test('a server is proposed from the mails that are here', () async {
    account = MailAccount(
      id: account.id,
      address: account.address,
      userName: account.userName,
      incoming: MailServer(
        host: 'imap.example.com',
        port: 993,
        security: TransportSecurity.tls,
      ),
      outgoing: account.outgoing,
    );
    expect(await check.proposal(), isNull);
    for (var i = 0; i < 12; i++) {
      await arrive(
        taken('From: a@shop$i.org\r\n\r\n', 'dkim=none'),
        isWhole: false,
      );
    }
    final proposal = (await check.proposal())!;
    expect(proposal.isOfProvider, isTrue);
    expect(proposal.server, TrustedServer('mx.example.com', receivedAbove: 1));
    account = _trusting(account);
    expect(await check.proposal(), isNull);
  });

  test('a mail that is gone, or a store that is closed', () async {
    expect(await check.check(99, CheckOccasion.arrival), (
      end: CheckEnd.isGone,
      verdict: null,
    ));
    await store.close();
    await expectLater(check.checkDue(), throwsA(isA<Exception>()));
  });

  test('only a confirmed mail is without a mark in its conversation', () async {
    await write('Anna <anna@example.org>');
    final real = await arrive(good);
    final forged = await arrive('From: anna@example.org\r\n\r\n');
    final talk = (await box.conversations.withPerson('anna@example.org'))!;
    Future<Map<int, SenderMark>> marks() async => {
      for (final one in (await box.conversations.mails(talk.id)).mails)
        if (!one.isOwn) one.mail.id: one.mail.senderMark,
    };
    expect(await marks(), {
      real: SenderMark.notChecked,
      forged: SenderMark.notChecked,
    });
    await check.checkDue();
    expect(await marks(), {
      real: SenderMark.none,
      forged: SenderMark.notConfirmed,
    });
    account = _trusting(account);
    final refused = await arrive(
      taken(
        'From: anna@example.org\r\n\r\n',
        'dmarc=fail (p=REJECT) header.from=example.org',
      ),
    );
    await check.checkDue();
    expect((await marks()).keys, isNot(contains(refused)));
    expect((await box.mail(refused))!.senderMark, SenderMark.isFalse);
  });
}

/// Every mail of these tests has one `Received` above, by `arrive`.
MailAccount _trusting(MailAccount account) => MailAccount(
  id: account.id,
  address: account.address,
  userName: account.userName,
  incoming: account.incoming,
  outgoing: account.outgoing,
  trustedServers: [TrustedServer('mx.example.com', receivedAbove: 1)],
);
