// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';

import 'view_limits.dart';

/// Cuts [blocks] into pieces of a limited size, so that a view lays out only
/// what is on the screen. A paragraph of a megabyte would otherwise be one step.
({List<ShownPiece> pieces, bool isCut}) cutBlocks(List<ShownBlock> blocks) {
  final cutter = _Cutter();
  cutter.add(blocks, indent: 0, quotes: 0);
  return (
    pieces: cutter.pieces,
    isCut: cutter.pieces.length >= ViewLimits.pieces,
  );
}

final class _Cutter {
  final pieces = <ShownPiece>[];

  void _one(
    ShownBlock block, {
    required int indent,
    required int quotes,
    String? marker,
    bool isContinued = false,
  }) {
    if (pieces.length >= ViewLimits.pieces) return;
    pieces.add(
      ShownPiece(
        block,
        // Deeper ones would leave no room on a phone.
        indent: min(indent, 6),
        quotes: min(quotes, 5),
        marker: marker,
        isContinued: isContinued,
      ),
    );
  }

  void add(
    List<ShownBlock> blocks, {
    required int indent,
    required int quotes,
    String? marker,
  }) {
    var mark = marker;
    for (final block in blocks) {
      switch (block) {
        case ShownText():
          for (final (index, piece) in _textPieces(block).indexed) {
            _one(
              piece,
              indent: indent,
              quotes: quotes,
              marker: index == 0 ? mark : null,
              isContinued: index > 0,
            );
          }
        case ShownList(:final items, :final isOrdered, :final start):
          for (final (index, item) in items.indexed) {
            add(
              item,
              indent: indent + 1,
              quotes: quotes,
              marker: isOrdered ? '${start + index}.' : '•',
            );
          }
        case ShownQuote(:final children):
          add(children, indent: indent, quotes: quotes + 1, marker: mark);
        case ShownTable():
          _table(block, indent: indent, quotes: quotes, marker: mark);
        case ShownPicture() || ShownLine():
          _one(block, indent: indent, quotes: quotes, marker: mark);
      }
      mark = null;
    }
  }

  void _table(
    ShownTable table, {
    required int indent,
    required int quotes,
    String? marker,
  }) {
    final columns = _columnsOf(table);
    var mark = marker;
    var isFirst = true;
    for (final row in table.rows) {
      final isSmall =
          columns.length <= ViewLimits.cells &&
          row.every((cell) => _isSmall(cell.children, ViewLimits.piece ~/ 2));
      if (isSmall) {
        _one(
          ShownTable([row], columns: columns),
          indent: indent,
          quotes: quotes,
          marker: mark,
          isContinued: !isFirst,
        );
      } else {
        for (final cell in row) {
          add(cell.children, indent: indent, quotes: quotes, marker: mark);
        }
      }
      mark = null;
      isFirst = !isSmall;
    }
  }

  static bool _isSmall(List<ShownBlock> blocks, int letters) {
    if (blocks.length > 20) return false;
    var length = 0;
    for (final block in blocks) {
      switch (block) {
        case ShownText(:final spans):
          for (final span in spans) {
            length += span.text.length;
          }
        case ShownPicture() || ShownLine():
          break;
        // One of these in a cell has no place on a phone.
        case ShownList() || ShownQuote() || ShownTable():
          return false;
      }
    }
    return length <= letters;
  }

  /// How much of the width each column gets, by its longest words and texts. All
  /// rows need the same, though each is laid out alone.
  static List<double> _columnsOf(ShownTable table) {
    final widths = <double>[];
    for (final row in table.rows) {
      var at = 0;
      for (final cell in row) {
        while (widths.length < min(at + cell.columns, 200)) {
          widths.add(3);
        }
        if (cell.columns == 1 && at < widths.length) {
          var length = 0;
          for (final block in cell.children) {
            length = max(length, switch (block) {
              ShownText(:final spans) => spans.fold(
                0,
                (sum, span) => sum + span.text.length,
              ),
              ShownPicture() => 12,
              _ => 0,
            });
          }
          widths[at] = max(widths[at], min(length, 40) + 0.0);
        }
        at += cell.columns;
      }
    }
    return widths;
  }
}

/// Cuts a long text at the end of a line, else between words, else anywhere but
/// not within a letter.
Iterable<ShownText> _textPieces(ShownText text) sync* {
  const most = ViewLimits.piece;
  var spans = <ShownSpan>[];
  var length = 0;
  var lines = 0;

  ShownText take() {
    final piece = ShownText(
      spans,
      heading: text.heading,
      isPreformatted: text.isPreformatted,
    );
    spans = [];
    length = 0;
    lines = 0;
    return piece;
  }

  for (final span in text.spans) {
    var rest = span.text;
    while (rest.isNotEmpty) {
      final (end, isFull) = _endOf(
        rest,
        most - length,
        ViewLimits.lines - lines,
      );
      if (end > 0) {
        final part = rest.substring(0, end);
        spans.add(span.withText(part));
        length += end;
        lines += '\n'.allMatches(part).length;
        rest = rest.substring(end);
      }
      if (isFull && spans.isNotEmpty) {
        // The end of the line is the end of the piece.
        if (rest.startsWith('\n')) rest = rest.substring(1);
        yield take();
      }
    }
    if (spans.length >= ViewLimits.spans) yield take();
  }
  if (spans.isNotEmpty) yield take();
}

/// How much of [text] fits, and whether the piece is full then.
(int, bool) _endOf(String text, int letters, int lines) {
  var at = -1;
  for (var line = 0; line < lines; line++) {
    at = text.indexOf('\n', at + 1);
    if (at < 0 || at > letters) break;
    if (line == lines - 1) return (at, true);
  }
  if (text.length <= letters) return (text.length, false);
  if (letters <= 0) return (0, true);
  var end = text.lastIndexOf('\n', letters);
  if (end > letters ~/ 2) return (end, true);
  end = text.lastIndexOf(' ', letters - 1) + 1;
  // A word that is longer than a piece, or the beginning of one behind others.
  if (end == 0) end = letters < ViewLimits.piece ? 0 : letters;
  if (end > 0 &&
      end < text.length &&
      (text.codeUnitAt(end) & 0xFC00) == 0xDC00) {
    end--;
  }
  return (end, true);
}
