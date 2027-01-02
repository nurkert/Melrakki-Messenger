// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A formatted text comes from a stranger, and everything in it is their word.
import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/formatted_body.dart';
import 'package:flutter_test/flutter_test.dart';

String _span(ShownSpan span) => [
  if (span.isBold) 'b',
  if (span.isItalic) 'i',
  if (span.isCode) 'c',
  if (span.isStruck) 's',
  if (span.link case final link?) '<${link.target}>',
  '"${span.text.replaceAll('\n', '/')}"',
].join();

String _block(ShownBlock block) => switch (block) {
  ShownText(:final spans, :final heading, :final isPreformatted) => [
    if (heading > 0) 'h$heading ',
    if (isPreformatted) 'pre ',
    spans.map(_span).join(' '),
  ].join(),
  ShownList(:final items, :final isOrdered, :final start) =>
    '${isOrdered ? start : '*'}[${items.map(_all).join('; ')}]',
  ShownQuote(:final children) => '>[${_all(children)}]',
  ShownTable(:final rows) =>
    '|${rows.map((row) => row.map((c) => '${c.isHeader ? '!' : ''}${_all(c.children)}').join(' & ')).join(' | ')}|',
  ShownPicture() => 'picture',
  ShownLine() => '---',
};

String _all(Iterable<ShownBlock> blocks) => blocks.map(_block).join(', ');

String? _read(String source, {String Function(String)? named}) =>
    switch (readFormatted(source, named: named)) {
      null => null,
      final blocks => _all(blocks),
    };

List<LinkDoubt> _doubts(String address, String text) => [
  for (final link in linksOf(
    readFormatted('<b>x</b> <a href="$address">$text</a>')!,
  ))
    ...link.doubts,
];

void main() {
  test('what an assistant writes', () {
    expect(
      _read(
        '<h2>The plan</h2>\n<p>It is <strong>ready</strong>, <em>almost</em> '
        'and <del>not</del> with <code>a  b</code>.</p>\n<ul>\n<li>one</li>\n'
        '<li><p>two</p>\n<ol start="3">\n<li>deeper</li>\n</ol>\n</li>\n</ul>\n'
        '<hr>\n<blockquote>\n<p>said</p>\n</blockquote>\n'
        '<pre><code class="language-dart">void main() {\n\tprint(1);\n}\n'
        '</code></pre>\n'
        '<table><thead><tr><th>a</th><th>b</th></tr></thead>'
        '<tbody><tr><td>1</td><td><b>2</b></td></tr></tbody></table>',
      ),
      'h2 "The plan", '
      '"It is " b"ready" ", " i"almost" " and " s"not" " with " c"a b" ".", '
      '*["one"; "two", 3["deeper"]], ---, >["said"], '
      'pre c"void main() {/    print(1);/}", '
      '|!"a" & !"b" | "1" & b"2"|',
    );
  });

  test('plain words stay plain, as they are without a format', () {
    for (final source in [
      '<p>Hello</p><p>there</p>',
      'Hello<br>there',
      '<span style="color:red">red</span>',
      '<font color="#ff0000">red</font>',
      '<a href="https://example.org/a">https://example.org/a</a>',
      '',
      '<p></p>',
    ]) {
      expect(_read(source), isNull, reason: source);
    }
  });

  test('is only read with its format, and up to a size', () {
    Object? read(Object? format, Object? body) =>
        formattedIn({'format': format, 'formatted_body': body});
    const html = 'org.matrix.custom.html';
    expect(read(html, '<b>x</b>'), isNotNull);
    expect(read('text/html', '<b>x</b>'), isNull);
    expect(read(html, 7), isNull);
    expect(read(html, 'no element'), isNull);
    expect(read(html, '<b>${'x' * 65536}</b>'), isNull);
  });

  test('a line end and the gaps of the source', () {
    expect(_read('<b> a </b> b<br>\n  c'), 'b"a " "b/c"');
    expect(_read('<pre>\n\n  a\n\n b \n\n</pre>'), 'pre c"  a// b"');
  });

  test('a small number is told from the one beside it', () {
    expect(_read('<b>2<sup>10</sup></b> H<sub>2</sub>O'), 'b"2^10" " H_2O"');
  });

  test('nothing that could do something gets through', () {
    expect(
      _read(
        '<b>a</b><script>x()</script><style>p{}</style><iframe>f</iframe>'
        '<svg><text>s</text></svg><form><input value="v">w</form>'
        '<img src="https://example.org/spy" alt="cat"> '
        '<mx-reply><blockquote>old</blockquote></mx-reply>end',
      ),
      'b"a" "cat end"',
    );
  });

  test('a hidden end of a story is not told', () {
    expect(_read('<b>x</b> <span data-mx-spoiler>he wins</span>'), isNull);
  });

  group('links', () {
    test('lead to pages and Matrix only', () {
      expect(
        _read(
          '<a href="https://example.org/">page</a> '
          '<a href="java\nscript:x()">script</a> '
          '<a href="file:///etc">file</a> <a href="tel:1">call</a> '
          '<a href="matrix:u/ben:example.org">Ben</a> <a>none</a>',
        ),
        '<https://example.org/>"page" " script file call " '
        '<matrix:u/ben:example.org>"Ben" " none"',
      );
    });

    test('are found in the words too, but not in code', () {
      expect(
        _read(
          '<b>see</b> https://example.org/a. '
          '<code>https://example.org/b</code>',
        ),
        'b"see" " " <https://example.org/a>"https://example.org/a" ". " '
        'c"https://example.org/b"',
      );
    });

    test('that name another place are in doubt', () {
      const page = 'https://example.org/a';
      expect(_doubts(page, 'https://bank.example/'), [LinkDoubt.otherPlace]);
      expect(_doubts(page, 'see www.bank.example'), [LinkDoubt.otherPlace]);
      expect(_doubts(page, 'https://EXAMPLE.org'), isEmpty);
      expect(_doubts(page, 'www.example.org'), isEmpty);
      expect(_doubts(page, 'notes.md'), isEmpty);
      expect(_doubts('https://bank.example@example.org/', 'here'), [
        LinkDoubt.hiddenPlace,
      ]);
    });
  });

  test('names are those that people have here, but not in code', () {
    expect(
      _read(
        '<a href="https://matrix.to/#/@ben:example.org">Ben B.</a> '
        '<code>Ben B.</code>',
        named: (text) => text.replaceAll('Ben B.', 'Ben'),
      ),
      '<https://matrix.to/#/@ben:example.org>"Ben" " " c"Ben B."',
    );
  });

  test('what is made to take long ends soon', () {
    final watch = Stopwatch()..start();
    for (final source in [
      '<b>' * 20000,
      '<b><i><a href=x>' * 2000 + '<p>x' * 5000,
      '<div>' * 12000,
      '<ul><li>' * 7000,
      '<blockquote>' * 5000,
      '<table><tr><td>' * 4000,
      '<table>${'<tr>${'<td>x</td>' * 20}</tr>' * 20}</table>',
      '<${'a' * 60000}>',
      '<a ' * 20000,
      '<a href="' * 7000,
      '<b>&#${'9' * 60000};</b>'.substring(0, 60000),
      '&amp' * 15000,
      '<b>x</b>${'<br>' * 15000}',
      '<!--' * 15000,
      '<b>x</b>${' ' * 60000}',
      '<pre>${' \n' * 30000}x</pre>',
      '<b>x</b>${'www.' * 15000}',
      '<a href="https://example.org">${'https://' * 7000}</a>',
      '<b>x</b>${'https://a.b/' * 5000}',
    ]) {
      _read(source);
    }
    // Each is far below a second, also on a slow computer.
    expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
  });
}
