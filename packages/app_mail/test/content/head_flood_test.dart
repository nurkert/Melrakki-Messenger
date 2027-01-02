// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Headers that were written to cost time. Whoever reads them together with
// others must not keep those away.
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_mail/src/content/mail_reader.dart';
import 'package:test/test.dart';

Uint8List _head(String name, String value) => utf8.encode(
  '${name == 'From' ? '' : 'From: Ben <ben@example.net>\r\n'}'
  'To: anna@example.org\r\nDate: Tue, 03 Mar 2026 12:00:00 +0000\r\n'
  'Message-ID: <1@example.net>\r\n'
  '${name == 'Subject' ? '' : 'Subject: Hi\r\n'}$name: $value\r\n\r\n',
);

/// As a mail server lets it through: no line has more than 998 letters.
String _folded(String text) => [
  for (var at = 0; at < text.length; at += 900)
    text.substring(at, at + 900 > text.length ? text.length : at + 900),
].join('\r\n ');

String _blanks(int count) => '\r\n${' ' * 898}' * (count ~/ 900);

void main() {
  const size = 240 * 1000;
  final fills = <String, String Function(int)>{
    'blanks': (n) => 'a@example.net${_blanks(n)}x y',
    'blanks behind brackets': (n) => '<a@example.net>${_blanks(n)}x',
    'blanks in brackets': (n) => '<${_blanks(n)}x y>',
    'quotes': (n) => '${_folded('"' * n)}<a@example.net>',
    'open brackets': (n) => _folded('<' * n),
    'signs of addresses': (n) => _folded('@' * n),
    'colons': (n) => _folded('a:' * (n ~/ 2)),
    'commas': (n) => _folded('a,' * (n ~/ 2)),
    'comments': (n) => _folded('(' * n),
    'words': (n) => _folded('a' * n),
    'one word': (n) => 'a' * n,
    'dots': (n) => _folded('a.' * (n ~/ 2)),
    'encoded words': (n) => _folded('=?utf-8?q?a?= ' * (n ~/ 14)),
  };
  const names = [
    'From', 'To', 'Subject', 'List-Id', 'List-Post', 'List-Unsubscribe', //
    'References', 'Return-Path', 'Precedence', 'Auto-Submitted', 'Reply-To',
    'Date', 'Message-ID',
  ];

  for (final name in names) {
    test('$name is read in time, whatever it is filled with', () async {
      for (final MapEntry(key: fill, value: make) in fills.entries) {
        final [read] = await readHeads([
          _head(name, make(size)),
        ], together: const Duration(seconds: 5));
        expect(read, isNotNull, reason: fill);
      }
    });
  }

  test(
    'one that takes too long is left out, and the others are read',
    () async {
      // So short that only the small ones can be done.
      final long = _head('Subject', _folded('=?utf-8?q?a?= ' * 15000));
      final good = _head('From', 'Lena <lena@example.net>');
      final read = await readHeads(
        [good, for (var i = 0; i < 40; i++) long, good],
        together: const Duration(milliseconds: 1),
        alone: const Duration(seconds: 2),
      );
      expect(read, hasLength(42));
      expect(read.first!.author!.address, 'lena@example.net');
      expect(read.last!.author!.address, 'lena@example.net');
      // Far more than an isolate can do in that time, even before it has begun.
      final much = _head('Subject', _folded('=?utf-8?q?a?= ' * 400000));
      const short = Duration(milliseconds: 1);
      expect(await readHeads([much], together: short, alone: short), [
        null,
      ], reason: 'the answer always comes');
      // The device can have slept the first time, also if it is only one mail.
      final [again] = await readHeadsInTime([good], together: Duration.zero);
      expect(again.head!.author!.address, 'lena@example.net');
      expect(
        (await readHeadsInTime(
          [much, much],
          together: short,
          alone: short,
        )).map((one) => one.isLate),
        [true, true],
      );
      final [found, none] = await readHeadsInTime([good, Uint8List(0)]);
      expect((found.isLate, none.head, none.isLate), (false, null, false));
    },
  );
}
