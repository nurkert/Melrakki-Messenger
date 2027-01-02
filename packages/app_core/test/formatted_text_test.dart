// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  ShownLink link(String address) => ShownLink(Uri.parse(address));
  ShownText text(String words, [ShownLink? to]) =>
      ShownText([ShownSpan(words, link: to)]);

  test('is read once, and only when somebody looks', () {
    var reads = 0;
    final formatted = FormattedText('<b>x</b>', () {
      reads++;
      return [text(' Ready '), text('now')];
    });
    expect(reads, 0);
    expect(formatted.words, 'Ready \nnow');
    expect(formatted.blocks, hasLength(2));
    expect(reads, 1);
  });

  test('a text that cannot be read has the words as they were typed', () {
    final broken = FormattedText('<b>', () => null);
    expect(broken.words, isNull);
    expect(TextContent('**x**', formatted: broken).words, '**x**');
    expect(const TextContent('x').words, 'x');
    expect(
      TextContent(
        '**x**',
        formatted: FormattedText('<b>x</b>', () => [text('x')]),
      ).words,
      'x',
    );
  });

  test('is another message with another format', () {
    TextContent content(String source) =>
        TextContent('x', formatted: FormattedText(source, () => null));
    expect(content('a'), content('a'));
    expect(content('a').hashCode, content('a').hashCode);
    expect(content('a'), isNot(content('b')));
    expect(content('a'), isNot(const TextContent('x')));
  });

  test('its links are found wherever they stand, each once', () {
    final links = [for (var i = 0; i < 6; i++) link('https://example.org/$i')];
    final found = linksOf([
      ShownText([
        ShownSpan('one', link: links[0]),
        ShownSpan(' goes on', isBold: true, link: links[0]),
        const ShownSpan(' and '),
        ShownSpan('two', link: links[1]),
      ]),
      const ShownLine(),
      ShownList([
        [text('x'), text('y', links[2])],
      ], isOrdered: false),
      ShownQuote([text('z', links[3])]),
      ShownTable([
        [
          const ShownCell([]),
          ShownCell([text('t', links[4])]),
        ],
      ]),
      ShownPicture(link: links[5]),
      const ShownPicture(),
    ]);
    expect(found, links);
  });
}
