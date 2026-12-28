// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart' hide TextMark;

import '../content/mail_content.dart';
import 'html_reader.dart' show seenLetters;
import 'links.dart';

/// Turns plain text into blocks: a paragraph for each group of lines, and the
/// quotes that [marks] name. Only complete addresses become links.
List<ShownBlock> readText(
  String text,
  List<TextMark> marks, {
  required LinkReader links,
}) {
  final blocks = <ShownBlock>[];
  var start = 0;
  for (final mark in marks) {
    _paragraphs(text, start, mark.start, blocks, links);
    final inside = <ShownBlock>[];
    switch (mark.kind) {
      case TextMarkKind.quote:
        _paragraphs(
          text.substring(mark.start, mark.end).replaceAll(_signs, ''),
          0,
          null,
          inside,
          links,
        );
        _addQuote(blocks, inside, mark.depth);
      case TextMarkKind.original:
        _paragraphs(text, mark.start, mark.end, inside, links);
        _addQuote(blocks, inside, 1);
      case TextMarkKind.signature:
        _paragraphs(text, mark.start, mark.end, blocks, links);
    }
    start = mark.end;
  }
  _paragraphs(text, start, null, blocks, links);
  return blocks;
}

final _signs = RegExp('^(?:> ?)+', multiLine: true);
final _between = RegExp(r'\n[ \t]*\n\s*');

/// Quotes that follow each other belong together: a deeper one goes into the
/// one before it.
void _addQuote(List<ShownBlock> blocks, List<ShownBlock> inside, int depth) {
  if (inside.isEmpty) return;
  var target = blocks;
  for (var level = 0; level < depth; level++) {
    final last = target.lastOrNull;
    if (last is ShownQuote) {
      target = last.children;
    } else {
      final children = <ShownBlock>[];
      target.add(ShownQuote(children));
      target = children;
    }
  }
  target.addAll(inside);
}

void _paragraphs(
  String text,
  int start,
  int? end,
  List<ShownBlock> blocks,
  LinkReader links,
) {
  final part = text.substring(start, end);
  for (final paragraph in part.split(_between)) {
    final words = seenLetters(paragraph).trimRight();
    if (words.trim().isEmpty) continue;
    final clean = words.startsWith('\n') ? words.substring(1) : words;
    final spans = <ShownSpan>[];
    var at = 0;
    for (final found in linksIn(clean)) {
      final written = clean.substring(found.start, found.end);
      final link = links.read('${found.address}', written);
      if (link == null) continue;
      if (found.start > at) {
        spans.add(ShownSpan(clean.substring(at, found.start)));
      }
      spans.add(ShownSpan(written, link: link));
      at = found.end;
    }
    if (at < clean.length) spans.add(ShownSpan(clean.substring(at)));
    blocks.add(ShownText(spans, isPreformatted: true));
  }
}
