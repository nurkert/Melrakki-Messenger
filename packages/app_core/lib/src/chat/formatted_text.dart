// SPDX-License-Identifier: AGPL-3.0-or-later
import '../mail/shown_mail.dart';

/// A text with headings, lists, code and the like, as its writer formatted it.
/// It is read when somebody looks at it, and only once.
final class FormattedText {
  FormattedText(this.source, this._read);

  /// As it came. Two with the same source are the same.
  final String source;
  final List<ShownBlock>? Function() _read;

  /// Null if it says nothing that the plain text does not, or cannot be read.
  late final List<ShownBlock>? blocks = _read();

  /// Its words, without any signs for the format.
  late final String? words = switch (blocks) {
    null => null,
    final blocks => plainTextOf(blocks).trim(),
  };

  @override
  bool operator ==(Object other) =>
      other is FormattedText && other.source == source;

  @override
  int get hashCode => source.hashCode;
}

/// The links in [blocks], in the order of reading.
Iterable<ShownLink> linksOf(Iterable<ShownBlock> blocks) sync* {
  for (final block in blocks) {
    switch (block) {
      case ShownText(:final spans):
        ShownLink? last;
        for (final ShownSpan(:link) in spans) {
          if (link != null && !identical(link, last)) yield link;
          last = link;
        }
      case ShownList(:final items):
        yield* items.expand(linksOf);
      case ShownQuote(:final children):
        yield* linksOf(children);
      case ShownTable(:final rows):
        yield* rows.expand((row) => row).expand((c) => linksOf(c.children));
      case ShownPicture(:final link):
        if (link != null) yield link;
      case ShownLine():
    }
  }
}
