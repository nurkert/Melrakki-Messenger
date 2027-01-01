// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Who may be unsubscribed from, and what goes out for it. Without any server:
// the account has no password, so its line never connects.
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/body_reader.dart' show readHeadOnly;
import 'package:app_mail/src/unsubscribe/one_click.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import '../support/signed.dart';
import '../support/waiting.dart';

void main() {
  late MailStorage storage;
  late VaultMailDesk desk;
  late String accountId;
  late List<String> keysAsked;
  late List<Uri> clicked;
  late OneClickEnd end;
  var now = start;

  /// Opens the desk with [mails] in the inbox, the first one the oldest.
  Future<OpenMailTalk> open(
    List<String> mails, {
    bool isWhole = true,
    SenderVerdict? verdict,
    MailFlags flags = MailFlags.none,
    Duration undo = const Duration(seconds: 6),
  }) async {
    storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    now = start.add(const Duration(hours: 1));
    keysAsked = [];
    clicked = [];
    end = OneClickEnd.done;
    final store = await storage.openStore(now: () => now);
    final account = await store.addAccount(
      MailAccount(
        address: 'bert@example.com',
        name: 'Bert Tal',
        userName: 'bert',
        incoming: inventedAccount().incoming,
        outgoing: inventedAccount().outgoing,
        // Nothing is asked before a press.
        checksSenders: false,
      ),
    );
    accountId = account.id;
    final box = await store.box(accountId);
    await box.saveIdentity(MailIdentity(address: 'bert@example.com'));
    final inbox = await box.folder('INBOX', role: FolderRole.inbox);
    for (final (i, mail) in mails.indexed) {
      final raw = latin1.encode('Received: id $i\r\n$mail');
      final head = Uint8List.sublistView(
        raw,
        0,
        latin1.decode(raw).indexOf('\r\n\r\n') + 4,
      );
      await box.arrive(inbox, {
        i + 1: readHeadOnly(head)!.toNewMail(
          head: head,
          size: raw.length,
          received: start.add(Duration(minutes: i)),
        ),
      }, flags: flags);
      final id = (await box.allMails()).last.id;
      if (isWhole) await box.saveRaw(id, Stream.value(raw));
      if (verdict != null) await box.saveVerdict(id, verdict);
    }
    await store.close();
    await storage.closeAll();
    desk = await VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
      keys: KeyRecords(
        ask: (name, {required limit}) {
          keysAsked.add(name);
          return (
            answer: Future.value(honestServer(name)),
            done: Future.value(),
          );
        },
        now: () => now,
      ),
      undo: undo,
      now: () => now,
      oneClick: (address) async {
        clicked.add(address);
        return end;
      },
    );
    addTearDown(() => desk.close());
    final talk = await desk.openTalk(desk.talks.single.id);
    return talk;
  }

  SenderVerdict verdictOf(
    VerdictResult result, {
    List<VerdictReason> reasons = const [],
    Iterable<String> covered = const ['from'],
  }) =>
      SenderVerdict(result, reasons: reasons, covered: covered, checked: start);

  String letter({
    String ways =
        '<mailto:leave@lists.example.org?subject=out%207>, '
        '<https://example.org/u>',
    String from = 'Lantern <news@example.org>',
    String to = 'bert@example.com',
    String list = '<news.example.org>',
  }) =>
      'From: $from\r\nTo: $to\r\nSubject: News\r\nList-Id: $list\r\n'
      '${ways.isEmpty ? '' : 'List-Unsubscribe: $ways\r\n'}'
      '\r\nHello\r\n';

  final signed = signedMails['a way out']!;
  final page = Uri.parse('https://example.org/u');
  Matcher failsBy(MailFailure failure) => throwsA(
    isA<MailException>().having((e) => e.failure, 'failure', failure),
  );

  test(
    'a foreign signer is named only if the provider has confirmed it',
    () async {
      for (final (basis, reasons, passedBy) in [
        (
          VerdictBasis.providerHeader,
          [VerdictReason.otherDomain],
          'letters.example.net',
        ),
        // The mail says so itself, and nobody was asked.
        (null, [VerdictReason.otherDomain], null),
        (VerdictBasis.ownCheck, [VerdictReason.otherDomain], null),
        (VerdictBasis.providerHeader, [VerdictReason.changed], null),
      ]) {
        final talk = await open(
          [letter()],
          verdict: SenderVerdict(
            VerdictResult.unverified,
            basis: basis,
            domain: 'letters.example.net',
            reasons: reasons,
            checked: start,
          ),
        );
        expect(talk.mails.single.passedBy, passedBy, reason: '$basis $reasons');
        expect(talk.mails.single.mark, SenderMark.notConfirmed);
      }
    },
  );

  test('a press looks at the sender, and one request is enough', () async {
    final talk = await open([signed]);
    final mail = talk.mails.single;
    expect(mail.subscription, MailSubscription(mail.id));
    expect(desk.talks.single.subscription, mail.subscription);
    expect(keysAsked, isEmpty);

    final offer = await talk.unsubscribeWays(mail.id);
    expect(keysAsked, ['s2048._domainkey.example.org.']);
    expect(offer.doubt, isNull);
    expect(offer.ways, [UnsubscribeByClick(page), UnsubscribeOnPage(page)]);
    expect(clicked, isEmpty);

    expect(await talk.unsubscribe(mail.id, offer.ways.first), isNull);
    expect(clicked, [page]);
    await comes(
      'the date',
      () =>
          talk.mails.single.subscription?.ended?.isAtSameMomentAs(now) ?? false,
    );
    await comes(
      'the date in the list',
      () => desk.talks.single.subscription?.ended != null,
    );
  });

  test('a server that says no changes nothing', () async {
    final talk = await open([signed]);
    final id = talk.mails.single.id;
    final [click, _] = (await talk.unsubscribeWays(id)).ways;
    end = OneClickEnd.refused;
    await expectLater(
      talk.unsubscribe(id, click),
      failsBy(MailFailure.refused),
    );
    end = OneClickEnd.noAnswer;
    await expectLater(
      talk.unsubscribe(id, click),
      failsBy(MailFailure.noConnection),
    );
    final again = await desk.openTalk(talk.talk!.id);
    expect(again.mails.single.subscription!.ended, isNull);
  });

  test('without a signature over both headers there is no request', () async {
    final talk = await open([signedMails['a way out, open']!]);
    final id = talk.mails.single.id;
    expect((await talk.unsubscribeWays(id)).ways, [UnsubscribeOnPage(page)]);
    await expectLater(
      talk.unsubscribe(id, UnsubscribeByClick(page)),
      failsBy(MailFailure.refused),
    );
    expect(clicked, isEmpty);
  });

  test('what the provider has confirmed is looked at as a whole', () async {
    final talk = await open([
      signed,
    ], verdict: verdictOf(VerdictResult.verified, covered: const []));
    final offer = await talk.unsubscribeWays(talk.mails.single.id);
    expect(offer.ways.first, UnsubscribeByClick(page));
  });

  test('a mail goes through the queue and can be taken back', () async {
    final talk = await open([
      letter(),
    ], verdict: verdictOf(VerdictResult.verified));
    final id = talk.mails.single.id;
    final offer = await talk.unsubscribeWays(id);
    const way = UnsubscribeByMail('leave@lists.example.org', subject: 'out 7');
    expect(offer.ways, [way, UnsubscribeOnPage(page)]);
    final step = (await talk.unsubscribe(id, way))!;
    expect(step.until, now.add(const Duration(seconds: 6)));
    await comes(
      'the date',
      () => talk.mails.single.subscription?.ended != null,
    );
    final sent = (await desk.talkWith(accountId, way.address))!.newest;
    expect(
      (sent.subject, sent.sending, sent.isOwn),
      ('out 7', MailSendState.waiting, true),
    );
    expect([for (final one in sent.to) one.address], [way.address]);
    expect(sent.cc, isEmpty);

    await step.takeBack();
    await comes(
      'nothing is left of it',
      () => talk.mails.single.subscription!.ended == null,
    );
    expect(await desk.talkWith(accountId, way.address), isNull);
  });

  test('an answer of the user does not hide the way', () async {
    final talk = await open([
      letter(),
      'From: bert@example.com\r\nTo: news@example.org\r\n'
          'Subject: Re: News\r\n\r\nHm\r\n',
    ], verdict: verdictOf(VerdictResult.verified));
    expect(talk.mails.first.isOwn, isTrue);
    expect(talk.mails.first.subscription, isNull);
    expect(talk.talk!.subscription!.mailId, talk.mails.last.id);
  });

  test('without a header there is nothing to do', () async {
    final talk = await open([letter(ways: '')]);
    expect(talk.mails.single.subscription, isNull);
    expect((await talk.unsubscribeWays(talk.mails.single.id)).ways, isEmpty);
    expect(keysAsked, isEmpty);
  });

  test('strangers and spam hear nothing', () async {
    for (final (verdict, flags, doubt) in [
      (
        verdictOf(
          VerdictResult.unverified,
          reasons: const [VerdictReason.noProof],
        ),
        MailFlags.none,
        UnsubscribeDoubt.notConfirmed,
      ),
      (
        verdictOf(VerdictResult.failed),
        MailFlags.none,
        UnsubscribeDoubt.falseSender,
      ),
      (
        verdictOf(VerdictResult.verified),
        MailFlags(const [MailFlag.junk]),
        UnsubscribeDoubt.spam,
      ),
      (null, MailFlags(const [MailFlag.junk]), UnsubscribeDoubt.spam),
    ]) {
      final talk = await open([letter()], verdict: verdict, flags: flags);
      final id = talk.mails.single.id;
      final offer = await talk.unsubscribeWays(id);
      expect(offer.doubt, doubt);
      // Nothing is sent. A page is no more than a link in the mail.
      final isStranger = doubt == UnsubscribeDoubt.notConfirmed;
      expect(offer.ways, [if (isStranger) UnsubscribeOnPage(page)]);
      for (final way in [
        const UnsubscribeByMail('leave@lists.example.org', subject: 'out 7'),
        UnsubscribeByClick(page),
        if (!isStranger) UnsubscribeOnPage(page),
      ]) {
        await expectLater(
          talk.unsubscribe(id, way),
          failsBy(MailFailure.refused),
        );
      }
      expect(keysAsked, isEmpty);
      await desk.close();
    }
  });

  test('a hidden address stays hidden', () async {
    const relay =
        'leave_at_lists_example_org_24abcdefgh1998_1dc45c31@icloud.com';
    const from =
        'Lantern <news_at_example_org_24abcdefgh1998_1dc45c31@icloud.com>';
    const to = 'Hide My Email <dunes.0k@icloud.com>';
    for (final (ways, isOffered) in [
      ('<mailto:$relay?subject=out>', true),
      // Would show the sender the address that the user hides.
      ('<mailto:leave@lists.example.org>', false),
    ]) {
      for (final (from, to) in [
        (from, 'bert@example.com'),
        ('news@example.org', to),
      ]) {
        final talk = await open([
          letter(ways: ways, from: from, to: to),
        ], verdict: verdictOf(VerdictResult.verified));
        final offer = await talk.unsubscribeWays(talk.mails.single.id);
        expect(offer.ways, hasLength(isOffered ? 1 : 0), reason: '$ways $from');
        expect(offer.doubt, isNull);
        await desk.close();
      }
    }
  });

  test('a mail that did not go out has ended nothing', () async {
    final store = await (storage = await MailStorage.temporary()).openStore();
    addTearDown(storage.dispose);
    addTearDown(store.close);
    final box = await store.box((await store.addAccount(inventedAccount())).id);
    final inbox = await box.folder('INBOX');
    await box.arrive(inbox, {1: inventedMail(1)});
    final head = inventedHead(2);
    final sent = await box.send(
      NewMail(head: head, size: head.length, received: start),
      Stream.value(head),
      SendWork(sender: 'a@example.org', recipients: ['b@example.net']),
    );
    final key = Unsubscribed.keyOf('Bob@Example.NET', 'news.example.net')!;
    expect(key, ('bob@example.net', 'news.example.net'));
    expect(Unsubscribed.keyOf('nobody', null), isNull);
    await box.unsubscribed.note(1, key, sent: sent.mailId);
    expect((await box.unsubscribed.all()).keys, [key]);
    await box.begin([sent.entryId]);
    expect((await box.unsubscribed.all()).keys, [key]);
    await box.settle(
      sent.entryId,
      const EntryFailed(EntryProblem.recipientRefused),
    );
    expect(await box.unsubscribed.all(), isEmpty);
    await box.retry(sent.entryId);
    expect((await box.unsubscribed.all()).keys, [key]);
    await box.cancel([sent.entryId]);
    expect(await box.unsubscribed.all(), isEmpty);
    expect(
      await dumpOf(storage.opened['mail_1']!),
      containsPair('unsubscribed', isEmpty),
    );
  });
}
