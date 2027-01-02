// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';

/// What [pieces] say as plain text, for a mail that passes them on. Nothing
/// leads to a picture in the web, also not its address: whoever gets the mail
/// would tell the first sender when it is read. A link stands behind its words.
/// Ends after [most] letters, at the end of a line.
({String text, bool isCut}) forwardedText(
  Iterable<ShownPiece> pieces, {
  int most = 50000,
}) {
  final text = StringBuffer();
  ShownPiece? before;
  var last = '';
  for (final piece in pieces) {
    final words = _textOf(piece.block);
    if (words == null) continue;
    final quotes = '> ' * piece.quotes;
    final marker = piece.marker == null
        ? ''
        : '${piece.marker == '•' ? '-' : piece.marker} ';
    final room = '  ' * max(0, piece.indent - (piece.marker == null ? 0 : 1));
    final part = StringBuffer();
    // A long paragraph was cut between two words.
    final goesOn = piece.isContinued && last.endsWith(' ');
    if (goesOn) {
      part.write(' ');
    } else if (before != null) {
      final isTight =
          piece.isContinued || piece.marker != null && before.marker != null;
      if (!isTight) {
        part
          ..write('\n')
          ..write(('> ' * min(piece.quotes, before.quotes)).trimRight());
      }
      part.write('\n');
    }
    for (final (i, line) in words.split('\n').indexed) {
      if (i > 0) part.write('\n');
      final begin = i == 0 ? marker : ' ' * marker.length;
      part.write(
        (i == 0 && goesOn ? line : '$quotes$room$begin$line').trimRight(),
      );
    }
    last = words;
    if (text.length + part.length > most) {
      return (text: '$text', isCut: true);
    }
    text.write(part);
    before = piece;
  }
  return (text: '$text', isCut: false);
}

/// Null for what says nothing in a text.
String? _textOf(ShownBlock block) => switch (block) {
  ShownText(:final spans) => _spansOf(spans),
  ShownPicture(:final alt) => alt.trim().isEmpty ? null : '[${alt.trim()}]',
  ShownTable(:final rows) => [
    for (final row in rows)
      [
        for (final cell in row)
          [for (final child in cell.children) ?_textOf(child)].join(' '),
      ].join(' | '),
  ].join('\n'),
  ShownList(:final items) => [
    for (final item in items)
      '- ${[for (final child in item) ?_textOf(child)].join(' ')}',
  ].join('\n'),
  ShownQuote(:final children) => [
    for (final child in children)
      if (_textOf(child) case final text?) text.replaceAll(_lineStart, '> '),
  ].join('\n'),
  ShownLine() => '---',
};

final _lineStart = RegExp('^', multiLine: true);

String _spansOf(List<ShownSpan> spans) {
  final text = StringBuffer();
  for (var i = 0; i < spans.length;) {
    final link = spans[i].link;
    final words = StringBuffer();
    // The words of one link can look different from each other.
    do {
      words.write(spans[i++].text);
    } while (i < spans.length && link != null && spans[i].link == link);
    text.write(words);
    if (link == null) continue;
    final target = '${link.target}';
    final said = '$words'.trim();
    final bare = target.replaceFirst(RegExp('^(?:mailto|tel):'), '');
    if (said == target || said == bare) continue;
    // A picture that is a link has no words.
    text.write(said.isEmpty ? '<$target>' : ' <$target>');
  }
  return '$text';
}
