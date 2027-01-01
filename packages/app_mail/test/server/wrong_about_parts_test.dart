// SPDX-License-Identifier: AGPL-3.0-or-later
// Servers that list mails rightly and are wrong about their bytes. Their mails
// have to open all the same.
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

import '../support/mail_servers.dart';
import '../support/mail_storage.dart';
import '../support/waiting.dart';

const _head =
    'From: Shop <shop@example.net>\r\nTo: bert@example.org\r\n'
    'Subject: Your order\r\nMessage-ID: <1@example.net>\r\n'
    'Date: Tue, 01 Dec 2026 12:00:00 +0000\r\n'
    'Content-Type: text/plain; charset=utf-8\r\n\r\n';
const _body = 'It is on its way.\r\n';

/// The same headers as another part of a server writes them.
const _otherHead =
    'X-Seen-By: store 7\r\nFrom: Shop <shop@example.net>\r\n'
    'To: bert@example.org\r\nSubject: Your\r\n order\r\n'
    'Date: Tue, 01 Dec 2026 12:00:00 +0000\r\n'
    'Message-ID: <1@example.net>\r\n'
    'Content-Type: text/plain; charset=utf-8\r\n\r\n';

String _literal(String section, String bytes) =>
    '* 1 FETCH (UID 1 BODY[$section] {${utf8.encode(bytes).length}}\r\n'
    '$bytes)\r\n';

void main() {
  if (noServers case final why?) {
    test('against servers', () {}, skip: why);
    return;
  }

  const ok = '{tag} OK done\r\n';
  final whole = _literal('', '$_head$_body');
  for (final (name, inParts, all, opens) in [
    (
      'writes the headers of the whole mail differently',
      _literal('<0>', '$_otherHead$_body').replaceFirst('[<0>]', '[]<0>'),
      null,
      true,
    ),
    (
      'sends nothing for a part',
      '* 1 FETCH (UID 1 BODY[]<0> "")\r\n',
      whole,
      true,
    ),
    (
      'sends only the headers for a part',
      _literal('<0>', _head).replaceFirst('[<0>]', '[]<0>'),
      whole,
      true,
    ),
    (
      'breaks off at a part',
      '* 1 FETCH (UID 1 BODY[]<7> {1}\r\nx)\r\n',
      whole,
      true,
    ),
    ('refuses parts', null, whole, true),
    ('does not say that it sends all', whole, whole, true),
    (
      'sends another mail',
      whole.replaceAll('<1@example.net>', '<2@example.net>'),
      whole.replaceAll('<1@example.net>', '<2@example.net>'),
      false,
    ),
  ]) {
    test('one that $name', () async {
      final storage = await MailStorage.temporary();
      addTearDown(storage.dispose);
      final size = '$_head$_body'.length;
      final fault = await Fault.open({
        'greeting': '* OK hello\r\n',
        'script': [
          [r'^\S+ (LOGIN|AUTHENTICATE)', '{tag} OK signed in\r\n'],
          [r'^\S+ CAPABILITY', '* CAPABILITY IMAP4rev1\r\n$ok'],
          [
            r'^\S+ LIST',
            '* LIST (\\HasNoChildren) "/" "INBOX"\r\n'
                '* LIST (\\Sent) "/" "Sent"\r\n$ok',
          ],
          [
            r'^\S+ SELECT "?INBOX',
            '* 1 EXISTS\r\n* OK [UIDVALIDITY 1] x\r\n'
                '* OK [UIDNEXT 2] x\r\n{tag} OK [READ-WRITE] done\r\n',
          ],
          [
            r'^\S+ SELECT',
            '* 0 EXISTS\r\n* OK [UIDVALIDITY 1] x\r\n'
                '* OK [UIDNEXT 1] x\r\n{tag} OK [READ-WRITE] done\r\n',
          ],
          [r'^\S+ UID SEARCH', '* SEARCH 1\r\n$ok'],
          [r'BODY\.PEEK\[HEADER\]', '${_literal('HEADER', _head)}$ok'],
          [
            r'BODY\.PEEK\[\]<',
            inParts == null ? '{tag} NO not in parts\r\n' : '$inParts$ok',
          ],
          [r'BODY\.PEEK\[\]\)', '${all ?? ''}$ok'],
          [
            r'^\S+ (UID )?FETCH',
            '* 1 FETCH (UID 1 FLAGS () INTERNALDATE '
                '"01-Dec-2026 12:00:00 +0000" RFC822.SIZE $size)\r\n$ok',
          ],
          [r'^\S+', ok],
        ],
      });
      addTearDown(fault.shut);
      final desk = await openDesk(storage);
      addTearDown(desk.close);
      final user = someone('bert');
      await desk.addAccount(
        confirmed: typedHere,
        address: user,
        password: password,
        settings: settingsOf(user, incoming: serverAt(fault.port)),
      );
      await comes('the mail', () => desk.talks.length == 1);
      final talk = await desk.openTalk(desk.talks.single.id);
      final id = talk.mails.single.id;
      if (opens) {
        expect(utf8.decode(await talk.source(id)), endsWith(_body));
        await comes(
          'its first words',
          () => desk.talks.single.newest.preview == 'It is on its way.',
        );
      } else {
        await expectLater(
          talk.source(id),
          throwsA(
            isA<MailException>()
                .having((e) => e.failure, 'failure', MailFailure.unexpected)
                .having((e) => e.code, 'code', 'mail-other'),
          ),
        );
      }
    });
  }
}
