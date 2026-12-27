// SPDX-License-Identifier: AGPL-3.0-or-later
import 'content_limits.dart';
import 'mail_content.dart';

final _lineEnd = RegExp('\r\n?|\u2028|\u2029');
final _control = RegExp('[\u0000-\u0008\u000B-\u001F\u007F-\u009F]');

/// Plain text as it is shown: with `\n` for every line end.
String cleanText(String text) =>
    text.replaceAll(_lineEnd, '\n').replaceAll(_control, '');

const _signature = '-- ';

/// Joins the lines of `format=flowed` (RFC 3676) again. A quote keeps one `>`
/// for each level in front of every line.
///
/// [deletesSpace] is `delsp=yes`: the space at the end of a line is none of the
/// text.
String unflow(String text, {bool deletesSpace = false}) {
  final result = StringBuffer();
  int? openDepth;
  for (final (index, line) in text.split('\n').indexed) {
    var depth = 0;
    while (depth < line.length && line.codeUnitAt(depth) == 0x3E) {
      depth++;
    }
    var words = line.substring(depth);
    // A space in front was put there to protect the line.
    if (words.startsWith(' ')) words = words.substring(1);
    final isSignature = words == _signature;
    if (openDepth != depth || isSignature) {
      if (index > 0) result.write('\n');
      if (depth > 0) result.write('${'>' * depth} ');
    }
    final flows = words.endsWith(' ') && !isSignature;
    result.write(
      flows && deletesSpace ? words.substring(0, words.length - 1) : words,
    );
    openDepth = flows ? depth : null;
  }
  return result.toString();
}

final _line = RegExp(r'^_{10,}$');

/// `-----Original Message-----`, in any language, or a long line.
bool _isBorder(String line) {
  final words = line.trim();
  return words.startsWith('---') && words.endsWith('---') ||
      _line.hasMatch(words);
}

final _headerLike = RegExp(r'^[ \t]*\*?[^\s:][^:\n]{0,30}:\*?[ \t]');

/// Finds quotes and the signature in [text], as [cleanText] gives it. What is
/// marked stays where it is. Nothing here knows a language: the line "On Monday
/// Ann wrote:" is marked only because a quote follows it.
List<TextMark> marksOf(String text) {
  final marks = <TextMark>[];
  int? signature;
  ({int start, int depth})? quote;
  // The last line that said something, if it ends with a colon.
  int? introduction;
  var start = 0;

  void endQuote(int end) {
    if (quote case final open?) {
      marks.add(
        TextMark(TextMarkKind.quote, open.start, end, depth: open.depth),
      );
    }
    quote = null;
  }

  while (start < text.length && marks.length < ContentLimits.marks) {
    final newline = text.indexOf('\n', start);
    final end = newline < 0 ? text.length : newline;
    final next = newline < 0 ? text.length : newline + 1;
    final depth = _quoteDepth(text, start, end);
    if (depth != (quote?.depth ?? 0)) {
      final isFirst = quote == null;
      endQuote(start);
      if (depth > 0) {
        quote = (start: isFirst ? introduction ?? start : start, depth: depth);
      }
    }
    if (depth == 0 && end > start) {
      final line = text.substring(
        start,
        end < start + 1000 ? end : start + 1000,
      );
      if (line == _signature || line == '--') {
        signature = start;
      } else if (end - start <= 200 &&
          _isBorder(line) &&
          _hasHeaders(text, next)) {
        marks.add(TextMark(TextMarkKind.original, start, text.length));
        break;
      }
      if (line.trim().isNotEmpty) {
        introduction = line.trimRight().endsWith(':') ? start : null;
      }
    } else if (depth > 0) {
      introduction = null;
    }
    start = next;
  }
  endQuote(start < text.length ? start : text.length);
  // Only the last one, and nothing but quotes may follow: a list adds its own.
  if (signature != null) {
    final after = marks.where((mark) => mark.start > signature!).firstOrNull;
    marks
      ..add(
        TextMark(
          TextMarkKind.signature,
          signature,
          after?.start ?? text.length,
        ),
      )
      ..sort((a, b) => a.start.compareTo(b.start));
  }
  return marks;
}

int _quoteDepth(String text, int start, int end) {
  var depth = 0;
  for (var at = start; at < end && depth < ContentLimits.quoteDepth; at++) {
    final letter = text.codeUnitAt(at);
    if (letter == 0x3E) {
      depth++;
    } else if (letter != 0x20 || depth == 0) {
      break;
    }
  }
  return depth;
}

/// Whether two of the next four lines look like headers.
bool _hasHeaders(String text, int start) {
  var found = 0;
  for (var i = 0; i < 4 && start < text.length; i++) {
    final newline = text.indexOf('\n', start);
    final end = newline < 0 ? text.length : newline;
    final line = text.substring(start, end < start + 100 ? end : start + 100);
    if (_headerLike.hasMatch(line)) found++;
    start = end + 1;
  }
  return found >= 2;
}
