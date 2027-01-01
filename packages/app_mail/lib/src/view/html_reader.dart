// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:html/dom.dart';
import 'package:html/parser.dart';
// Only the name of a type, for a method that is overridden.
// ignore: implementation_imports
import 'package:html/src/token.dart' show Token;

import 'links.dart';
import 'sight.dart';
import 'style_sheet.dart' show lower, viewWidth;
import 'view_limits.dart';

/// What [readHtml] found.
///
/// With [hidesOnlyPreview] all that was left out is a short text before the
/// first word, as nearly every letter to many people has one for the list of
/// mails. It is certain that nobody sees it, and nothing else is in doubt.
typedef HtmlView = ({
  List<ShownBlock> blocks,
  bool mayHide,
  bool hidesOnlyPreview,
});

/// Turns the HTML of one part of a mail into blocks, by a list of what is
/// allowed: elements that are named here have a meaning, all others are only
/// containers of text, and those in [_dropped] go with all they hold.
///
/// [pathOf] gives the part with the picture that `cid:` names.
HtmlView readHtml(
  String source, {
  required LinkReader links,
  String? Function(String contentId)? pathOf,
}) {
  final (:document, :isOld) = parseBounded(source);
  final aside = _checkSize(document);
  final styles = Styles(document, isOld: isOld);
  // It can forbid styles, or ask for a dark page.
  for (final meta in document.querySelectorAll('meta')) {
    final attributes = meta.attributes;
    final content = lower(attributes['content'] ?? '');
    final name = lower(attributes['http-equiv'] ?? attributes['name'] ?? '');
    if (name == 'content-security-policy' ||
        name == 'default-style' ||
        name.endsWith('color-scheme') && !content.contains('light')) {
      styles.hasDoubt = true;
    }
  }
  // The parser and the browsers of today do not agree on where these end.
  if (_oddMarkup.allMatches(source).length > aside) styles.hasDoubt = true;
  final reader = _HtmlReader(styles, links, pathOf);
  final root = document.documentElement;
  if (root != null) reader.element(root, const Look(), const _Around());
  reader.endText();
  return (
    blocks: reader.blocks,
    mayHide: styles.hasDoubt || reader.leftOut > 0,
    hidesOnlyPreview:
        !styles.hasDoubt &&
        reader.leftOut > 0 &&
        reader.leftOut <= ViewLimits.preview &&
        !reader.leavesOutLater,
  );
}

/// Parses what a stranger has written, and throws [TooMuchHtml] where it grows
/// beyond what anybody writes. [isOld] is a page without a modern beginning.
({Document document, bool isOld}) parseBounded(String source) {
  // The parser puts names together letter by letter, in the square of their
  // length.
  if (_endlessName.hasMatch(source)) throw const TooMuchHtml();
  final parser = _BoundedParser(source.replaceAll(_hugeNumber, '&#xFFFD'));
  final document = parser.parse();
  return (document: document, isOld: parser.compatMode == 'quirks');
}

final _endlessName = RegExp(
  r'<(?:/?[a-z][^\s/>]{1000}|!doctype[^>]{2000})',
  caseSensitive: false,
);

/// Of a letter that does not exist. The parser gives up on it.
final _hugeNumber = RegExp('&#(?:[0-9]{9,}|[xX][0-9a-fA-F]{9,})');

/// Stops while the tree still grows. Letters such as `<b>` that are never closed
/// are repeated in every paragraph after them, so a few thousand letters of HTML
/// could become millions of elements.
final class _BoundedParser extends HtmlParser {
  _BoundedParser(super.input);

  var _made = 0;

  /// The parser asks this once for each piece of the source.
  @override
  bool inForeignContent(Token token, int type) {
    final repeated = tree.activeFormattingElements.length;
    _made += 1 + (repeated > 4 ? repeated : 0);
    if (_made > 2 * ViewLimits.nodes ||
        tree.openElements.length > ViewLimits.depth) {
      throw const TooMuchHtml();
    }
    // What is wrong in it nobody asks for.
    errors.clear();
    return super.inForeignContent(token, type);
  }
}

/// How many odd elements stand in comments only, where Outlook reads them.
int _checkSize(Document document) {
  var aside = 0;
  var count = 0;
  var depth = 0;
  for (var level = <Node>[document]; level.isNotEmpty; depth++) {
    count += level.length;
    if (depth > ViewLimits.depth || count > ViewLimits.nodes) {
      throw const TooMuchHtml();
    }
    for (final node in level) {
      if (node is Comment) {
        aside += _oddMarkup.allMatches(node.data ?? '').length;
      }
    }
    level = [for (final node in level) ...node.nodes];
  }
  return aside;
}

final _oddMarkup = RegExp(
  r'<(?:template|select|plaintext|noscript|portal|fencedframe)\b',
  caseSensitive: false,
);

const _dropped = {
  'applet', 'area', 'audio', 'base', 'canvas', 'datalist', 'dialog', 'embed',
  'frame', 'frameset', 'head', 'iframe', 'input', 'link', 'math', 'meta', //
  'meter', 'noembed', 'noframes', 'noscript', 'object', 'option',
  'param', 'plaintext', 'progress', 'rp', 'script', 'select', 'source', 'style',
  'svg', 'template', 'textarea', 'title', 'track', 'video', 'xml', 'xmp',
};

/// Those of them of which no program shows the text. With the others the mail
/// gets its note.
const _neverShown = {
  'audio', 'base', 'datalist', 'frameset', 'head', 'link', 'meta', //
  'meter', 'noembed', 'noframes', 'param', 'progress', 'rp', 'script', 'source',
  'style', 'template', 'title', 'track', 'video', 'area',
};

/// They begin and end a paragraph.
const _paragraphs = {
  'address', 'article', 'aside', 'body', 'button', 'caption', 'center', 'dd',
  'details', 'dir', 'div', 'dl', 'dt', 'fieldset', 'figcaption', 'figure', //
  'footer', 'form', 'header', 'html', 'legend', 'li', 'main', 'menu', 'nav',
  'p', 'pre', 'section', 'summary', 'table', 'tbody', 'td', 'tfoot', 'th',
  'thead', 'tr',
};

/// All others may be shown in a way of their own.
const _plain = {
  'a', 'abbr', 'acronym', 'b', 'bdi', 'bdo', 'big', 'blockquote', 'br', //
  'cite', 'code', 'col', 'colgroup', 'data', 'del', 'dfn', 'em', 'font', 'h1',
  'h2', 'h3', 'h4', 'h5', 'h6', 'hgroup', 'hr', 'i', 'img', 'ins', 'kbd',
  'label',
  'map',
  'mark',
  'nobr',
  'ol',
  'output',
  'picture',
  'q',
  'rt',
  'ruby',
  's',
  'samp', 'small', 'span', 'strike', 'strong', 'sub', 'sup', 'time', 'tt', 'u',
  'ul', 'var', 'wbr', 'basefont', 'bgsound',
};

/// Letters without a form, and those that turn the direction of others.
final _unseen = RegExp(
  '[\\u0000-\\u0008\\u000B\\u000C\\u000E-\\u001F\\u007F-\\u009F\\u00AD\\u034F'
  '\\u061C\\u115F\\u1160\\u17B4\\u17B5\\u180B-\\u180E\\u200B\\u200E\\u200F'
  '\\u202A-\\u202E\\u2060-\\u206F\\u3164\\uFEFF\\uFFA0\\uFFF9-\\uFFFB'
  '\\u{E0000}-\\u{E0FFF}]',
  unicode: true,
);

/// [text] without letters that nobody sees, and without towers of signs above or
/// below a letter: four are more than any language needs.
String seenLetters(String text) =>
    text.replaceAll(_unseen, '').replaceAllMapped(towers, (match) => match[1]!);

/// They reach over the lines around them.
final towers = RegExp(r'(\p{M}{4})\p{M}+', unicode: true);

final _gaps = RegExp(r'[ \t\r\n\f]+');

/// It can push what follows out of a box.
final _longGap = RegExp('(?:\u00A0 ?){16}');

/// What the elements around a text make of it.
final class _Around {
  const _Around({this.link, this.isCode = false, this.heading = 0});

  final ShownLink? link;
  final bool isCode;
  final int heading;
}

final class _HtmlReader {
  _HtmlReader(this._styles, this._links, this._pathOf);

  final Styles _styles;
  final LinkReader _links;
  final String? Function(String)? _pathOf;

  var blocks = <ShownBlock>[];
  var _spans = <ShownSpan>[];
  var _heading = 0;
  var _isPreformatted = false;

  /// Of the pictures within the HTML.
  var _room = ViewLimits.pictures;

  /// Letters that certainly nobody sees, and whether some of them stand behind a
  /// text that is seen.
  var leftOut = 0;
  var leavesOutLater = false;
  var _hasBegun = false;

  void _note() => _styles.hasDoubt = true;

  void _leaveOut(String text) {
    leftOut += max(_signs.allMatches(text).length, 1);
    leavesOutLater |= _hasBegun;
  }

  static final _signs = RegExp(r'[\p{L}\p{N}]', unicode: true);

  void element(Element element, Look parent, _Around around) {
    final tag = element.localName ?? '';
    final isForeign = element.namespaceUri != 'http://www.w3.org/1999/xhtml';
    if (_dropped.contains(tag) || isForeign) {
      if (isForeign || !_neverShown.contains(tag)) {
        // Its words, or those that it writes by itself.
        if (element.text.trim().isNotEmpty ||
            !const {'input', 'math', 'svg'}.contains(tag) ||
            const [
                  'value',
                  'placeholder',
                ].any(element.attributes.containsKey) &&
                element.attributes['type'] != 'hidden') {
          if (!parent.isHidden) _note();
        }
        // Nothing of it is shown here, but elsewhere it can lie over a text.
        _styles.lookOf(element, parent);
      } else if (tag == 'video' || tag == 'meter' || tag == 'progress') {
        _styles.lookOf(element, parent);
      }
      return;
    }
    // Outlook writes names with a colon; those with a hyphen mean nothing.
    if (!_paragraphs.contains(tag) &&
        !_plain.contains(tag) &&
        !tag.contains(RegExp('[:-]'))) {
      _note();
    }
    if (tag == 'table' && !parent.isHidden && _hasCellsOverCells(element)) {
      _note();
    }
    _content(element, tag, _styles.lookOf(element, parent), around);
  }

  void _content(Element element, String tag, Look look, _Around around) {
    // Without `open` a browser shows only the summary.
    final summary = tag == 'details' && !element.attributes.containsKey('open')
        ? element.children.where((e) => e.localName == 'summary').firstOrNull
        : null;
    final isClosed =
        tag == 'details' && !element.attributes.containsKey('open');
    void children([_Around? inside]) {
      for (final child in element.nodes) {
        final seen = isClosed && !identical(child, summary)
            ? look.hidden()
            : look;
        if (child is Text) _text(child.data, seen, inside ?? around);
        if (child is Element) this.element(child, seen, inside ?? around);
      }
    }

    switch (tag) {
      case 'br':
        _word = 0;
        if (!look.isHidden) _add(ShownSpan('\n', link: around.link));
      case 'hr':
        endText();
        if (!look.isHidden) blocks.add(const ShownLine());
      case 'img':
        _picture(element, look, around);
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        endText();
        children(_Around(link: around.link, heading: int.parse(tag[1])));
        endText();
      case 'ul' || 'ol' || 'menu' || 'dir':
        final items = <List<ShownBlock>>[];
        for (final child in element.nodes) {
          final item = _within(() {
            if (child is Text) _text(child.data, look, around);
            if (child is Element) this.element(child, look, around);
          });
          if (item.isNotEmpty) items.add(item);
        }
        if (items.isEmpty) return;
        final start = int.tryParse(element.attributes['start'] ?? '') ?? 1;
        blocks.add(
          ShownList(
            items,
            isOrdered: tag == 'ol',
            start: start.clamp(-99999, 99999),
          ),
        );
      case 'blockquote':
        final inside = _within(children);
        if (inside.isNotEmpty) blocks.add(ShownQuote(inside));
      case 'table' when !look.isHidden && _hasData(element):
        _table(element, look, around);
      case 'a':
        final link = _links.read(
          element.attributes['href'],
          seenLetters(
            // A picture that is not loaded shows its words.
            [
              element.text,
              for (final picture in element.getElementsByTagName('img'))
                ?picture.attributes['alt'],
            ].join(' '),
          ),
        );
        children(
          _Around(
            link: link ?? around.link,
            isCode: around.isCode,
            heading: around.heading,
          ),
        );
      case 'code' || 'tt' || 'kbd' || 'samp':
        children(
          _Around(link: around.link, isCode: true, heading: around.heading),
        );
      case _ when _paragraphs.contains(tag):
        endText();
        children();
        endText();
      default:
        children();
    }
  }

  /// Whether [text] is shown at this place. Notes what is not sure.
  bool _isSeen(String text, Look look, {bool isAlone = false}) {
    final sight = look.sight(isAlone: isAlone);
    if (sight == Sight.hidden) {
      _leaveOut(text);
      return false;
    }
    if (sight == Sight.doubtful) _note();
    return _hasBegun = true;
  }

  void _text(String data, Look look, _Around around) {
    final text = seenLetters(data);
    final isBlank = text.trim().isEmpty;
    if (isBlank && _spans.isEmpty) return;
    if (isBlank ? look.sight() == Sight.hidden : !_isSeen(text, look)) return;
    if (!isBlank) {
      if (look.towers ||
          towers.hasMatch(data) ||
          look.hasOddFont && _letters.allMatches(text).length > 2) {
        _note();
      }
      final room = min(
        look.boxRoom * 1.1,
        min(
          look.isClipped ? min(look.room, viewWidth) : look.room,
          look.groundRoom,
        ),
      );
      if (_isWide(text, look, room) || _longGap.hasMatch(text)) _note();
      _heading = around.heading;
      _isPreformatted |= look.isPreformatted;
    }
    _add(
      ShownSpan(
        look.isPreformatted
            ? text.replaceAll('\r\n', '\n').replaceAll('\t', '    ')
            : text.replaceAll(_gaps, ' '),
        isBold: look.isBold,
        isItalic: look.isItalic,
        isStruck: look.isStruck,
        isCode: around.isCode,
        link: around.link,
      ),
    );
  }

  static final _letters = RegExp(r'\p{L}', unicode: true);

  /// How wide the word is that goes on in the next text.
  var _word = 0.0;

  /// Whether a word is wider than the box that cuts it off. It can go on through
  /// many elements.
  bool _isWide(String text, Look look, double room) {
    if (!room.isFinite) return false;
    final size = look.size ?? 16;
    var isWide = false;
    void add(String part) {
      // Nobody has to know how wide a megabyte is.
      final counted = part.length > 2000 ? part.substring(0, 2000) : part;
      for (final rune in counted.runes) {
        _word += size * _widthOf(rune, isBold: look.isBold);
      }
      isWide |= _word > room;
    }

    var start = 0;
    for (final gap in _gaps.allMatches(text)) {
      add(text.substring(start, gap.start));
      _word = look.isNoWrap ? _word + size * .3 : 0;
      start = gap.end;
    }
    add(text.substring(start));
    return isWide;
  }

  /// A little more than in the usual fonts, as a part of their size.
  static double _widthOf(int rune, {required bool isBold}) {
    final width = switch (rune) {
      0x69 || 0x6A || 0x6C || 0x2E || 0x2C || 0x3A || 0x3B || 0x27 => .3,
      0x57 || 0x4D || 0x6D || 0x77 || 0x40 => .92,
      >= 0x61 && <= 0x7A || >= 0x30 && <= 0x39 || < 0x41 => .54,
      < 0x7F => .7,
      < 0x2000 => .65,
      _ => 1.0,
    };
    return isBold ? width * 1.07 : width;
  }

  void _add(ShownSpan span) {
    final last = _spans.lastOrNull;
    var text = span.text;
    // Of two spaces that meet, one is left.
    if (!_isPreformatted &&
        text.startsWith(' ') &&
        (last == null || last.text.endsWith(' ') || last.text.endsWith('\n'))) {
      text = text.substring(1);
    }
    if (text.isEmpty) return;
    // Many small pieces stay apart, or joining them would take its time.
    if (last != null && last.looksLike(span) && last.text.length < 500) {
      _spans.last = span.withText(last.text + text);
    } else {
      _spans.add(span.withText(text));
    }
  }

  /// Ends the paragraph.
  void endText() {
    if (_spans.any((span) => span.text.trim().isNotEmpty)) {
      blocks.add(
        ShownText(_spans, heading: _heading, isPreformatted: _isPreformatted),
      );
    }
    _spans = [];
    _word = 0;
    _heading = 0;
    _isPreformatted = false;
  }

  /// What [read] adds, as blocks of their own.
  List<ShownBlock> _within(void Function() read) {
    endText();
    final outer = blocks;
    blocks = [];
    read();
    endText();
    final inner = blocks;
    blocks = outer;
    return inner;
  }

  static final _points = RegExp(r'^\s*(\d{1,6})(?:\.\d+)?\s*(?:px)?\s*$');
  static final _own = RegExp(
    r'(?:^|[;\s])(?:max-)?(width|height)\s*:\s*(\d{1,6})(?:\.\d+)?(?:px|\s*(?:[;!]|$))',
    caseSensitive: false,
  );

  void _picture(Element element, Look look, _Around around) {
    if (look.isHidden || look.isUnseen) {
      final alt = (element.attributes['alt'] ?? '').trim();
      if (alt.isNotEmpty) _leaveOut(alt);
      return;
    }
    int? size(String name) {
      final style = _own
          .allMatches(element.attributes['style'] ?? '')
          .where((match) => lower(match[1]!) == name)
          .firstOrNull?[2];
      final written =
          style ?? _points.firstMatch(element.attributes[name] ?? '')?[1];
      return written == null ? null : int.parse(written);
    }

    final width = size('width');
    final height = size('height');
    final written = seenLetters(element.attributes['alt'] ?? '')
        .replaceAll(_gaps, ' ')
        .trim();
    final beside = 2 * (int.tryParse(element.attributes['hspace'] ?? '') ?? 0);
    if ((look.isClipped || look.groundRoom < viewWidth) &&
        (width ?? 0) + beside >
            min(min(look.room, look.groundRoom), viewWidth) * .8) {
      _note();
    }
    if ((width ?? 99) <= 2 || (height ?? 99) <= 2) {
      // Only there to tell the sender that somebody looks.
      if (written.isNotEmpty) _note();
      return;
    }
    final source = (element.attributes['src'] ?? '').trim();
    final uri = source.startsWith(RegExp('data:', caseSensitive: false))
        ? null
        : Uri.tryParse(source);
    String? path;
    Uri? remote;
    Uint8List? bytes;
    if (uri == null) {
      bytes = _bytesOf(source);
    } else if (uri.isScheme('cid')) {
      path = _pathOf?.call(_contentId(uri));
    } else if ((uri.isScheme('https') || uri.isScheme('http')) &&
        uri.host.isNotEmpty) {
      // Nothing is ever asked for without encryption.
      remote = uri.isScheme('https') ? uri : uri.replace(scheme: 'https');
    }
    final hasPlace = path != null || remote != null || bytes != null;
    // Without a picture it has the look of a text at this place. With one a
    // browser shows it for a moment at most, so dark words on a dark ground hide
    // nothing.
    final isSeen =
        written.isNotEmpty &&
        (hasPlace || _isSeen(written, look, isAlone: true));
    if (!hasPlace && !isSeen) return;
    final alt = isSeen ? written : '';
    _hasBegun = true;
    endText();
    int? shown(int? points) => points?.clamp(3, 4000);
    blocks.add(
      ShownPicture(
        path: path,
        bytes: bytes,
        remote: remote,
        alt: alt,
        width: shown(width),
        height: shown(height),
        link: around.link,
      ),
    );
  }

  static String _contentId(Uri uri) {
    try {
      return Uri.decodeComponent(uri.path);
    } on Object {
      return uri.path;
    }
  }

  Uint8List? _bytesOf(String source) {
    final comma = source.indexOf(',');
    if (comma < 0 || !source.substring(0, comma).contains('base64')) {
      return null;
    }
    if (source.length > _room) {
      _note();
      return null;
    }
    try {
      final bytes = base64.decode(
        base64.normalize(source.substring(comma + 1).replaceAll(_gaps, '')),
      );
      _room -= bytes.length;
      return bytes;
    } on FormatException {
      return null;
    }
  }

  /// Whether a table holds data: it has headings, or it is a grid of short texts.
  /// All others are only there for the layout.
  static bool _hasData(Element table) {
    if (const {
      'presentation',
      'none',
    }.contains(lower(table.attributes['role'] ?? ''))) {
      return false;
    }
    var hasHeader = false;
    var wide = 0;
    for (final one in table.querySelectorAll('*')) {
      switch (one.localName) {
        case 'table' || 'h1' || 'h2' || 'h3' || 'ul' || 'ol' || 'blockquote':
          return false;
        case 'th':
          hasHeader = true;
        case 'tr':
          if (one.children.where((e) => e.text.trim().isNotEmpty).length > 1) {
            wide++;
          }
        case 'td' when !hasHeader && one.text.trim().length > 200:
          return false;
      }
    }
    return hasHeader || wide > 1;
  }

  /// Whether a cell that is as wide as many lies over one that is as high as
  /// many, which browsers allow.
  static bool _hasCellsOverCells(Element table) {
    /// For each column, how many of the rows below it are taken.
    final taken = <int>[];
    var isOver = false;
    void row(Element row) {
      var at = 0;
      final isOpen = [for (final left in taken) left > 0];
      for (final cell in row.children) {
        int span(String name, int most) =>
            (int.tryParse(cell.attributes[name] ?? '') ?? 1).clamp(1, most);
        while (at < isOpen.length && isOpen[at]) {
          at++;
        }
        final rows = span('rowspan', 1000);
        for (final end = at + span('colspan', 50); at < end; at++) {
          if (at < isOpen.length && isOpen[at]) isOver = true;
          if (at > 200) return;
          if (at >= taken.length) taken.add(0);
          taken[at] = max(taken[at], rows);
        }
      }
      for (var i = 0; i < taken.length; i++) {
        if (taken[i] > 0) taken[i]--;
      }
    }

    for (final part in table.children) {
      if (part.localName == 'tr') row(part);
      if (const {'thead', 'tbody', 'tfoot'}.contains(part.localName)) {
        part.children.where((one) => one.localName == 'tr').forEach(row);
      }
      if (isOver) return true;
    }
    return false;
  }

  void _table(Element table, Look look, _Around around) {
    final rows = <List<ShownCell>>[];
    void visit(Element parent, Look look) {
      for (final child in parent.children) {
        switch (child.localName) {
          case 'thead' || 'tbody' || 'tfoot':
            visit(child, _styles.lookOf(child, look));
          case 'tr':
            final row = _styles.lookOf(child, look);
            final cells = [
              for (final cell in child.children)
                ShownCell(
                  _within(() => element(cell, row, around)),
                  isHeader: cell.localName == 'th',
                  columns: (int.tryParse(cell.attributes['colspan'] ?? '') ?? 1)
                      .clamp(1, 50),
                ),
            ];
            if (cells.any((cell) => cell.children.isNotEmpty)) rows.add(cells);
          default:
            // A caption stands above the table.
            element(child, look, around);
        }
      }
    }

    endText();
    visit(table, look);
    endText();
    if (rows.isNotEmpty) blocks.add(ShownTable(rows));
  }
}
