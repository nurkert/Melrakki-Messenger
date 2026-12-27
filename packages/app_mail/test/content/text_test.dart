// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/file_names.dart';
import 'package:app_mail/src/content/plain_text.dart';
import 'package:test/test.dart';

import '../support/reading.dart';

void main() {
  TextPart partOf(String text) => TextPart(text, marks: marksOf(text));

  group('format=flowed', () {
    test('the examples of RFC 3676, sections 4.5 and 5.1', () {
      expect(
        unflow(
          '> Thou villainous ill-breeding spongy dizzy-eyed \n'
          '> reeky elf-skinned pigeon-egg! \n'
          '>> Thou artless swag-bellied milk-livered \n'
          '>> dismal-dreaming idle-headed scut!\n'
          '>>> Thou errant folly-fallen spleeny reeling-ripe \n'
          '>>> unmuzzled ratsbane!\n'
          '>>>> Henceforth, the coding style is to be strictly \n'
          '>>>> enforced, including the use of only upper case.\n'
          '>>>>> I\'ve noticed a lack of adherence to the coding \n'
          '>>>>> styles, of late.\n'
          '>>>>>> Any complaints?',
        ),
        '> Thou villainous ill-breeding spongy dizzy-eyed reeky elf-skinned pigeon-egg! \n'
        '>> Thou artless swag-bellied milk-livered dismal-dreaming idle-headed scut!\n'
        '>>> Thou errant folly-fallen spleeny reeling-ripe unmuzzled ratsbane!\n'
        '>>>> Henceforth, the coding style is to be strictly enforced, including the use of only upper case.\n'
        ">>>>> I've noticed a lack of adherence to the coding styles, of late.\n"
        '>>>>>> Any complaints?',
      );
    });

    test('lines that were protected, and those that do not flow', () {
      expect(
        unflow(' From me\n > no quote\n  two'),
        'From me\n> no quote\n two',
      );
      expect(unflow('one\ntwo \nthree\n\nfour'), 'one\ntwo three\n\nfour');
    });

    test('delsp takes the space away', () {
      expect(unflow('漢字 \nかな', deletesSpace: true), '漢字かな');
    });

    test('a signature is not joined', () {
      expect(unflow('Bye \n-- \nAnn \nLee'), 'Bye \n-- \nAnn Lee');
    });

    test('only where the mail says so', () {
      const text = '\n\none \ntwo';
      expect(
        textOf(contentOf('Content-Type: text/plain; format=flowed$text')),
        'one two',
      );
      expect(
        textOf(
          contentOf('Content-Type: text/plain; Format=Flowed; DelSp=yes$text'),
        ),
        'onetwo',
      );
      expect(textOf(contentOf('Content-Type: text/plain$text')), 'one \ntwo');
    });
  });

  group('marks', () {
    test('quotes by their depth, with the line that introduces them', () {
      expect(
        marked(
          partOf('Yes!\n\nOn Monday Ann wrote:\n> Lunch?\n>> Hungry\n> \nFine'),
        ),
        [
          (TextMarkKind.quote, 'On Monday Ann wrote:\n> Lunch?\n'),
          (TextMarkKind.quote, '>> Hungry\n'),
          (TextMarkKind.quote, '> \n'),
        ],
      );
      expect(marksOf('> > > a').single.depth, 3);
      expect(marksOf('Am 1.12. schrieb Ann:\n\n> a').single.start, 0);
      expect(marksOf('No colon\n> a').single.start, 9);
      expect(marksOf('a > b'), isEmpty);
    });

    test('the last signature, up to a quote behind it', () {
      expect(marked(partOf('a\n-- \nAnn\n-- \nList\n')), [
        (TextMarkKind.signature, '-- \nList\n'),
      ]);
      expect(marked(partOf('a\n-- \nAnn\n> b\n')), [
        (TextMarkKind.signature, '-- \nAnn\n'),
        (TextMarkKind.quote, '> b\n'),
      ]);
      expect(marksOf('--- \na\n---\n'), isEmpty);
    });

    test('a mail that is passed on below a line of dashes', () {
      for (final line in [
        '-----Original Message-----',
        '---------- Forwarded message ---------',
        '________________________________',
      ]) {
        expect(
          marked(
            partOf('FYI\n\n$line\nVon: Ann\nGesendet: Montag\n\nText\n> x'),
          ),
          [
            (
              TextMarkKind.original,
              '$line\nVon: Ann\nGesendet: Montag\n\nText\n> x',
            ),
          ],
        );
      }
      expect(marksOf('a\n---------- b ---------\nno headers\nhere\n'), isEmpty);
    });

    test('marks lie one behind the other, and nothing is cut away', () {
      final text =
          'a:\n${[for (var i = 0; i < 9000; i++) '${'>' * (i % 70)} x'].join('\n')}\n-- \nend';
      final marks = marksOf(text);
      expect(marks.length, ContentLimits.marks);
      var last = 0;
      for (final mark in marks) {
        expect(mark.start, greaterThanOrEqualTo(last));
        expect(mark.end, greaterThan(mark.start));
        expect(mark.depth, lessThanOrEqualTo(ContentLimits.quoteDepth));
        last = mark.end;
      }
      expect(last, lessThanOrEqualTo(text.length));
    });
  });

  test('control characters are no text', () {
    expect(
      cleanText('a\r\nb\rc\u0000\u0007d\te\u2028f\u000Cg'),
      'a\nb\ncd\te\nfg',
    );
  });

  group('file names', () {
    test('are safe to save under', () {
      for (final (written, safe) in [
        ('Invoice.pdf', 'Invoice.pdf'),
        (r'C:\Users\a\x.pdf', 'x.pdf'),
        ('../../.ssh/config', 'config'),
        ('/etc/passwd', 'passwd'),
        ('..', ''),
        ('.bashrc', 'bashrc'),
        ('a\u202Efdp.exe', 'afdp.exe'),
        ('a\u0000b\r\nc.txt', 'a b c.txt'),
        ('a.pdf${' ' * 200}.exe', 'a.pdf.exe'),
        ('con.txt', '_con.txt'),
        ('LPT1', '_LPT1'),
        ('con .tar.gz', '_con .tar.gz'),
        ('COM¹.txt', '_COM¹.txt'),
        (r'CONOUT$', r'_CONOUT$'),
        ('console.txt', 'console.txt'),
        ('a:b|c?.txt', 'a_b_c_.txt'),
        ('\u{1F98A} fox.png', '\u{1F98A} fox.png'),
      ]) {
        expect(safeFileName(written), safe);
      }
      final long = safeFileName('${'x' * 100000}.pdf');
      expect(long.length, lessThanOrEqualTo(100));
      expect(long, endsWith('.pdf'));
      // Four bytes for each. A file system takes 255.
      final wide = safeFileName('${'\u{1F98A}' * 100}.pdf');
      expect(utf8.encode(wide).length, lessThanOrEqualTo(200));
      expect(wide, endsWith('\u{1F98A}.pdf'));
    });

    test('that deceive are told apart from ordinary ones', () {
      for (final odd in [
        'invoice.pdf.exe', 'photo.JPG .scr', 'a.docx.html', '../a.pdf', //
        'a\u202Efdp.exe', 'a.pdf${' ' * 30}.exe', 'a\u200B.pdf', 'x' * 300,
        '\u3164', 'nul.pdf', 'a\tb.pdf', 'a.pdf\u3000.exe', 'con .pdf',
        'a.pdf${'\u2003' * 30}.exe', 'a.pdf${'\u2800' * 30}.exe',
        'a.pdf\u200C.exe', 'a.pdf\uFE0F.exe', 'a\u2024pdf.exe',
      ]) {
        expect(isOddFileName(odd), isTrue, reason: odd);
      }
      for (final plain in [
        '', 'Invoice.pdf', 'backup.tar.gz', 'letter.pdf.p7s', 'v1.2.pdf', //
        'Offer 12.3.2026.pdf', 'table.csv.gz', 'Grüße.docx', 'مرحبا.pdf',
        '\u{1F469}\u200D\u{1F4BB}.png',
      ]) {
        expect(isOddFileName(plain), isFalse, reason: plain);
      }
    });
  });

  group('source', () {
    test('also shows joiners, which are honest elsewhere', () {
      expect(
        readableSource(utf8.encode('a\u200Cb\uFE0Fc\u034F')),
        'a‹U+200C›b‹U+FE0F›c‹U+034F›',
      );
    });

    test('writes out what cannot be seen', () {
      expect(
        readableSource(
          Uint8List.fromList([
            ...utf8.encode('A: ü\u202E\u{1F98A}\u200B\r\n\t'),
            0,
            0x0D,
            0x7F,
            0xFF,
            0xC3,
            0x28,
            0xED,
            0xA0,
            0x80,
            0xC0,
            0xAF,
            0xF0,
            0x9F,
            0x41,
            0xE0,
            0x80,
            0x80,
          ]),
        ),
        'A: ü‹U+202E›\u{1F98A}‹U+200B›\n\t␀␍␡‹FF›‹C3›(‹ED›‹A0›‹80›‹C0›‹AF›‹F0›‹9F›A‹E0›‹80›‹80›',
      );
    });

    test('has the exact bytes, page by page', () {
      final bytes = utf8.encode('ü€\u{1F98A}' * 30000);
      final source = MailSource(bytes);
      expect(identical(source.bytes, bytes), isTrue);
      expect(source.pageCount, 5);
      final pages = [for (var i = 0; i < 5; i++) source.pageBytes(i)];
      expect(pages.expand((page) => page), bytes);
      expect(
        [for (var i = 0; i < 5; i++) source.pageText(i)].join(),
        utf8.decode(bytes),
      );
      expect(MailSource(Uint8List(0)).pageText(0), '');
      expect(() => source.pageText(5), throwsRangeError);
      final broken = MailSource(Uint8List(200000)..fillRange(0, 200000, 0x80));
      expect(broken.pageBytes(1).length, MailSource.pageSize);
    });
  });
}
