// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

ShownText _words(String text) => ShownText([ShownSpan(text)]);

void main() {
  test('the text of a mail has every block in the order of reading', () {
    final blocks = [
      const ShownText([ShownSpan('A '), ShownSpan('head')], heading: 1),
      ShownList([
        [_words('one')],
        [
          _words('two'),
          ShownList(
            [
              [_words('deeper')],
            ],
            isOrdered: true,
            start: 3,
          ),
        ],
      ], isOrdered: false),
      const ShownLine(),
      ShownTable([
        [
          ShownCell([_words('What')], isHeader: true),
          ShownCell([_words('Price')], isHeader: true),
        ],
        [
          ShownCell([_words('Lamp')]),
          ShownCell([_words('23 €')]),
        ],
      ]),
      const ShownPicture(alt: 'A cat', path: '2'),
      ShownQuote([
        _words('old'),
        ShownQuote([_words('older')]),
      ]),
    ];
    expect(
      plainTextOf(blocks),
      'A head\none\ntwo\ndeeper\n\nWhat\tPrice\nLamp\t23 €\nA cat\nold\nolder',
    );
    expect(plainTextOf(const []), '');
  });

  test('other words in the same look', () {
    final link = ShownLink(Uri.parse('https://lantern.example/'));
    final span = ShownSpan(
      'a',
      isBold: true,
      isItalic: true,
      isCode: true,
      isStruck: true,
      link: link,
    );
    final other = span.withText('b');
    expect(other.text, 'b');
    expect(other.looksLike(span), isTrue);
    expect(other.link, same(link));
    // Two links to one place are still two, each with its own words.
    for (final (index, different) in [
      const ShownSpan('a'),
      ShownSpan('a', isBold: true, isItalic: true, isCode: true, link: link),
      ShownSpan(
        'a',
        isBold: true,
        isItalic: true,
        isCode: true,
        isStruck: true,
        link: ShownLink(Uri.parse('https://lantern.example/')),
      ),
    ].indexed) {
      expect(span.looksLike(different), isFalse, reason: '$index');
    }
  });
}
