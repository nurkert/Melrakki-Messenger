// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart';
// Only the name of a type, for a method that is overridden.
// ignore: implementation_imports
import 'package:html/src/token.dart' show Token;

/// The formatted text beside the plain one of a message, as most apps send it
/// for Markdown. [named] puts the names in that people have here.
///
/// It becomes blocks by a list of what is allowed, as a mail does. Nothing in
/// it can have a colour, a size, a picture from elsewhere or a script.
FormattedText? formattedIn(
  Map<String, Object?> content, {
  String Function(String text)? named,
}) {
  final source = content['formatted_body'];
  if (content['format'] != 'org.matrix.custom.html' ||
      source is! String ||
      source.length > _most ||
      !source.contains('<')) {
    return null;
  }
  return FormattedText(source, () => readFormatted(source, named: named));
}

/// More than a server may accept for one event.
const _most = 65536;

/// Elements and texts in all, and within each other. Nobody writes as many.
const _nodes = 6000;
const _depth = 80;
const _columns = 12;

/// Null if [source] is not worth it, hides something from the reader, or is
/// made to take long: the plain text is shown then.
List<ShownBlock>? readFormatted(
  String source, {
  String Function(String text)? named,
}) {
  try {
    final root = _parse(source);
    final reader = _Reader(named ?? (text) => text)
      ..inside(root, const _Look());
    reader.end();
    return reader.blocks.every(_isPlain) ? null : reader.blocks;
  } on _Unreadable {
    return null;
  }
}

final class _Unreadable implements Exception {
  const _Unreadable();
}

/// Whether the plain text looks the same.
bool _isPlain(ShownBlock block) =>
    block is ShownText &&
    block.heading == 0 &&
    !block.isPreformatted &&
    block.spans.every(
      (span) =>
          !span.isBold &&
          !span.isItalic &&
          !span.isCode &&
          !span.isStruck &&
          (span.link == null || '${span.link!.target}' == span.text),
    );

DocumentFragment _parse(String source) {
  // The parser puts names together letter by letter, in the square of their
  // length, and gives up on letters that do not exist.
  if (_endlessName.hasMatch(source)) throw const _Unreadable();
  final root = _BoundedParser(source.replaceAll(_hugeNumber, '&#xFFFD'))
      .parseFragment();
  var count = 0;
  var depth = 0;
  for (var level = <Node>[root]; level.isNotEmpty; depth++) {
    count += level.length;
    if (depth > _depth || count > _nodes) throw const _Unreadable();
    level = [for (final node in level) ...node.nodes];
  }
  return root;
}

final _endlessName = RegExp(
  r'<(?:/?[a-z][^\s/>]{200}|!doctype[^>]{200})',
  caseSensitive: false,
);
final _hugeNumber = RegExp('&#(?:[0-9]{9,}|[xX][0-9a-fA-F]{9,})');

/// Stops while the tree still grows. Letters such as `<b>` that are never closed
/// are repeated in every paragraph after them, so one message could become
/// millions of elements.
final class _BoundedParser extends HtmlParser {
  _BoundedParser(super.input);

  var _made = 0;

  /// The parser asks this once for each piece of the source.
  @override
  bool inForeignContent(Token token, int type) {
    final repeated = tree.activeFormattingElements.length;
    _made += 1 + (repeated > 4 ? repeated : 0);
    if (_made > 4 * _nodes || tree.openElements.length > _depth) {
      throw const _Unreadable();
    }
    // What is wrong in it nobody asks for.
    errors.clear();
    return super.inForeignContent(token, type);
  }
}

/// What the elements around a text make of it.
final class _Look {
  const _Look({
    this.isBold = false,
    this.isItalic = false,
    this.isCode = false,
    this.isStruck = false,
    this.isPreformatted = false,
    this.heading = 0,
    this.link,
  });

  final bool isBold;
  final bool isItalic;
  final bool isCode;
  final bool isStruck;
  final bool isPreformatted;
  final int heading;
  final ShownLink? link;

  _Look but({
    bool? isBold,
    bool? isItalic,
    bool? isCode,
    bool? isStruck,
    bool? isPreformatted,
    int? heading,
    ShownLink? link,
  }) => _Look(
    isBold: isBold ?? this.isBold,
    isItalic: isItalic ?? this.isItalic,
    isCode: isCode ?? this.isCode,
    isStruck: isStruck ?? this.isStruck,
    isPreformatted: isPreformatted ?? this.isPreformatted,
    heading: heading ?? this.heading,
    link: link ?? this.link,
  );

  ShownSpan span(String text, [ShownLink? found]) => ShownSpan(
    text,
    isBold: isBold,
    isItalic: isItalic,
    isCode: isCode,
    isStruck: isStruck,
    link: link ?? found,
  );
}

/// They go with all they hold. `mx-reply` is the quote that older apps put
/// before an answer.
const _dropped = {
  'audio', 'button', 'canvas', 'dialog', 'embed', 'form', 'head', 'iframe', //
  'input', 'math', 'mx-reply', 'noscript', 'object', 'script', 'select',
  'style', 'svg', 'template', 'textarea', 'title', 'video',
};

/// They begin and end a paragraph.
const _paragraphs = {
  'address', 'article', 'aside', 'caption', 'center', 'dd', 'details', 'div', //
  'dl', 'dt', 'figcaption', 'figure', 'footer', 'header', 'li', 'main', 'nav',
  'p', 'section', 'summary', 'tbody', 'td', 'tfoot', 'th', 'thead', 'tr',
};

final _gaps = RegExp(r'[ \t\r\n\f]+');

final class _Reader {
  _Reader(this._named);

  final String Function(String text) _named;
  var blocks = <ShownBlock>[];
  var _spans = <ShownSpan>[];
  var _heading = 0;
  var _isPreformatted = false;

  void inside(Node parent, _Look look) {
    for (final node in parent.nodes) {
      if (node is Text) _text(node.data, look);
      if (node is Element) _element(node, look);
    }
  }

  void _element(Element element, _Look look) {
    final tag = element.localName ?? '';
    if (_dropped.contains(tag) ||
        element.namespaceUri != 'http://www.w3.org/1999/xhtml') {
      return;
    }
    // Whoever hides an end of a story does not want it to be read at once. The
    // plain text names it without its words.
    if (element.attributes.containsKey('data-mx-spoiler')) {
      throw const _Unreadable();
    }
    switch (tag) {
      case 'b' || 'strong':
        inside(element, look.but(isBold: true));
      case 'i' || 'em':
        inside(element, look.but(isItalic: true));
      case 's' || 'del' || 'strike':
        inside(element, look.but(isStruck: true));
      case 'code' || 'kbd' || 'samp' || 'tt':
        inside(element, look.but(isCode: true));
      // A number that is small and high is another one than that beside it.
      case 'sup':
        _add('^', look);
        inside(element, look);
      case 'sub':
        _add('_', look);
        inside(element, look);
      case 'a':
        final link = _linkTo(element.attributes['href'], element.text);
        inside(element, link == null ? look : look.but(link: link));
      case 'img':
        _add(
          _oneLine(
            element.attributes['alt'] ?? element.attributes['title'] ?? '',
          ),
          look,
        );
      case 'br':
        _add('\n', look);
      case 'hr':
        end();
        blocks.add(const ShownLine());
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        end();
        inside(element, look.but(heading: int.parse(tag[1])));
        end();
      case 'pre':
        end();
        inside(element, look.but(isCode: true, isPreformatted: true));
        end();
      case 'blockquote':
        final children = _within(() => inside(element, look));
        if (children.isNotEmpty) blocks.add(ShownQuote(children));
      case 'ul' || 'ol':
        _list(element, look);
      case 'table':
        _table(element, look);
      default:
        final isParagraph = _paragraphs.contains(tag);
        if (isParagraph) end();
        inside(element, look);
        if (isParagraph) end();
    }
  }

  static String _oneLine(String text) => text.replaceAll(_gaps, ' ').trim();

  List<ShownBlock> _within(void Function() read) {
    end();
    final around = blocks;
    blocks = [];
    read();
    end();
    final inside = blocks;
    blocks = around;
    return inside;
  }

  void _list(Element element, _Look look) {
    final items = [
      for (final child in element.nodes)
        if (child is Element || child is Text && child.data.trim().isNotEmpty)
          _within(
            () => child is Element
                ? _element(child, look)
                : _text((child as Text).data, look),
          ),
    ]..removeWhere((item) => item.isEmpty);
    end();
    if (items.isEmpty) return;
    final start = int.tryParse(element.attributes['start'] ?? '') ?? 1;
    blocks.add(
      ShownList(
        items,
        isOrdered: element.localName == 'ol',
        start: start.clamp(0, 99999),
      ),
    );
  }

  void _table(Element table, _Look look) {
    end();
    final rows = <List<ShownCell>>[];
    for (final part in table.children) {
      if (part.localName == 'caption') _element(part, look);
      for (final row in part.localName == 'tr' ? [part] : part.children) {
        if (row.localName != 'tr') continue;
        final cells = [
          for (final cell in row.children)
            if (const {'td', 'th'}.contains(cell.localName))
              ShownCell(
                _within(() => inside(cell, look)),
                isHeader: cell.localName == 'th',
              ),
        ];
        // All of it, one below the other, is better than half of it.
        if (cells.length > _columns) throw const _Unreadable();
        if (cells.isNotEmpty) rows.add(cells);
      }
    }
    if (rows.isNotEmpty) blocks.add(ShownTable(rows));
  }

  void _text(String data, _Look look) {
    if (look.isPreformatted) {
      return _add(data.replaceAll('\r\n', '\n').replaceAll('\t', '    '), look);
    }
    var text = data.replaceAll(_gaps, ' ');
    final before = _spans.lastOrNull?.text ?? ' ';
    if (before.endsWith(' ') || before.endsWith('\n')) {
      text = text.trimLeft();
    }
    if (text.isEmpty) return;
    if (look.isCode) return _add(text, look);
    text = _named(text);
    if (look.link != null) return _add(text, look);
    var at = 0;
    for (final (:start, :end, :address) in linksIn(text)) {
      _add(text.substring(at, start), look);
      _add(
        text.substring(start, end),
        look,
        ShownLink(address, place: address.host),
      );
      at = end;
    }
    _add(text.substring(at), look);
  }

  void _add(String text, _Look look, [ShownLink? link]) {
    if (text.isEmpty) return;
    _heading = look.heading;
    _isPreformatted = look.isPreformatted;
    final span = look.span(text, link);
    if (_spans.isNotEmpty && _spans.last.looksLike(span)) {
      _spans.last = span.withText(_spans.last.text + text);
    } else {
      _spans.add(span);
    }
  }

  /// Ends the paragraph, without what is empty around it.
  void end() {
    final spans = _spans;
    _spans = [];
    String trimmed(String text, {required bool atEnd}) => atEnd
        ? text.trimRight()
        // The first line of code can begin further in.
        : _isPreformatted
        ? text.replaceFirst(RegExp(r'^(?: *\n)+'), '')
        : text.trimLeft();
    for (final atEnd in [false, true]) {
      while (spans.isNotEmpty) {
        final at = atEnd ? spans.length - 1 : 0;
        final text = trimmed(spans[at].text, atEnd: atEnd);
        if (text.isNotEmpty) {
          spans[at] = spans[at].withText(text);
          break;
        }
        spans.removeAt(at);
      }
    }
    if (spans.isEmpty) return;
    blocks.add(
      ShownText(spans, heading: _heading, isPreformatted: _isPreformatted),
    );
  }

  /// Null if nobody may be led there. Other kinds of addresses could start
  /// another program.
  static ShownLink? _linkTo(String? address, String text) {
    if (address == null || address.length > 4096) return null;
    final target = Uri.tryParse(address.replaceAll(_hidden, ''));
    if (target == null) return null;
    if (target.isScheme('matrix')) return ShownLink(target);
    if (!target.isScheme('https') && !target.isScheme('http') ||
        target.host.isEmpty) {
      return null;
    }
    final said = text.substring(0, min(text.length, 500));
    return ShownLink(
      target,
      place: target.host,
      doubts: {
        if (target.userInfo.isNotEmpty) LinkDoubt.hiddenPlace,
        if (_place
            .allMatches(said)
            .any((match) => !_isSame(match[1]!, target.host)))
          LinkDoubt.otherPlace,
      },
    );
  }

  static final _hidden = RegExp('[\u0000-\u0020\u007F-\u009F]');

  /// Only what is written as an address: "notes.md" is a file.
  static final _place = RegExp(
    r'(?:https?://(?:[^\s/@]*@)?|\b(?=www\.))([^\s/:?#@]+)',
    caseSensitive: false,
  );

  static bool _isSame(String said, String host) {
    String plain(String name) =>
        name.toLowerCase().replaceFirst(RegExp(r'^www\.'), '');
    return plain(said) == plain(host);
  }
}
