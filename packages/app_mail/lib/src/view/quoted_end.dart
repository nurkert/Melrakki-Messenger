// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// Parts what a sender wrote from the mail that is quoted below it. Nothing is
/// thrown away: both together are [pieces], but for the gap between them.
///
/// Nothing here knows a language or a program. Only what stands at the end
/// counts, so an answer between the lines of a quote stays whole. A quote takes
/// the line along that introduces it, such as "On Monday at 11:03 Ann wrote:".
/// Some programs mark no quote but put the headers of the old mail above it;
/// then one of them has to hold [subject], and the mail has to answer one
/// ([isAnswer]): what somebody passes on is the very thing to be read.
///
/// Without own words, or without a quote, all of it is own.
({List<ShownPiece> own, List<ShownPiece> quoted}) partQuotedEnd(
  List<ShownPiece> pieces, {
  String subject = '',
  bool isAnswer = false,
}) {
  final whole = (own: pieces, quoted: const <ShownPiece>[]);
  var end = pieces.length;
  var hasQuote = false;
  while (end > 0) {
    final piece = pieces[end - 1];
    if (piece.quotes > 0) {
      hasQuote = true;
    } else if (!_isBlank(piece)) {
      break;
    }
    end--;
  }
  final own = pieces.sublist(0, end);
  final quoted = <ShownPiece>[];
  if (hasQuote) {
    quoted.addAll(pieces.skip(end));
    if (own.isNotEmpty) {
      final last = own.removeLast();
      final (:before, :introduction) = _introductionIn(last);
      if (before != null) own.add(before);
      if (introduction != null) quoted.insert(0, introduction);
    }
  } else {
    final at = isAnswer ? _headersIn(pieces, subject) : null;
    if (at == null) return whole;
    own.removeRange(at.piece, own.length);
    final (:before, :after) = _cut(pieces[at.piece], at.offset);
    if (before != null) own.add(before);
    quoted
      ..addAll([?after])
      ..addAll(pieces.skip(at.piece + 1));
  }
  while (own.isNotEmpty && _isBlank(own.last)) {
    own.removeLast();
  }
  return own.isEmpty ? whole : (own: own, quoted: quoted);
}

/// The beginning of what a quote says, without the line that introduces it.
String wordsOfQuote(List<ShownPiece> quoted) {
  const enough = 300;
  final words = StringBuffer();
  final marked = quoted.where((piece) => piece.quotes > 0);
  for (final piece in marked.isEmpty ? quoted : marked) {
    final text = plainTextOf([piece.block]);
    words.write('${words.isEmpty ? _withoutIntroduction(text) : text} ');
    if (words.length > enough) break;
  }
  return '$words'.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// In plain text that line is a part of the quote already.
String _withoutIntroduction(String text) {
  final lines = text.trimLeft().split('\n');
  for (var i = 0; i < lines.length && i < _mostLines; i++) {
    if (lines[i].trim().isEmpty) break;
    final line = lines[i].trimRight();
    if (!line.endsWith(':') && !line.endsWith('：')) continue;
    return _sign.hasMatch(lines.take(i + 1).join('\n'))
        ? lines.skip(i + 1).join('\n')
        : text;
  }
  return text;
}

bool _isBlank(ShownPiece piece) => switch (piece.block) {
  ShownLine() => true,
  ShownText() => plainTextOf([piece.block]).trim().isEmpty,
  _ => false,
};

/// A time, a date with a year, or an address. "My answers:" has none of them, so
/// it stays with the words of the sender.
final _sign = RegExp(
  r'\d{1,2}[:.h]\d{2}(?!\d)|\d{4}\s*[-./年]\s*\d{1,2}|\d{1,2}\s*[-./]\s*\d{1,2}\s*[-./]\s*\d{2,4}|\b(?:19|20)\d{2}\b|\S@\S',
);

/// Programs break a long one into some lines.
const _mostLines = 4, _mostLetters = 400;

({ShownPiece? before, ShownPiece? introduction}) _introductionIn(
  ShownPiece piece,
) {
  final none = (before: piece, introduction: null);
  if (piece.block is! ShownText || piece.marker != null) return none;
  final text = plainTextOf([piece.block]);
  final words = text.trimRight();
  if (!words.endsWith(':') && !words.endsWith('：')) return none;
  var start = words.length;
  for (var i = 0; i < _mostLines && start > 0; i++) {
    final before = start == words.length ? start : start - 1;
    final next = before == 0 ? 0 : words.lastIndexOf('\n', before - 1) + 1;
    // An empty line ends it.
    if (words.substring(next, before).trim().isEmpty) break;
    start = next;
    if (words.length - start > _mostLetters) return none;
    if (_sign.hasMatch(words.substring(start))) {
      // The name can stand in the line above the date, but words of the sender
      // can too. Those are worth more.
      final (:before, :after) = _cut(piece, start);
      return (before: before, introduction: after);
    }
  }
  return none;
}

final _headerLike = RegExp(r'^\s*\*?([^\s:：][^:：\n]{0,30})[:：]\*?\s*(.*)$');
final _prefix = RegExp(r'^\s*(?:[^\s:：]{1,6}(?:\[\d+\])?[:：]\s*)+');

String _bare(String subject) => subject
    .replaceFirst(_prefix, '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim()
    .toLowerCase();

/// Where the headers of an old mail begin: three lines or more that follow each
/// other, of which one has the subject and another one a time or an address.
({int piece, int offset})? _headersIn(List<ShownPiece> pieces, String subject) {
  final wanted = _bare(subject);
  if (wanted.isEmpty) return null;
  ({int piece, int offset})? start;
  var count = 0;
  var hasSubject = false, hasSign = false;
  bool isDone() => count >= 3 && hasSubject && hasSign;
  void clear() {
    start = null;
    count = 0;
    hasSubject = hasSign = false;
  }

  for (final (at, piece) in pieces.indexed) {
    if (piece.block is! ShownText || piece.quotes > 0) {
      if (isDone()) return start;
      clear();
      continue;
    }
    var offset = 0;
    for (final line in plainTextOf([piece.block]).split('\n')) {
      final found = _headerLike.firstMatch(line);
      if (found != null) {
        start ??= (piece: at, offset: offset);
        count++;
        final value = found[2]!;
        if (_bare(value) == wanted) {
          hasSubject = true;
        } else if (_sign.hasMatch(value)) {
          hasSign = true;
        }
      } else if (line.trim().isNotEmpty) {
        // A long list of recipients goes on in the next line.
        if (isDone()) return start;
        if (!line.contains('@')) clear();
      }
      offset += line.length + 1;
    }
  }
  return isDone() ? start : null;
}

/// Cuts a piece of text before the letter [at].
({ShownPiece? before, ShownPiece? after}) _cut(ShownPiece piece, int at) {
  if (at <= 0) return (before: null, after: piece);
  final text = piece.block as ShownText;
  final before = <ShownSpan>[], after = <ShownSpan>[];
  var seen = 0;
  for (final span in text.spans) {
    final length = span.text.length;
    final cut = (at - seen).clamp(0, length);
    if (cut > 0) before.add(span.withText(span.text.substring(0, cut)));
    if (cut < length) after.add(span.withText(span.text.substring(cut)));
    seen += length;
  }
  // No empty line stays at the end.
  while (before.isNotEmpty) {
    final last = before.removeLast();
    final words = last.text.trimRight();
    if (words.isEmpty) continue;
    before.add(last.withText(words));
    break;
  }
  ShownPiece? of(List<ShownSpan> spans, {required bool isFirst}) =>
      spans.isEmpty
      ? null
      : ShownPiece(
          ShownText(
            spans,
            heading: text.heading,
            isPreformatted: text.isPreformatted,
          ),
          indent: piece.indent,
          quotes: piece.quotes,
          marker: isFirst ? piece.marker : null,
          isContinued: isFirst && piece.isContinued,
        );
  return (before: of(before, isFirst: true), after: of(after, isFirst: false));
}
