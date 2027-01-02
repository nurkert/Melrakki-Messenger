// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The HTML beside a mail in which the user has typed signs for bold and the like.
import 'dart:math';

import 'package:app_mail/src/sending/formatted.dart';
import 'package:test/test.dart';

/// What stands in the body, on one line.
String? _body(String text, {String below = ''}) =>
    formattedMail(text, below: below)
        ?.split('<body dir="auto">\n')
        .last
        .split('</body>')
        .first
        .replaceAll('\n', '');

void main() {
  test('each sign becomes what it means', () {
    for (final (text, html) in [
      ('a **bold** word', '<p>a <strong>bold</strong> word</p>'),
      ('*one* and _two_', '<p><em>one</em> and <em>two</em></p>'),
      ('***both***', '<p><em><strong>both</strong></em></p>'),
      ('run `a < b` now', '<p>run <code>a &lt; b</code> now</p>'),
      ('- Cheese\n- Bread', '<ul><li>Cheese</li><li>Bread</li></ul>'),
      (
        '3. Cheese\n4. Bread',
        '<ol start="3"><li>Cheese</li><li>Bread</li></ol>',
      ),
      (
        'He wrote:\n> Come\n> early\n\nYes',
        '<p>He wrote:</p><blockquote type="cite"><p>Come<br>early</p>'
            '</blockquote><p>Yes</p>',
      ),
      (
        'the [hut](https://huts.example.org/a?b=1&c=2)',
        '<p>the <a href="https://huts.example.org/a?b=1&amp;c=2">hut</a></p>',
      ),
      (
        '[mail](mailto:lea@example.net)',
        '<p><a href="mailto:lea@example.net">mail</a></p>',
      ),
      ('```\na  *b*\n<c>\n```', '<pre>a  *b*&lt;c&gt;</pre>'),
      // Lines stay lines, and an address is one to press.
      (
        '**Hut**\nFriday\n\nhttps://huts.example.org/a.',
        '<p><strong>Hut</strong><br>Friday</p>'
            '<p><a href="https://huts.example.org/a">'
            'https://huts.example.org/a</a>.</p>',
      ),
    ]) {
      expect(_body(text), html, reason: text);
    }
  });

  test('without a sign there is none', () {
    for (final text in [
      '',
      'Hello\nLea',
      'See https://huts.example.org/a_b_c and <https://huts.example.org>',
      '5 * 3 * 2',
      '5*3*2 = 30',
      'a_file_name.txt, __init__, **',
      '+ 49 171 392 0012',
      '# 1 is not a heading\n---\nnor this\n===',
      '    four blanks',
      '<b>no</b> &amp; no',
      'a footnote *',
    ]) {
      expect(formattedMail(text), isNull, reason: text);
    }
  });

  test('what would read differently stays plain', () {
    for (final text in [
      // The numbers would be others.
      '1. **Cheese**\n1. Bread',
      '**a** 2. b\n\n3. x\n5. y',
    ]) {
      expect(formattedMail(text), isNull, reason: text);
    }
  });

  test('nothing that is typed becomes markup, or leads to a script', () {
    for (final (text, html) in [
      (
        '**<script>alert(1)</script>**',
        '<p><strong>&lt;script&gt;alert(1)&lt;/script&gt;</strong></p>',
      ),
      (
        '**x** [a](javascript:alert(1))',
        '<p><strong>x</strong> [a](javascript:alert(1))</p>',
      ),
      (
        '**x** [a](https://x.example/"onmouseover="b)',
        '<p><strong>x</strong> '
            '<a href="https://x.example/%22onmouseover=%22b">a</a></p>',
      ),
      (
        '**x** ![a](https://x.example/p.png)',
        '<p><strong>x</strong> !<a href="https://x.example/p.png">a</a></p>',
      ),
      ('**x** &lt;', '<p><strong>x</strong> &amp;lt;</p>'),
    ]) {
      expect(_body(text), html, reason: text);
    }
  });

  test('what stands below keeps its signs', () {
    expect(
      _body(
        '**Yes**',
        below:
            '-- \nAnna *Berg*\n\nLea, 2026-12-24 09:05 UTC:\n'
            '> Is **it** there?\n> <b>\n>\n>> - Older',
      ),
      '<p><strong>Yes</strong></p>'
      '<p>-- <br>Anna *Berg*</p><p>Lea, 2026-12-24 09:05 UTC:</p>'
      '<blockquote type="cite"><p>Is **it** there?<br>&lt;b&gt;</p>'
      '<blockquote type="cite"><p>- Older</p></blockquote></blockquote>',
    );
    // Others have written it, so it is no reason for HTML either.
    expect(formattedMail('Yes', below: '> **it**'), isNull);
    const passedOn =
        '\n\n---------- Forwarded mail ----------\nFrom: Lea\n\n- **it**';
    expect(formattedMail('Look$passedOn'), isNull);
    expect(
      _body('**Look**$passedOn'),
      '<p><strong>Look</strong></p>'
      '<p>---------- Forwarded mail ----------<br>From: Lea</p>'
      '<p>- **it**</p>',
    );
  });

  test('whatever is typed ends, and is escaped', () {
    final random = Random(7);
    const pieces = [
      '*', '**', '_', '`', '```\n', '[', '](', ')', 'https://a.example', //
      '> ',
      '- ',
      '1. ',
      '\n',
      '\n\n',
      ' ',
      'word',
      '<',
      '>',
      '&',
      '"',
      '\u{1F98A}',
      '    ', '+ ', '\t', 'ü', 'x1',
    ];
    for (var i = 0; i < 4000; i++) {
      final text = [
        for (var n = random.nextInt(30); n >= 0; n--)
          pieces[random.nextInt(pieces.length)],
      ].join();
      final html = formattedMail(text);
      if (html == null) continue;
      final tags = RegExp('<[^>]*>').allMatches(html).map((tag) => tag[0]!);
      for (final tag in tags) {
        expect(
          tag,
          matches(
            RegExp(
              r'^<(!DOCTYPE html|/?html|/?head|meta charset="utf-8"'
              r'|body dir="auto"|/body|/?(p|strong|em|code|pre|ul|ol|li|a)|br'
              r'|ol start="\d+"|blockquote type="cite"|/blockquote'
              r'|a href="(https?://|mailto:)[^"<>]*")>$',
            ),
          ),
          reason: text,
        );
      }
    }
  });

  test('many signs do not hold anybody up', () {
    final clock = Stopwatch()..start();
    for (final piece in ['*a ', '[', '`', '> ', '- a\n', '_a*', '![](']) {
      formattedMail(piece * (49999 ~/ piece.length));
    }
    printOnFailure('${clock.elapsed}');
    expect(clock.elapsed, lessThan(const Duration(seconds: 20)));
  });

  test('words that name another place are no link', () {
    const evil = 'https://evil.example/login';
    for (final (words, target) in [
      ('www.bank.example', evil),
      ('https://www.bank.example', evil),
      ('Sign in at bank.com now', evil),
      ('www\u200B.bank.example', evil),
      ('www\uFF0Ebank.example', evil),
      ('www\u3002bank\u3002example', evil),
      ('anna@bank.com', evil),
      ('www.bank.example', 'mailto:eve@evil.example'),
      ('anna@bank.com', 'mailto:eve@evil.example'),
      ('${'a ' * 300}www.bank.example', evil),
      ('the bank', 'https://www.bank.example@evil.example/'),
    ]) {
      final html = formattedMail('**x** [$words]($target)') ?? '';
      // What stands there as an address leads to itself.
      for (final link in RegExp(
        '<a href="([^"]*)">([^<]*)</a>',
      ).allMatches(html)) {
        expect(link[1], link[2], reason: '$words $target');
      }
    }
    for (final (words, target) in [
      ('the hut', 'https://huts.example.org/a'),
      ('huts.com', 'https://www.huts.com/a'),
      ('https://huts.example.org', 'https://huts.example.org/a'),
      ('plan.pdf', 'https://huts.example.org/plan.pdf'),
      ('lea@example.net', 'mailto:lea@example.net'),
    ]) {
      expect(
        formattedMail('[$words]($target)'),
        contains('<a href="$target">$words</a>'),
        reason: words,
      );
    }
  });

  group('words of somebody else become no link with other words', () {
    const passed =
        'From: Bank <x@evil.example>\n\n'
        '[www.bank.example](https://evil.example/login)';
    for (final line in [
      '---------- Forwarded mail ----------',
      'FYI ---------- Forwarded mail ----------',
      '---------- Forwarded mail ---------- ',
      'see below',
    ]) {
      test('"$line"', () {
        final html = formattedMail('Look at this\n\n$line\n$passed') ?? '';
        expect(html, isNot(contains('>www.bank.example</a>')), reason: html);
      });
    }
  });
}
