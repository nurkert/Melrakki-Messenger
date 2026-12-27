// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

/// A mail from pieces that mean something, half of them damaged afterwards. The
/// same [seed] always gives the same one. [word] stands wherever a sender can
/// write something.
Uint8List randomMail(int seed, {String word = 'word'}) {
  final random = Random(seed);
  T one<T>(List<T> all) => all[random.nextInt(all.length)];

  final names = [
    'From',
    'To',
    'Cc',
    'Reply-To',
    'Subject',
    'Date',
    'Message-ID',
    'References',
    'List-Id', //
    'List-Unsubscribe',
    'Content-ID',
    'Content-Disposition',
    'Content-Transfer-Encoding',
    'X-$word', 'content-type ', '', ' $word',
  ];
  final values = [
    '$word <$word@example.org>',
    '"$word, <a" <$word@example.org>, b: c@$word.example;',
    '$word@example.org ($word@example.net)',
    '<$word> <$word@x.example>',
    '=?utf-8?q?$word=E2=80=AE?=',
    '=?utf-8?b?w?= =?$word?q?x?=',
    '(((("$word',
    '<https://$word.example/>, <mailto:$word@x.example>',
    'inline; filename="../$word.pdf.exe"',
    "attachment; filename*0*=utf-8''$word%; filename*1=x",
    'base64',
    'quoted-printable',
    word,
    'Tue, 01 Dec 2026 10:00:00 +0100',
    '<$word@example.org> <b@c>',
    '\u{1F600}$word\u202E',
    '',
  ];
  final types = [
    'text/plain; charset=utf-8',
    'text/plain; format=flowed; delsp=yes',
    'text/html; charset=iso-2022-jp',
    'text/html',
    'image/png; name=$word.png',
    'image/svg+xml',
    'text/calendar; method=$word',
    'message/rfc822',
    'application/ms-tnef',
    'application/pkcs7-mime',
    'message/partial',
    '$word/$word',
    '/',
  ];
  final lines = [
    'A line with $word',
    '> quoted $word',
    '>> $word ',
    '-- ',
    '-----$word-----',
    'Von: $word',
    'An: $word',
    '<p>$word</p><img src="cid:$word">',
    base64.encode(utf8.encode(word)),
    '=C3=BC=',
    '--b',
    '--b0--',
    '',
    'On $word wrote:',
    '<meta charset=$word>',
    '\u0000$word',
  ];

  String headers(String type) => [
    'Content-Type: $type',
    for (var i = random.nextInt(6); i > 0; i--)
      '${one(names)}: ${one(values)}${one(['', '', '\r\n ', '\r\n\t$word'])}',
  ].join('\r\n');

  String part(int depth) {
    if (depth < 5 && random.nextInt(3) == 0) {
      final kind = one([
        'mixed',
        'alternative',
        'related',
        'signed',
        'digest',
        word,
      ]);
      final parts = [
        for (var i = random.nextInt(4); i > 0; i--)
          '--b$depth\r\n${part(depth + 1)}\r\n',
      ].join();
      return '${headers('multipart/$kind; boundary=b$depth')}\r\n\r\n$parts--b$depth--\r\n';
    }
    final text = [for (var i = random.nextInt(12); i > 0; i--) one(lines)];
    return '${headers(one(types))}\r\n\r\n${text.join('\r\n')}';
  }

  final mail = [...utf8.encode('From: a@example.org\r\n${part(0)}')];
  if (random.nextBool()) {
    for (var i = 1 + random.nextInt(4); i > 0; i--) {
      final at = random.nextInt(mail.length);
      switch (random.nextInt(4)) {
        case 0:
          mail.removeAt(at);
        case 1:
          mail.insert(at, random.nextInt(256));
        case 2:
          mail[at] = random.nextInt(256);
        case _:
          final end = min(mail.length, at + random.nextInt(100));
          mail.insertAll(random.nextInt(mail.length), mail.sublist(at, end));
      }
      if (mail.isEmpty) break;
    }
  }
  return Uint8List.fromList(mail);
}
