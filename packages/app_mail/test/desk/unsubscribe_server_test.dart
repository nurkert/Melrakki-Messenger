// SPDX-License-Identifier: AGPL-3.0-or-later
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/unsubscribe/one_click.dart';
import 'package:test/test.dart';

import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/signed.dart';
import '../support/waiting.dart';

void main() {
  if (noServers case final why?) {
    test('against servers', () {}, skip: why);
    return;
  }

  /// A desk with [mail] in the inbox of somebody new.
  Future<(VaultMailDesk, String, List<Uri>)> deskWith(String mail) async {
    final storage = await MailStorage.temporary();
    addTearDown(storage.dispose);
    final clicked = <Uri>[];
    final desk = await openDesk(
      storage,
      keys: KeyRecords(
        ask: (name, {required limit}) =>
            (answer: Future.value(honestServer(name)), done: Future.value()),
      ),
      oneClick: (address) async {
        clicked.add(address);
        return OneClickEnd.done;
      },
    );
    addTearDown(desk.close);
    final user = someone('bert');
    await makeFolders(user, ['Sent']);
    await deliver(user, [latin1.encode(mail)]);
    await desk.addAccount(
      confirmed: typedHere,
      address: user,
      password: password,
      settings: settingsOf(user),
    );
    await comes('the mail', () => desk.talks.isNotEmpty);
    return (desk, user, clicked);
  }

  test('a signed mail from a server is left with one request', () async {
    final (desk, _, clicked) = await deskWith(signedMails['a way out']!);
    final talk = await desk.openTalk(desk.talks.single.id);
    final id = talk.mails.single.id;
    final offer = await talk.unsubscribeWays(id);
    expect(offer.ways.first, isA<UnsubscribeByClick>());
    await talk.unsubscribe(id, offer.ways.first);
    expect(clicked, [Uri.parse('https://example.org/u')]);
    await comes(
      'the date',
      () => desk.talks.single.subscription?.ended != null,
    );
  });

  test('a mail nobody has signed is not answered', () async {
    final (desk, _, clicked) = await deskWith(
      'From: news@example.net\r\nTo: bert@example.org\r\nSubject: News\r\n'
      'List-Unsubscribe: <mailto:leave@example.net>, <https://example.net/u>\r\n'
      'List-Unsubscribe-Post: List-Unsubscribe=One-Click\r\n\r\nHello\r\n',
    );
    final talk = await desk.openTalk(desk.talks.single.id);
    final offer = await talk.unsubscribeWays(talk.mails.single.id);
    expect(offer.doubt, UnsubscribeDoubt.notConfirmed);
    // Only the page, which the user opens.
    expect(offer.ways.single, isA<UnsubscribeOnPage>());
    expect(clicked, isEmpty);
  });

  test('a mail for it reaches the address of the header', () async {
    final leave = someone('leave');
    final (desk, user, _) = await deskWith(
      'From: news@example.net\r\nTo: bert@example.org\r\nSubject: News\r\n'
      'List-Unsubscribe: <mailto:$leave?subject=out%207&body=Bye&cc=x@example.net>'
      '\r\n\r\nHello\r\n',
    );
    final talk = await desk.openTalk(desk.talks.single.id);
    final id = talk.mails.single.id;
    // Nobody signs mails with such an address here, so its sender is confirmed
    // past the check.
    await comes('a verdict', () => talk.mails.single.reasons.isNotEmpty);
    final held = desk.held.single;
    await held.box.saveVerdict(
      int.parse(id),
      SenderVerdict(VerdictResult.verified, checked: DateTime.now()),
    );
    final [way] = (await talk.unsubscribeWays(id)).ways;
    expect(await talk.unsubscribe(id, way), isNotNull);
    await comes(
      'one copy among the sent ones',
      () async => (await stateOf(user, 'Sent')).length == 1,
    );
    final inbox = await imap(leave);
    addTearDown(inbox.close);
    // The server for sending takes a mail before it is in the inbox.
    await comes(
      'the mail there',
      () async => (await stateOf(leave, 'INBOX')).isNotEmpty,
    );
    expect((await inbox.select('INBOX')).count, 1);
    final mail = await readMail((await inbox.bytes(1))!) as MailContent;
    expect((mail.head.subject, mail.plain!.trim()), ('out 7', 'Bye'));
    expect([for (final one in mail.head.to) one.address], [leave]);
    expect(mail.head.cc, isEmpty);
    expect(mail.head.sender!.address, user);
  });
}
