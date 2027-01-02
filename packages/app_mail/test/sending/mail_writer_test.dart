// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/sending/mail_writer.dart';
import 'package:test/test.dart';

void main() {
  final written = DateTime.utc(2027, 1, 1, 2, 5, 9);

  Future<(String, MailContent)> write({
    MailContact from = const MailContact('bert@example.org', 'Bert Tal'),
    List<MailContact> to = const [MailContact('anna@example.net')],
    List<MailContact> cc = const [],
    String subject = 'Plans',
    String text = 'Hello',
    String? answersTo,
    List<String> references = const [],
  }) async {
    final bytes = writeMail(
      MailDraft(
        from: from,
        to: to,
        cc: cc,
        subject: subject,
        text: text, //
        written: written,
        answersTo: answersTo,
        references: references,
      ),
      messageId: '1a@example.org',
    );
    final raw = ascii.decode(bytes);
    for (final line in raw.split('\r\n')) {
      expect(line.length, lessThan(999));
      expect(line, isNot(anyOf(contains('\r'), contains('\n'))));
    }
    return (raw, await readMail(bytes) as MailContent);
  }

  test('an ordinary mail is as the standard has it', () async {
    final (raw, _) = await write(
      answersTo: 'b@example.net',
      references: ['a@example.net', 'b@example.net'],
      cc: [const MailContact('clara@example.com', 'Clara, of "Example"')],
    );
    expect(
      raw,
      '''
Date: Fri, 01 Jan 2027 02:05:09 +0000
From: Bert Tal <bert@example.org>
To: <anna@example.net>
Cc: =?utf-8?B?Q2xhcmEsIG9mICJFeGFtcGxlIg==?= <clara@example.com>
Subject: Plans
Message-ID: <1a@example.org>
In-Reply-To: <b@example.net>
References: <a@example.net>
 <b@example.net>
MIME-Version: 1.0
Content-Type: text/plain; charset=utf-8
Content-Transfer-Encoding: quoted-printable

Hello
'''
          .replaceAll('\n', '\r\n'),
    );
  });

  test('whatever is written comes out as it was', () async {
    final random = Random(5);
    const pieces = [
      'ü',
      '😀',
      '👩‍👩‍👧',
      'plain words',
      '=',
      '=20',
      '=?utf-8?Q?x?=',
      ' ',
      '  ',
      '.', //
      '\n',
      '\n.\n',
      '\nFrom me',
      '你好',
      'a',
      '"',
      r'\',
      '<x@y.z>',
      ',',
      '\t',
      ':',
      'Привет', '\n\n', '> quoted', '_', '?=',
    ];
    String text(int most) => [
      for (var i = random.nextInt(most); i >= 0; i--)
        pieces[random.nextInt(pieces.length)],
    ].join();
    for (var i = 0; i < 400; i++) {
      final name = text(20), subject = text(60), body = text(300);
      final (_, mail) = await write(
        from: MailContact('bert@example.org', name),
        subject: subject,
        text: body,
      );
      expect(mail.head.sender!.address, 'bert@example.org');
      expect(mail.head.sender!.name, cleanName(name, longest: 200));
      expect(mail.head.subject, cleanName(subject, longest: 1000));
      String lines(String text) => text.trimRight();
      expect(lines(mail.plain!), lines(body));
      expect(
        mail.warnings.difference({
          MailWarning.addressInName, MailWarning.hiddenCharacters, //
        }),
        isEmpty,
      );
    }
  });

  test('files arrive as they were, with their names', () async {
    final random = Random(9);
    final files = [
      for (final (name, type) in [
        ('plan.pdf', 'application/pdf'),
        ('Grüße an "alle"; 你好 😀 ${'lang ' * 20}.PNG', 'image/png'),
        ('mail.eml', 'message/rfc822'),
        ('odd', 'x/y\r\nBcc: evil@example.net'),
        ('', ''),
        ('empty.txt', 'text/plain'),
      ])
        MailFileToSend(
          name: name,
          type: type,
          bytes: Uint8List.fromList([
            for (
              var i = name == 'empty.txt' ? 0 : random.nextInt(5000);
              i > 0;
              i--
            )
              random.nextInt(256),
          ]),
        ),
    ];
    final bytes = writeMail(
      MailDraft(
        from: const MailContact('bert@example.org'),
        to: const [MailContact('anna@example.net')],
        subject: 'Files',
        text: '--\n=_ \nHere they are',
        written: written,
        files: files,
      ),
      messageId: 'abc@example.org',
    );
    final mail = await readMail(bytes) as MailContent;
    expect(mail.plain!.trimRight(), '--\n=_ \nHere they are');
    expect(mail.head.bcc, isEmpty);
    expect(mail.warnings, isEmpty);
    expect(mail.files.map((one) => one.type), [
      'application/pdf', 'image/png', 'application/octet-stream', //
      'application/octet-stream', 'application/octet-stream', 'text/plain',
    ]);
    for (final (i, file) in mail.files.indexed) {
      expect(await readFile(bytes, file), files[i].bytes);
      expect(
        file.name,
        files[i].name.isEmpty ? 'file' : cleanFileName(files[i].name),
      );
    }
    for (final line in ascii.decode(bytes).split('\r\n')) {
      expect(line.length, lessThan(100));
    }
  });

  test('nothing in a name, a subject or an ID makes another header', () async {
    const evil = 'x\r\nBcc: evil@example.net\r\n\r\ntext';
    final (raw, mail) = await write(
      from: const MailContact('bert@example.org', evil),
      subject: evil,
      answersTo: evil,
      references: [evil, 'a b', 'a>b', 'good@example.net'],
    );
    expect(mail.head.bcc, isEmpty);
    expect(mail.head.references, ['good@example.net']);
    expect(raw.toLowerCase(), isNot(contains('\nbcc')));
    expect(raw, isNot(contains('In-Reply-To')));
  });

  test('only addresses that every server takes are written to', () {
    for (final (address, expected) in [
      ('Anna@Example.ORG', 'Anna@example.org'),
      ('anna+x@münchen.test', 'anna+x@xn--mnchen-3ya.test'),
      ('änna@example.org', null),
      ('"a b"@example.org', null),
      ('a..b@example.org', null),
      ('anna@example.org>\r\nDATA', null),
      ('anna', null),
      ('', null),
    ]) {
      expect(addressOnWire(address), expected, reason: address);
    }
  });

  test('each mail has an ID of its own, without the device or the time', () {
    final ids = {for (var i = 0; i < 100; i++) newMessageId('a@example.org')};
    expect(ids, hasLength(100));
    expect(ids, everyElement(matches(r'^[0-9a-f]{32}@example\.org$')));
  });

  test('an answer has one "Re:" in any language', () {
    expect(answerSubject('Plans'), 'Re: Plans');
    for (final one in ['Re: Plans', 'RE: x', 'AW: x', 'Antw: x', 'Re[2]: x']) {
      expect(answerSubject(one), one);
    }
    expect(answerSubject('Ready'), 'Re: Ready');
  });

  test(
    'a signature stands below the words, and goes with them again',
    () async {
      const own = 'Anna Berg\nHarz Huts';
      for (final text in ['Yes.', '', 'One\n\n-- \nnot a signature of ours']) {
        final signed = withSignature(text, own);
        expect(signed, endsWith('\n\n-- \n$own'));
        expect(withoutSignature(signed, own), text);
        final quoted = withQuote(
          signed,
          author: 'Ben',
          written: written,
          quote: 'One',
        );
        // As it comes out of the mail itself.
        final (_, mail) = await write(text: quoted);
        expect(withoutSignature(withoutQuote(mail.plain!), own), text);
      }
      expect(withSignature('Yes', ''), 'Yes');
      expect(
        withoutSignature('Yes\n\n-- \nAnother', own),
        'Yes\n\n-- \nAnother',
      );
    },
  );

  group('a quote', () {
    String quoted(String text, String quote) => withQuote(
      text,
      author: 'Anna\nBerg',
      written: written,
      quote: quote, //
    );

    test('stands below the words, which can be had again', () {
      final all = quoted('Yes.\n\n> not a quote of ours\nBye', 'One\n\n> Two');
      expect(
        all,
        'Yes.\n\n> not a quote of ours\nBye\n\n'
        'Anna Berg, 2027-01-01 02:05 UTC:\n> One\n>\n>> Two',
      );
      expect(withoutQuote(all), 'Yes.\n\n> not a quote of ours\nBye');
      expect(withoutQuote(quoted(all, 'Three')), all);
    });

    test('of nothing is none, and a long one is cut', () {
      expect(quoted('Yes', ' \n'), 'Yes');
      expect(quoted('Yes', 'a' * 100000).length, lessThan(51000));
      expect(withoutQuote('Just\r\nwords\n'), 'Just\nwords');
    });

    test('is known as one by the reader of mails', () async {
      final (_, mail) = await write(text: quoted('Yes', 'One\nTwo'));
      expect(mail.preview!.trim(), 'Yes');
    });
  });
}
