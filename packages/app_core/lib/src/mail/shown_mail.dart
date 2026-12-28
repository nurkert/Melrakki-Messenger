// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

/// Everything a mail may become on the screen. There is no block for a script, a
/// form, a frame, a style or HTML, so none of them can get through.
sealed class ShownBlock {
  const ShownBlock();
}

final class ShownText extends ShownBlock {
  const ShownText(this.spans, {this.heading = 0, this.isPreformatted = false});

  final List<ShownSpan> spans;

  /// 0 for a paragraph, 1 to 6 for a heading.
  final int heading;

  /// Spaces and line ends count.
  final bool isPreformatted;
}

final class ShownList extends ShownBlock {
  const ShownList(this.items, {required this.isOrdered, this.start = 1});

  final List<List<ShownBlock>> items;
  final bool isOrdered;
  final int start;
}

final class ShownQuote extends ShownBlock {
  const ShownQuote(this.children);

  final List<ShownBlock> children;
}

/// A table with data. One that is only there for the layout is dissolved.
final class ShownTable extends ShownBlock {
  const ShownTable(this.rows, {this.columns = const []});

  final List<List<ShownCell>> rows;

  /// How the width is shared, for a row that was cut out of its table. Empty for
  /// a whole one.
  final List<double> columns;
}

final class ShownCell {
  const ShownCell(this.children, {this.isHeader = false, this.columns = 1});

  final List<ShownBlock> children;
  final bool isHeader;
  final int columns;
}

final class ShownPicture extends ShownBlock {
  const ShownPicture({
    this.path,
    this.bytes,
    this.remote,
    this.alt = '',
    this.width,
    this.height,
    this.link,
  });

  /// The part of the mail that holds it, as IMAP counts: `2.1`.
  final String? path;

  /// Of a picture within the HTML itself. Nobody has decoded them yet.
  final Uint8List? bytes;

  /// Where it lies in the web, always `https`. Nothing loads it by itself.
  final Uri? remote;
  final String alt;

  /// What the sender says, between 1 and 4,000.
  final int? width;
  final int? height;
  final ShownLink? link;
}

final class ShownLine extends ShownBlock {
  const ShownLine();
}

final class ShownSpan {
  const ShownSpan(
    this.text, {
    this.isBold = false,
    this.isItalic = false,
    this.isCode = false,
    this.isStruck = false,
    this.link,
  });

  final String text;
  final bool isBold;
  final bool isItalic;
  final bool isCode;
  final bool isStruck;
  final ShownLink? link;

  ShownSpan withText(String text) => ShownSpan(
    text,
    isBold: isBold,
    isItalic: isItalic,
    isCode: isCode,
    isStruck: isStruck,
    link: link,
  );

  bool looksLike(ShownSpan other) =>
      isBold == other.isBold &&
      isItalic == other.isItalic &&
      isCode == other.isCode &&
      isStruck == other.isStruck &&
      identical(link, other.link);
}

enum LinkDoubt {
  /// The text names one place, and the link leads to another.
  otherPlace,

  /// The domain mixes alphabets, or imitates another one that the mail or the
  /// user knows.
  imitation,

  /// There are signs in front of the domain that look like another one.
  hiddenPlace,
}

/// A link of a mail. Its kind is always one of those that may be opened.
final class ShownLink {
  const ShownLink(this.target, {this.place = '', this.doubts = const {}});

  /// `https`, `http`, `mailto`, `tel` or `matrix`.
  final Uri target;

  /// Where it leads, as people read it: the domain, the address or the number.
  final String place;
  final Set<LinkDoubt> doubts;
}

/// A block that is small enough to be laid out at once, and where it stands.
final class ShownPiece {
  const ShownPiece(
    this.block, {
    this.indent = 0,
    this.quotes = 0,
    this.marker,
    this.isContinued = false,
  });

  /// A text, picture, line, or a table with one row.
  final ShownBlock block;

  /// How many lists and quotes it stands in.
  final int indent;
  final int quotes;

  /// `•` or `3.` for the first piece of an item.
  final String? marker;

  /// Belongs to the piece above, without a gap.
  final bool isContinued;
}

/// The text of [blocks] in the order of reading.
String plainTextOf(Iterable<ShownBlock> blocks) => [
  for (final block in blocks)
    switch (block) {
      ShownText() => block.spans.map((span) => span.text).join(),
      ShownList() => block.items.map(plainTextOf).join('\n'),
      ShownQuote() => plainTextOf(block.children),
      ShownTable() => [
        for (final row in block.rows)
          row.map((cell) => plainTextOf(cell.children)).join('\t'),
      ].join('\n'),
      ShownPicture() => block.alt,
      ShownLine() => '',
    },
].join('\n');
