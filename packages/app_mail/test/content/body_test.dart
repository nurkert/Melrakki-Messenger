// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/body_reader.dart';
import 'package:test/test.dart';

import '../support/reading.dart';

/// A mail of [parts], each with its own headers.
String parted(
  String kind,
  List<String> parts, {
  String more = '',
  String border = 'b',
}) =>
    'From: a@example.org\nContent-Type: multipart/$kind; boundary=$border$more\n\n'
    '${[for (final part in parts) '--$border\n$part\n'].join()}--$border--\n';

/// The same without the headers of a mail, for within another one.
String inner(String kind, List<String> parts) => parted(
  kind,
  parts,
  border: 'inner',
).replaceFirst('From: a@example.org\n', '');

const plain = 'Content-Type: text/plain\n\nPlain';
const html = 'Content-Type: text/html\n\n<p>Rich</p>';
const picture =
    'Content-Type: image/png; name=p.png\nContent-ID: <p@example.org>\n'
    'Content-Transfer-Encoding: base64\n\niVBORw0KGgo=';
const pdf =
    'Content-Type: application/pdf\n'
    'Content-Disposition: attachment; filename=a.pdf\n\nx';

void main() {
  group('which text is shown', () {
    test('HTML before plain text, which is kept beside it', () {
      final content = contentOf(parted('alternative', [plain, html]));
      expect(htmlOf(content), '<p>Rich</p>');
      expect(content.plain, 'Plain');
      expect(content.warnings, isEmpty);
      expect(contentOf('From: a@example.org\n$html').plain, isNull);
    });

    test('the plain text if the HTML beside it is empty', () {
      for (final empty in [
        'Content-Type: text/html\n\n',
        'Content-Type: text/html\nContent-Transfer-Encoding: base64\n\n****',
      ]) {
        final content = contentOf(parted('alternative', [plain, empty]));
        expect(textOf(content), 'Plain');
      }
    });

    test('the usual mail of a mail program: texts, pictures, files', () {
      final content = contentOf(
        parted('mixed', [
          inner('alternative', [
            plain,
            parted('related', [
              'Content-Type: text/html\n\n<img src="cid:p%40example.org">',
              picture,
            ], border: 'third').replaceFirst('From: a@example.org\n', ''),
          ]),
          pdf,
        ]),
      );
      expect(content.plain, 'Plain');
      expect(content.body, hasLength(1));
      expect(content.files.map((file) => (file.path, file.kind, file.place)), [
        ('1.2.2', FileKind.picture, FilePlace.inText),
        ('2', FileKind.file, FilePlace.attached),
      ]);
      expect(content.warnings, isEmpty);
    });

    test('other programs: files between texts, footers, reports', () {
      final apple = contentOf(
        parted('alternative', [
          plain,
          inner('mixed', [html, pdf, html]),
        ]),
      );
      expect(apple.body, hasLength(2));
      expect(apple.files.single.name, 'a.pdf');
      expect(apple.warnings, isEmpty);

      final list = contentOf(
        parted('mixed', [
          inner('alternative', [plain, html]),
          'Content-Type: text/plain; charset="us-ascii"\n'
              'Content-Disposition: inline\n\nFooter',
        ]),
      );
      expect((htmlOf(list), textOf(list)), ('<p>Rich</p>', 'Footer'));
      expect(list.files, isEmpty);
      expect(list.warnings, isEmpty);

      final report = contentOf(
        parted('report', [
          'Content-Type: text/plain\n\nNot delivered',
          'Content-Type: message/delivery-status\n\nReporting-MTA: dns; mx.example.org\n\nAction: failed',
          'Content-Type: message/rfc822\n\nSubject: Old\n\nText',
        ], more: '; report-type=delivery-status'),
      );
      expect(textOf(report), 'Not delivered');
      expect(report.files.map((file) => (file.type, file.kind)), [
        ('message/delivery-status', FileKind.file),
        ('message/rfc822', FileKind.mail),
      ]);
      expect(report.warnings, isEmpty);
    });

    test('texts and pictures one after the other', () {
      final content = contentOf(
        parted('mixed', [plain, picture, 'Content-Type: text/plain\n\nMore']),
      );
      expect(content.body.map((part) => part.runtimeType), [
        TextPart,
        PicturePart,
        TextPart,
      ]);
      expect(content.files.single.place, FilePlace.betweenTexts);
      expect(content.plain, 'Plain\nMore');
    });

    test('a picture that no HTML names is an attachment', () {
      final content = contentOf(parted('related', [html, picture]));
      expect(content.files.single.place, FilePlace.attached);
      expect(content.pictureOf('p@example.org'), content.files.single);
      expect(content.pictureOf('other'), isNull);
    });

    test('of two pictures with one ID both can be seen', () {
      final content = contentOf(
        parted('related', [
          'Content-Type: text/html\n\n<img src=cid:p@example.org>',
          picture,
          picture,
        ]),
      );
      expect(content.files.map((file) => file.place), [
        FilePlace.inText,
        FilePlace.attached,
      ]);
    });

    test('a text that is attached is a file', () {
      final content = contentOf(
        parted('mixed', [
          plain,
          'Content-Type: text/plain\nContent-Disposition: attachment; filename=n.txt\n\nNote',
        ]),
      );
      expect(textOf(content), 'Plain');
      expect(content.files.single.name, 'n.txt');
    });

    test('a file alone, and a file without a name', () {
      final content = contentOf('From: a@example.org\n$pdf');
      expect(content.body, isEmpty);
      expect(
        (content.files.single.path, content.files.single.name),
        ('1', 'a.pdf'),
      );
      expect(content.plain, isNull);
      final other = contentOf('Content-Type: application/x-y\n\nx')
          .files
          .single;
      expect(
        (other.name, other.hasOddName, other.type),
        ('', false, 'application/x-y'),
      );
    });
  });

  group('character sets', () {
    String html(List<int> body, {String type = 'text/html'}) => htmlOf(
      contentOfBytes(
        Uint8List.fromList([
          ...ascii.encode('Content-Type: $type\r\n\r\n'),
          ...body,
        ]),
      ),
    );

    test('HTML may say its own, if the mail does not', () {
      final body = [...ascii.encode('<meta charset="koi8-r">'), 0xF0, 0xD2];
      expect(html(body), '<meta charset="koi8-r">Пр');
      expect(
        html(body, type: 'text/html; charset=windows-1252'),
        contains('ðÒ'),
      );
      expect(
        html(
          utf8.encode(
            '<meta http-equiv=Content-Type content="text/html; charset=iso-8859-1">ü',
          ),
        ),
        endsWith('ü'),
        reason: 'it was changed on its way, and is UTF-8 now',
      );
      expect(
        html([...ascii.encode('<meta charset=nobody>'), 0xFC]),
        endsWith('ü'),
      );
      expect(
        html(ascii.encode('<meta charset=iso-2022-jp>\x1B\$B\$"\x1B(B')),
        endsWith('あ'),
      );
    });

    test('of a set nobody reads any more the ASCII stays', () {
      for (final set in ['iso-2022-kr', 'hz-gb-2312']) {
        final content = contentOf(
          'Content-Type: text/plain; charset=$set\n\nHello world',
        );
        expect(textOf(content), 'Hello world');
        expect(content.warnings, contains(MailWarning.badLetters));
      }
    });

    test('mistakes are told, and the text comes anyway', () {
      final letters = contentOfBytes(
        Uint8List.fromList([
          ...ascii.encode('Content-Type: text/plain; charset=utf-8\r\n\r\nGr'),
          0xFC,
          ...ascii.encode('sse'),
        ]),
      );
      expect(textOf(letters), 'Gr\uFFFDsse');
      expect(letters.warnings, contains(MailWarning.badLetters));
      final base64 = contentOf(
        'Content-Transfer-Encoding: base64\n\nSGVs*bG8=',
      );
      expect(textOf(base64), 'Hello');
      expect(base64.warnings, contains(MailWarning.badEncoding));
      final unknown = contentOf('Content-Transfer-Encoding: x-uuencode\n\nx');
      expect(unknown.warnings, contains(MailWarning.badEncoding));
    });
  });

  group('S/MIME', () {
    test('signed: the text is read, the signature only named', () {
      final content = contentOf(
        parted('signed', [
          plain,
          'Content-Type: application/pkcs7-signature; name=smime.p7s\n'
              'Content-Transfer-Encoding: base64\n\nMIIB',
        ], more: '; protocol="application/pkcs7-signature"; micalg=sha-256'),
      );
      expect(content.seal, MailSeal.signed);
      expect(textOf(content), 'Plain');
      expect(content.files.single.kind, FileKind.signature);
    });

    String packed(String type, List<int> body) =>
        'From: a@example.org\nContent-Type: application/pkcs7-mime$type; name=smime.p7m\n'
        'Content-Transfer-Encoding: base64\n\n${base64.encode(body)}\n';
    List<int> der(int kind) => [
      0x30,
      0x80,
      0x06,
      0x09,
      0x2A,
      0x86,
      0x48,
      0x86,
      0xF7,
      0x0D,
      0x01,
      0x07,
      kind, //
      0xA0, 0x80, ...List.filled(500, 1),
    ];

    test('encrypted, or packed into the signature: nothing is opened', () {
      for (final (type, body, seal) in [
        ('; smime-type=enveloped-data', der(3), MailSeal.encrypted),
        ('', der(3), MailSeal.encrypted),
        ('', [1, 2, 3], MailSeal.encrypted),
        ('; smime-type=signed-data', der(2), MailSeal.signedInside),
        ('; smime-type=enveloped-data', der(2), MailSeal.signedInside),
        ('; smime-type=signed-data', [1, 2, 3], MailSeal.signedInside),
        ('; smime-type=authEnveloped-data', der(23), MailSeal.encrypted),
      ]) {
        final content = contentOf(packed(type, body));
        expect(content.seal, seal, reason: type);
        expect(content.body, isEmpty);
        expect(content.files.single.kind, FileKind.sealed);
      }
      final certificates = contentOf(packed('; smime-type=certs-only', [1]));
      expect(
        (certificates.seal, certificates.files.single.kind),
        (null, FileKind.file),
      );
    });

    test('one part more, and nothing is said to be signed', () {
      const signature = 'Content-Type: application/pkcs7-signature\n\nx';
      final content = contentOf(
        parted('signed', [
          plain,
          html,
          signature,
        ], more: '; protocol="application/pkcs7-signature"'),
      );
      expect(content.seal, isNull);
      expect(content.files.single.place, FilePlace.attached);
    });

    test('without a signature nothing is said to be signed', () {
      final content = contentOf(
        parted('signed', [
          plain,
          html,
        ], more: '; protocol="application/pkcs7-signature"'),
      );
      expect(content.seal, isNull);
      expect((textOf(content), htmlOf(content)), ('Plain', '<p>Rich</p>'));
    });

    test('within a mail it is a file and seals nothing', () {
      final content = contentOf(
        parted('mixed', [
          plain,
          packed('', der(3)).split('\n').skip(1).join('\n'),
        ]),
      );
      expect((content.seal, content.files.single.kind), (null, FileKind.file));
    });
  });

  test('a mail encrypted with PGP is only named', () {
    const version = 'Content-Type: application/pgp-encrypted\n\nVersion: 1';
    const data = 'Content-Type: application/octet-stream; name=a.asc\n\nx';
    final content = contentOf(parted('encrypted', [version, data]));
    expect(content.seal, MailSeal.encrypted);
    expect(content.body, isEmpty);
    expect(content.files.map((file) => file.place), [
      FilePlace.ofSeal,
      FilePlace.ofSeal,
    ]);
    final more = contentOf(parted('encrypted', [version, data, plain]));
    expect((more.seal, textOf(more)), (null, 'Plain'));
    expect(more.files.map((file) => file.place), [
      FilePlace.attached,
      FilePlace.attached,
    ]);
  });

  test('a file with two names of different kinds is odd', () {
    MailFile file(String names) =>
        contentOf('Content-Type: a/b$names\n\nx').files.single;
    final two = file(
      '; name=a.pdf\nContent-Disposition: attachment; filename=a.exe',
    );
    expect((two.name, two.hasOddName), ('a.exe', true));
    final same = file(
      '; name=a.PDF\nContent-Disposition: attachment; filename=b.pdf',
    );
    expect((same.name, same.hasOddName), ('b.pdf', false));
  });

  test('a type that is none is not passed on', () {
    String type(String written) =>
        contentOf('Content-Type: $written\n\nx').files.single.type;
    expect(type('Application/PDF'), 'application/pdf');
    for (final bad in ['a/b<c>', 'a', 'a/${'b' * 200}', 'a/ü']) {
      expect(type(bad), 'application/octet-stream');
    }
  });

  test('winmail.dat, invitations and mails are named as what they are', () {
    FileKind kind(String headers) =>
        contentOf(parted('mixed', [plain, '$headers\n\nx'])).files.single.kind;
    expect(kind('Content-Type: application/ms-tnef'), FileKind.outlook);
    expect(
      kind('Content-Type: application/octet-stream; name=WinMail.dat'),
      FileKind.outlook,
    );
    expect(kind('Content-Type: image/svg+xml'), FileKind.file);
    expect(kind('Content-Type: message/rfc822'), FileKind.mail);
    for (final part in [
      '\nSubject: Inner\n\nText',
      'Content-Transfer-Encoding: base64\n\nU3ViamVjdDogeAoKeA==',
    ]) {
      final file = contentOf(parted('digest', [part])).files.single;
      expect((file.kind, file.type), (FileKind.mail, 'message/rfc822'));
    }
    expect(
      kind('Content-Type: text/calendar; method="bad one"'),
      FileKind.invitation,
    );
  });

  test('an invitation as a version of the text', () {
    final content = contentOf(
      parted('alternative', [
        plain,
        html,
        'Content-Type: text/calendar; charset=utf-8; method=request\n\nBEGIN:VCALENDAR',
      ]),
    );
    expect(htmlOf(content), '<p>Rich</p>');
    expect(content.invitations.single.method, 'REQUEST');
    expect(content.invitations.single.data, 'BEGIN:VCALENDAR');
    expect(content.files.single.kind, FileKind.invitation);
  });

  test('many large invitations count like texts', () {
    final content = contentOf(
      parted('mixed', [
        for (var i = 0; i < 60; i++)
          'Content-Type: text/calendar\n\n${'x' * 300000}',
      ]),
    );
    final all = content.invitations.fold(
      0,
      (sum, one) => sum + one.data.length,
    );
    expect(all, lessThan(ContentLimits.texts + 2000));
    expect(content.warnings, contains(MailWarning.textCut));
  });

  group('hints of a forged structure', () {
    void warns(String mail, MailWarning warning) =>
        expect(contentOf(mail).warnings, contains(warning));

    test('texts of which programs show different ones', () {
      for (final parts in [
        [html, 'Content-Type: text/html\n\nOther'],
        [plain, 'Content-Type: text/plain\n\nOther'],
        [html, plain],
        [
          plain,
          inner('mixed', [html, html]),
          html,
        ],
      ]) {
        warns(parted('alternative', parts), MailWarning.differentTexts);
      }
    });

    test('nothing goes unseen', () {
      final content = contentOf(
        parted('alternative', [
          'Content-Type: text/html\n\nONE',
          'Content-Type: text/html\n\nTWO',
          'Content-Type: text/plain\n\nTHREE',
          'Content-Type: text/enriched\n\nFOUR',
        ]),
      );
      final seen = '${shownWords(content)}${content.plain}';
      final words = {'ONE', 'TWO', 'THREE', 'FOUR'}.where(seen.contains).length;
      expect(words + content.files.length, 4);
    });

    test('borders', () {
      const start = 'Content-Type: multipart/mixed; boundary=b\n\n';
      warns('$start--b\n\nText', MailWarning.brokenBorders);
      warns('$start--b\n\nText --b--', MailWarning.brokenBorders);
      warns('$start--b\n\nText\n--b\n', MailWarning.brokenBorders);
      warns('$start--b\n\nText\n--b--\nHidden', MailWarning.textOutsideParts);
      warns(
        '$start${'x' * 400}\n--b\n\nText\n--b--',
        MailWarning.textOutsideParts,
      );
      final far = '\n' * 5000;
      warns(
        '$start--b\n\nText\n--b--\n${far}Hidden',
        MailWarning.textOutsideParts,
      );
      warns(
        '$start$far${'x' * 400}\n--b\n\nText\n--b--',
        MailWarning.textOutsideParts,
      );
      expect(contentOf('$start\n--b\n\nText\n--b--\n\n').warnings, {
        MailWarning.noFrom,
      });
    });

    test('types, bytes and texts elsewhere', () {
      warns(
        'Content-Type: text/html\nContent-Type: text/plain\n\nx',
        MailWarning.repeatedType,
      );
      warns(
        'Content-Transfer-Encoding: 7bit\nContent-Transfer-Encoding: base64\n\nSGVs',
        MailWarning.repeatedType,
      );
      warns('Subject: x\n\na\u0000b', MailWarning.nul);
      warns('Subject: x\n\na\rb', MailWarning.mixedLineEnds);
      warns(
        'Content-Type: message/external-body; access-type=URL\n\nContent-Type: a/b\n\nx',
        MailWarning.textElsewhere,
      );
      warns(
        'Content-Type: message/partial; number=1\n\nx',
        MailWarning.textElsewhere,
      );
    });
  });

  group('what cannot be read is shown as source', () {
    test('parts that cannot be found', () {
      for (final type in [
        'multipart/mixed',
        'multipart/mixed; boundary=other',
        'multipart/mixed; boundary=""',
      ]) {
        final read = sourceOf(
          'From: a@example.org\nContent-Type: $type\n\n--b\n\nText\n--b--',
        );
        expect(read.reason, SourceReason.broken, reason: type);
        expect(read.head!.sender!.address, 'a@example.org');
        expect(read.warnings, contains(MailWarning.brokenBorders));
      }
    });

    test('a text of which nothing is left', () {
      expect(
        sourceOf('Content-Transfer-Encoding: base64\n\n****').reason,
        SourceReason.broken,
      );
    });

    test('words that no part and no header has', () {
      const mixed = 'Content-Type: multipart/mixed; boundary=b\n\n';
      for (final mail in [
        '${mixed}Only this\n--b--',
        '$mixed--b\n\n\n--b--\nOnly this',
        '${mixed}Only this\n--b\n\n\n--b--',
        'Subject: x\nOnly this\nand this\n',
        'Subject: x\n\n\u0001\u0002',
      ]) {
        expect(sourceOf(mail).reason, SourceReason.broken, reason: mail);
      }
      final old = readContent(ascii.encode('Subject: x\r\rOnly this\r'));
      expect((old as SourceOnly).reason, SourceReason.broken);
      expect(
        contentOf('Subject: x\nbroken\nTo: a@example.org\n\nText').warnings,
        contains(MailWarning.brokenBorders),
      );
    });

    test('too many parts, and too deep', () {
      String many(int count) => parted('mixed', List.filled(count, plain));
      expect(contentOf(many(1000)).body, hasLength(1000));
      expect(sourceOf(many(2500)).reason, SourceReason.tooMuch);
      String deep(int count) => [
        for (var i = 0; i < count; i++)
          'Content-Type: multipart/mixed; boundary=b$i.\n\n--b$i.\n',
        '\nText',
      ].join();
      expect(textOf(contentOf(deep(20))), 'Text');
      expect(sourceOf(deep(40)).reason, SourceReason.tooMuch);
    });

    test('something that is no mail', () {
      expect(
        sourceOf('no colon and no empty line').reason,
        SourceReason.broken,
      );
      expect(sourceOf('').reason, SourceReason.broken);
      expect(sourceOf('${'a:\n' * 600000}\n').head, isNull);
    });

    test('but a mail of which the sender wrote nothing is just empty', () {
      for (final mail in [
        'Subject: x\n\n',
        'Subject: x\n\n \n\n',
        parted('alternative', [
          'Content-Type: text/plain\n\n',
          'Content-Type: text/html\n\n',
        ]),
      ]) {
        expect(contentOf(mail).body, isEmpty);
      }
    });
  });

  test('long texts are cut, and say so', () {
    final long = 'a line of text\n' * 400000;
    final content = contentOf('Subject: x\n\n$long');
    final part = content.body.single as TextPart;
    expect(part.isCut, isTrue);
    expect(part.text.length, lessThanOrEqualTo(ContentLimits.text));
    expect(content.warnings, contains(MailWarning.textCut));
    final many = contentOf(
      parted(
        'mixed',
        List.filled(5, 'Content-Type: text/html\n\n${'x' * 3000000}'),
      ),
    );
    expect(htmlOf(many).length, lessThan(ContentLimits.texts + 1000));
  });
}
