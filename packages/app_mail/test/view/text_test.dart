// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart' hide TextMark;
import 'package:app_mail/src/content/plain_text.dart';
import 'package:app_mail/src/view/links.dart';
import 'package:app_mail/src/view/pieces.dart';
import 'package:app_mail/src/view/text_reader.dart';
import 'package:app_mail/src/view/view_limits.dart';
import 'package:test/test.dart';

List<ShownBlock> _read(String text) =>
    readText(text, marksOf(text), links: LinkReader());

List<ShownPiece> _cut(ShownBlock block) => cutBlocks([block]).pieces;

String _textOf(ShownPiece piece) => plainTextOf([piece.block]);

void main() {
  test('paragraphs, and quotes within quotes', () {
    final blocks = _read(
      'Yes.\nAt noon.\n\nBob wrote:\n> Lunch?\n> > Hungry?\n> Yes\n\n-- \nAda\n',
    );
    expect(blocks, hasLength(3));
    expect(plainTextOf([blocks[0]]), 'Yes.\nAt noon.');
    final quote = blocks[1] as ShownQuote;
    expect(plainTextOf([quote.children.first]), 'Bob wrote:\nLunch?');
    expect(plainTextOf([quote.children[1]]), 'Hungry?');
    expect(quote.children[1], isA<ShownQuote>());
    expect(plainTextOf([quote.children[2]]), 'Yes');
    expect(plainTextOf([blocks[2]]), '-- \nAda');
  });

  test('what stands below a border is a quote', () {
    final blocks = _read(
      'New\n\n-----Original Message-----\nFrom: Bob\nSubject: x\n\nOld\n',
    );
    expect(blocks.last, isA<ShownQuote>());
    expect(plainTextOf([blocks.last]), contains('Old'));
  });

  test('addresses are links, and nothing else is', () {
    final text =
        _read(
              'See https://lantern.example/a, not www.lantern.example or '
              'javascript:x',
            ).single
            as ShownText;
    final linked = text.spans.where((span) => span.link != null).single;
    expect(linked.text, 'https://lantern.example/a');
    expect(linked.link!.doubts, isEmpty);
  });

  test('letters that nobody sees are left out', () {
    expect(plainTextOf(_read('a\u202Eb\u200Bc')), 'abc');
    expect(_read('\u200B\n\u2060'), isEmpty);
  });

  test('no tower of signs stands on a letter', () {
    final tower = 'a${'\u0300' * 300}b';
    expect(plainTextOf(_read(tower)), 'a${'\u0300' * 4}b');
    // Words that need some keep them: Hebrew with points, and Thai.
    const words = 'שָּׁלוֹם ที่นี่ é';
    expect(plainTextOf(_read(words)), words);
  });

  group('pieces', () {
    test('a long text is cut between words and loses none', () {
      final words = [for (var i = 0; i < 5000; i++) 'word$i'].join(' ');
      final pieces = _cut(ShownText([ShownSpan(words)]));
      expect(pieces.map(_textOf).join(), words);
      expect(pieces.first.isContinued, isFalse);
      for (final piece in pieces.skip(1)) {
        expect(_textOf(piece).length, lessThanOrEqualTo(ViewLimits.piece));
        expect(_textOf(piece), startsWith('word'));
        expect(piece.isContinued, isTrue);
      }
    });

    test('one word without an end is cut, but no letter is', () {
      final word = '😀' * 3000;
      final pieces = _cut(ShownText([const ShownSpan('a'), ShownSpan(word)]));
      expect(pieces.map(_textOf).join(), 'a$word');
      for (final piece in pieces) {
        expect(_textOf(piece).length, lessThanOrEqualTo(ViewLimits.piece));
        final end = _textOf(piece).codeUnits.last;
        expect(end & 0xFC00, isNot(0xD800));
      }
    });

    test('a space just behind the last letter that fits begins the next', () {
      final text = '${'a' * 700} ${'b' * 499} c';
      final pieces = _cut(ShownText([ShownSpan(text)]));
      expect(pieces.map(_textOf).join(), text);
      expect(_textOf(pieces.first).length, lessThanOrEqualTo(ViewLimits.piece));
    });

    test('many lines and many looks are cut as well', () {
      final lines = _cut(
        ShownText([ShownSpan('\n' * 1000)], isPreformatted: true),
      );
      expect(lines.length, inInclusiveRange(25, 30));
      final looks = _cut(
        ShownText([
          for (var i = 0; i < 1000; i++) ShownSpan('a', isBold: i.isEven),
        ]),
      );
      expect(looks, hasLength(10));
    });

    test('a list, a quote and their marks', () {
      final pieces = cutBlocks([
        const ShownQuote([
          ShownList(
            [
              [
                ShownText([ShownSpan('one')]),
                ShownText([ShownSpan('more')]),
              ],
              [
                ShownList([
                  [
                    ShownText([ShownSpan('deep')]),
                  ],
                ], isOrdered: false),
              ],
            ],
            isOrdered: true,
            start: 3,
          ),
        ]),
      ]).pieces;
      expect(
        [for (final p in pieces) (p.marker, p.indent, p.quotes, _textOf(p))],
        [('3.', 1, 1, 'one'), (null, 1, 1, 'more'), ('•', 2, 1, 'deep')],
      );
    });

    test('a table becomes rows that share their columns', () {
      ShownCell cell(String text) => ShownCell([
        ShownText([ShownSpan(text)]),
      ]);
      final pieces = _cut(
        ShownTable([
          [cell('a'), cell('b' * 100)],
          [cell('c' * 10), cell('d')],
          [cell('long ' * 1000), cell('e')],
          [cell('f')],
        ]),
      );
      final rows = [
        for (final piece in pieces)
          if (piece.block case final ShownTable table) table,
      ];
      expect(rows, hasLength(3));
      expect(rows.map((row) => row.columns).toSet(), hasLength(1));
      // The longest text counts, but none for more than 40 letters.
      expect(rows.first.columns, [40.0, 40.0]);
      // The row that is too large goes on as text.
      expect(pieces.map(_textOf).join(), contains('long long'));
      expect(pieces.length, greaterThan(6));
    });

    test('a wide table is no table on a phone', () {
      final wide = ShownTable([
        [
          for (var i = 0; i < 40; i++)
            ShownCell([
              ShownText([ShownSpan('$i')]),
            ]),
        ],
      ]);
      expect(_cut(wide).where((p) => p.block is ShownTable), isEmpty);
      expect(_cut(wide), hasLength(40));
    });

    test('there is an end to it', () {
      final (:pieces, :isCut) = cutBlocks([
        for (var i = 0; i < ViewLimits.pieces + 5; i++) const ShownLine(),
      ]);
      expect(pieces, hasLength(ViewLimits.pieces));
      expect(isCut, isTrue);
    });
  });
}
