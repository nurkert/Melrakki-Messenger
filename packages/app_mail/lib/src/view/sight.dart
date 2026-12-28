// SPDX-License-Identifier: AGPL-3.0-or-later
/// What can be known about whether a text of a mail is seen, without a browser.
///
/// Text is left out only if a plain and common way of hiding it is certain. All
/// that is not understood, or depends on where a browser puts things, shows the
/// text and gives the mail its note. So each new case here can only take a note
/// away or leave text out: without it the text is shown and the note stands.
library;

import 'dart:math';

import 'package:html/dom.dart';

import 'colour.dart';
import 'style_sheet.dart';
import 'view_limits.dart';

/// What comes of a text.
enum Sight { shown, doubtful, hidden }

/// What an element passes on to those within it.
final class Look {
  const Look({
    this.isHidden = false,
    this.isUnseen = false,
    this.isDoubtful = false,
    this.isNarrow = false,
    this.isShort = false,
    this.isClipped = false,
    this.escapes = false,
    this.ink = Colour.black,
    this.fill = _unset,
    this.link = const Colour(0, 0, 238),
    this.grounds = const [Colour.white],
    this.opacity = 1,
    this.size = 16,
    this.isBold = false,
    this.isItalic = false,
    this.isStruck = false,
    this.isPreformatted = false,
    this.isInline = false,
    this.isRow = false,
    this.isRtl = false,
    this.room = double.infinity,
    this.inset = 0,
    this.groundRoom = double.infinity,
    this.bodyInk = Colour.black,
    this.shift = 0,
    this.hasOddFont = false,
    this.lineShare,
    this.linePoints,
    this.boxRoom = double.infinity,
    this.isNoWrap = false,
  });

  static const _unset = Colour(0, 0, 0, -1);

  /// Nothing within can undo it, and `visibility`, which a child can undo.
  final bool isHidden;
  final bool isUnseen;

  /// Something about its text is not known.
  final bool isDoubtful;

  /// Its text does not fit into it and stands somewhere else.
  final bool isNarrow;

  /// In a box that may be too low for all that it holds.
  final bool isShort;

  /// In a box that cuts off what does not fit.
  final bool isClipped;

  /// It may stand outside of the background of what is around it.
  final bool escapes;

  /// Null if it is not known, as for [grounds], where the last one is behind the
  /// text.
  final Colour? ink;
  final Colour? fill;
  final Colour? link;
  final List<Colour?> grounds;
  final double opacity;
  final double? size;
  final bool isBold;
  final bool isItalic;
  final bool isStruck;
  final bool isPreformatted;
  final bool isInline;

  /// Its children share their width among each other.
  final bool isRow;
  final bool isRtl;

  /// Width of the smallest box that cuts off.
  final double room;

  /// What the paddings and margins within that box take at the left.
  final double inset;

  /// Width of the box whose background is behind the text.
  final double groundRoom;
  final Colour? bodyInk;

  /// By how much it and those around it are moved over others. Each of many can
  /// do so by a little.
  final double shift;

  /// Its letters may have no form, or that of a sign.
  final bool hasOddFont;

  /// Height of a line, as a part of the size of the letters or in points. Null
  /// for what the font wants.
  final double? lineShare;
  final double? linePoints;

  /// Width of the box it is in, over whose edge it goes on if it needs more.
  final double boxRoom;
  final bool isNoWrap;

  /// Whether large letters reach far over the lines around theirs.
  bool get towers {
    final size = this.size ?? 0;
    final line = linePoints ?? (lineShare ?? 2) * size;
    return size * 1.15 - line > 16;
  }

  /// Below [_unreadable] nobody can read a text, and below [_faint] hardly.
  static const _unreadable = 1.2;
  static const _faint = 1.5;

  /// Of a text. [isAlone] says that it is the only thing at its place and brings
  /// room of its own, as the words for a picture do.
  Sight sight({bool isAlone = false}) {
    if (isHidden || isUnseen || opacity < .1) return Sight.hidden;
    final size = this.size;
    if (size != null && size < 2) return Sight.hidden;
    final ink = identical(fill, _unset) ? this.ink : fill;
    final ground = grounds.last;
    // Letters without a colour can be cut out of a picture.
    if (ink == null || ground == null) return Sight.doubtful;
    final contrast = ink.contrastOn(ground);
    if (contrast < _unreadable && !escapes && !ink.differsFrom(ground)) {
      return Sight.hidden;
    }
    final isDoubtful =
        this.isDoubtful ||
        (isNarrow || isShort) && !isAlone ||
        opacity < .4 ||
        size == null ||
        size < 6 ||
        size > 200 ||
        ink.faded(opacity).contrastOn(ground) < _faint ||
        escapes &&
            grounds.any((one) => one == null || ink.contrastOn(one) < _faint);
    return isDoubtful ? Sight.doubtful : Sight.shown;
  }

  Look hidden() => const Look(isHidden: true);
}

/// The styles of one mail.
final class Styles {
  Styles(Document document, {required this.isOld}) {
    for (final element in document.querySelectorAll('style,link')) {
      _add(element);
    }
    document.children.forEach(_measure);
  }

  /// What the elements hold, counted once: asking each of many nested ones for
  /// all of its text would take the square of their number.
  final _held = Expando<_Held>();

  _Held _measure(Element element) {
    var letters = 0;
    var breaks = 0;
    var isLine = true;
    for (final child in element.nodes) {
      if (child is Text) letters += child.data.trim().length;
      if (child is! Element) continue;
      final held = _measure(child);
      letters += held.letters;
      breaks += held.breaks + (_newLines.contains(child.localName) ? 1 : 0);
      isLine &= held.isLine && !_highParts.contains(child.localName);
    }
    return _held[element] = (letters: letters, breaks: breaks, isLine: isLine);
  }

  static const _newLines = {'br', 'p', 'div', 'tr', 'li', 'h1', 'h2', 'h3'};

  /// They can be higher than a line, or begin one.
  static const _highParts = {
    'p', 'div', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'hr', 'img', 'br', //
    'table', 'ul', 'ol', 'pre', 'center', 'button', 'blockquote', 'iframe',
    'input', 'video', 'object',
  };

  var _steps = 0;
  void _step(int count) {
    if ((_steps += count) > ViewLimits.steps) throw const TooMuchHtml();
  }

  /// Without a doctype, or with an old one, some rules are others.
  final bool isOld;

  /// Something was not understood that could hide a text, or lie over one.
  bool hasDoubt = false;

  final _rules = <String, List<(int, StyleRule)>>{};
  var _count = 0;

  void _add(Element element) {
    final attributes = element.attributes;
    if (element.localName == 'link') {
      // One from the web is never loaded, so what it says is not known.
      final kind = lower(attributes['rel'] ?? '');
      if (kind.contains('stylesheet') &&
          !isListOfFonts(attributes['href'] ?? '')) {
        hasDoubt = true;
      }
      return;
    }
    final type = lower(attributes['type'] ?? '');
    if (type.isNotEmpty && type != 'text/css') return;
    final holds = mediaHolds(attributes['media'] ?? '');
    if (holds == false) return;
    final isPlain =
        holds == true &&
        element.namespaceUri == _html &&
        !attributes.containsKey('title');
    final (:rules, :isClear) = readSheet(element.text, isHarmless: _isHarmless);
    if (!isClear || !isPlain) hasDoubt = true;
    for (final rule in rules) {
      final last = rule.selector.steps.last;
      final condition = last.conditions
          .where((one) => one.kind.index <= ConditionKind.ofClass.index)
          .firstOrNull;
      final key = switch (condition?.kind) {
        ConditionKind.id => '#${lower(condition!.name)}',
        ConditionKind.ofClass => '.${lower(condition!.name)}',
        _ => last.type ?? '*',
      };
      (_rules[key] ??= []).add((_count++, rule));
    }
  }

  static const _html = 'http://www.w3.org/1999/xhtml';

  Look lookOf(Element element, Look parent) {
    if (parent.isHidden) return parent;
    final rules = [
      for (final key in {
        '*',
        element.localName,
        if (element.attributes['id'] case final id?) '#${lower(id)}',
        for (final own in _classesOf(element)) '.${lower(own)}',
      })
        for (final one in _rules[key] ?? const <(int, StyleRule)>[])
          if (_matches(one.$2.selector, element)) one,
    ];
    rules.sort((a, b) {
      final weight = a.$2.selector.weight.compareTo(b.$2.selector.weight);
      return weight != 0 ? weight : a.$1.compareTo(b.$1);
    });
    final box = _Box(element, parent, _held[element], isOld: isOld);
    final written = readDeclarations(element.attributes['style'] ?? '');
    if (!written.isClear) hasDoubt = true;
    final own = [
      for (final (_, rule) in rules)
        if (rule.selector.element == null) ...rule.declarations,
      ...written.found,
    ];
    _step(4 * (rules.length + own.length));
    own.where((one) => !one.isImportant).forEach(box.apply);
    own.where((one) => one.isImportant).forEach(box.apply);
    final look = box.look();
    if (!look.isHidden) {
      if (box.mayCover) hasDoubt = true;
      for (final (_, rule) in rules) {
        // What it paints can lie over a text.
        if (rule.selector.element != null &&
            !rule.declarations.every(_isPlainBeside)) {
          hasDoubt = true;
        }
      }
    }
    return look;
  }

  static bool _isPlainBeside(Declaration one) => switch (one.name) {
    'content' => const {'""', "''", 'none', 'normal'}.contains(one.value),
    'clear' ||
    'visibility' ||
    'line-height' ||
    'font-size' ||
    'display' ||
    'font-family' ||
    'box-sizing' => true,
    _ => _foreign.hasMatch(one.name) || one.value == '0',
  };

  bool _matches(Selector selector, Element element) {
    final steps = selector.steps;
    bool from(int index, Element element) {
      if (!_fits(steps[index], element)) return false;
      if (index == 0) return true;
      final combinator = steps[index].combinator;
      if (combinator == '+' || combinator == '~') {
        final all = _siblings(element);
        for (var at = _place(element) - 2; at >= 0; at--) {
          if (from(index - 1, all[at])) return true;
          if (combinator == '+') return false;
        }
        return false;
      }
      for (Element? other = element.parent; other != null;) {
        if (from(index - 1, other)) return true;
        if (combinator == '>') return false;
        other = other.parent;
      }
      return false;
    }

    return from(steps.length - 1, element);
  }

  bool _fits(SelectorStep step, Element element) {
    _step(1);
    if (step.type != null && step.type != element.localName) return false;
    for (final (:kind, :name, value: asked) in step.conditions) {
      final given = element.attributes[name];
      _step(1 + (given?.length ?? 0) ~/ 8);
      if (asked != null && given == null) return false;
      // The case of what old HTML has does not matter.
      final isOld = _anyCase.contains(name);
      final written = isOld && asked != null ? lower(given!) : given;
      final value = isOld && asked != null ? lower(asked) : asked;
      final fits = switch (kind) {
        ConditionKind.id => _isSame(element.attributes['id'], name),
        ConditionKind.ofClass => _classesOf(
          element,
        ).any((own) => _isSame(own, name)),
        ConditionKind.has => written != null,
        ConditionKind.equals => written == value,
        ConditionKind.starts => value != '' && written!.startsWith(value!),
        ConditionKind.ends => value != '' && written!.endsWith(value!),
        ConditionKind.contains => value != '' && written!.contains(value!),
        ConditionKind.word =>
          value != '' && written!.split(_gaps).contains(value),
        ConditionKind.link =>
          element.localName == 'a' && element.attributes.containsKey('href'),
        ConditionKind.first => _place(element) == 1,
        ConditionKind.last => identical(_siblings(element).last, element),
        ConditionKind.odd => _place(element).isOdd,
        ConditionKind.even => _place(element).isEven,
      };
      if (!fits) return false;
    }
    return true;
  }

  static Iterable<String> _classesOf(Element element) =>
      (element.attributes['class'] ?? '').split(_gaps).where((e) => e != '');
  static final _gaps = RegExp(r'[ \t\r\n\f]+');

  /// By the list of the HTML standard, without those that mails never have.
  static const _anyCase = {
    'align', 'alink', 'bgcolor', 'charset', 'clear', 'color', 'compact', 'dir',
    'direction', 'face', 'frame', 'hreflang', 'http-equiv', 'lang', 'language',
    'link', 'media', 'nohref', 'noshade', 'nowrap', 'rel', 'rev', 'rules', //
    'scope', 'shape', 'target', 'text', 'type', 'valign', 'vlink',
  };

  bool _isSame(String? one, String other) {
    if (one == null || one == other) return one != null;
    if (lower(one) != lower(other)) return false;
    // With a doctype capitals count, and an honest mail does not mix them.
    if (!isOld) hasDoubt = true;
    return true;
  }

  final _placesOf = Expando<int>();
  final _siblingsOf = Expando<List<Element>>();

  /// The children of its parent. The library makes the list anew each time.
  List<Element> _siblings(Element element) {
    final parent = element.parent;
    if (parent == null) return [element];
    return _siblingsOf[parent] ??= () {
      final all = [...parent.children];
      for (final (index, one) in all.indexed) {
        _placesOf[one] = index + 1;
      }
      return all;
    }();
  }

  /// From 1.
  int _place(Element element) {
    _siblings(element);
    return _placesOf[element] ?? 1;
  }
}

/// Can neither hide a text nor lie over one.
bool _isHarmless(Declaration one) =>
    _harmless.contains(one.name) ||
    _foreign.hasMatch(one.name) ||
    switch (one.name) {
      'display' => one.value != 'none' && _displays.contains(one.value),
      'visibility' => one.value == 'visible',
      'position' => const {'static', 'relative'}.contains(one.value),
      'font-family' => !isOddFont(one.value),
      'vertical-align' => _isLowered(one.value),
      'white-space' => one.value == 'normal',
      'color-scheme' => one.value.startsWith('light'),
      'width' || 'max-width' || 'min-width' => (_length(one.value) ?? 0) > 40,
      'padding' || 'margin' => _lengths(
        one.value,
      ).every((length) => length != null && length >= 0 && length <= 60),
      'font-size' || 'line-height' => switch (_length(one.value)) {
        final length? => length >= 10 && length <= 60,
        _ => false,
      },
      _ => false,
    };

/// Whether the first of the fonts has signs or nothing where others have letters.
/// Those behind it are only for letters that it does not have.
bool isOddFont(String families) => _oddFont.hasMatch(
  families.split(',').first.replaceAll(RegExp('[ ._-]'), ''),
);
final _oddFont = RegExp(
  'lastresort|blank|redact|dings|ornament|symbol|barcode|code39|code128'
  '|libre39|icon|notdef',
);

/// `vertical-align`, if it leaves the text about where it is.
bool _isLowered(String value) =>
    !value.contains(RegExp('[0-9(]')) || (_length(value)?.abs() ?? 99) <= 8;

/// Of other programs than browsers, or of browsers that are gone.
final _foreign = RegExp('^(?:mso-|-ms-|-moz-|-o-|-premailer-|_|tab-interval)');

const _harmless = {
  // Letters.
  'font-style', 'font-weight', 'font-variant', 'font-display',
  'font-variant-caps', 'font-variant-ligatures', 'font-stretch', 'src',
  'font-feature-settings', 'font-variant-numeric', 'font-variant-east-asian',
  'font-kerning', 'font-optical-sizing', 'font-variation-settings',
  'text-decoration-line', 'text-decoration-color',
  'text-decoration-style', 'text-transform',
  'text-rendering', '-webkit-font-smoothing',
  '-webkit-text-size-adjust', 'text-size-adjust', 'caret-color', 'quotes',
  // Lines.
  'text-align', 'text-align-last', 'text-justify', 'word-break', 'word-wrap',
  'overflow-wrap', 'line-break', 'hyphens', '-webkit-hyphens', 'orphans',
  'widows', '-webkit-nbsp-mode', '-webkit-line-break',
  'direction', 'layout-grid-mode', 'punctuation-wrap', 'text-autospace',
  'text-wrap', 'text-wrap-mode', 'text-wrap-style',
  // Boxes and tables.
  'border-collapse', 'border-color', 'border-style',
  'border-top-color', 'border-right-color', 'border-bottom-color',
  'border-left-color', 'border-top-style', 'border-right-style',
  'border-bottom-style',
  'border-left-style',
  'box-sizing',
  '-webkit-box-sizing',
  'table-layout',
  'empty-cells', 'caption-side', 'clear',
  'list-style-position', 'list-style-image',
  // Flexible boxes, as long as nothing is cut off.
  'align-items', 'align-self', 'align-content', 'justify-content',
  'justify-items', 'justify-self', 'flex-wrap', 'flex-flow',
  'flex', 'flex-grow', 'flex-shrink', 'flex-basis',
  // Behind a text, and never known anyway if there is a picture.
  'background-repeat', 'background-position', 'background-size',
  'background-attachment', 'background-origin',
  // Behaviour, print and programs.
  'cursor', 'outline-color', 'outline-style', 'resize', 'user-select',
  '-webkit-user-select', 'pointer-events', 'transition', 'transition-property',
  'transition-duration', 'transition-timing-function', '-webkit-transition',
  'page', 'page-break-before', 'page-break-after', 'page-break-inside',
  'break-before', 'break-after', 'break-inside', 'object-fit',
  'object-position', 'interpolation-mode', 'supported-color-schemes', 'size',
  'scroll-behavior', '-webkit-tap-highlight-color',
  '-webkit-overflow-scrolling',
  'text-overflow',
  '-webkit-user-modify',
  'image-rendering',
};

/// They do nothing with `none`, `normal` or `auto`, and are not understood with
/// anything else.
const _off = {
  'transform',
  '-webkit-transform',
  'animation',
  '-webkit-animation',
  'clip',
  'clip-path',
  'mask',
  'text-shadow',
  'mix-blend-mode',
  'contain',
  'columns',
  'unicode-bidi',
  '-webkit-text-security',
  'backdrop-filter',
  'will-change',
  'background-blend-mode',
  'inset',
  'font-size-adjust',
  '-webkit-line-clamp',
};

const _displays = {
  'none', 'block', 'inline', 'inline-block', 'table', 'table-row', //
  'table-cell', 'table-header-group', 'table-row-group', 'table-footer-group',
  'inline-table', 'flex', 'inline-flex', 'list-item', 'grid', 'flow-root',
  '-webkit-box', '-webkit-inline-box',
};

const _units = {
  'px': 1.0, 'pt': 4 / 3, 'em': 16.0, 'rem': 16.0, 'ex': 8.0, 'ch': 8.0, //
  'cm': 37.8, 'mm': 3.78, 'in': 96.0, 'pc': 16.0,
};
final _written = RegExp(r'^([+-]?(?:\d{1,9}(?:\.\d*)?|\.\d+))([a-z]*|%)$');

/// In points; [em] is the size of the letters and [whole] what a percentage is
/// of. Null if it is not understood.
double? _length(String value, {double em = 16, double whole = viewWidth}) {
  final match = _written.firstMatch(value);
  if (match == null || match[1]!.endsWith('.')) return null;
  final number = double.parse(match[1]!);
  return switch (match[2]!) {
    '' => number == 0 ? 0 : null,
    '%' => number * whole / 100,
    'em' => number * em,
    'ex' || 'ch' => number * em / 2,
    final unit => switch (_units[unit]) {
      final factor? => number * factor,
      _ => null,
    },
  };
}

List<double?> _lengths(String value, {double em = 16}) => [
  for (final part in value.split(' '))
    part == 'auto' ? 0 : _length(part, em: em),
];

/// Letters, new lines, and whether nothing in it is higher than a line.
typedef _Held = ({int letters, int breaks, bool isLine});

/// Collects what is said about one element.
final class _Box {
  _Box(this.element, this.parent, this._held, {required bool isOld})
    : _ink = parent.ink,
      _fill = parent.fill,
      _size = parent.size,
      _isUnseen = parent.isUnseen,
      _hasOddFont = parent.hasOddFont,
      _isBold = parent.isBold,
      _isItalic = parent.isItalic,
      _isStruck = parent.isStruck,
      _isPreformatted = parent.isPreformatted,
      _isNoWrap = parent.isNoWrap,
      _lineShare = parent.lineShare,
      _linePoints = parent.linePoints {
    _byItself(isOld: isOld);
    _byAttributes();
  }

  final Element element;
  final Look parent;
  final _Held? _held;
  bool _isRtl = false;

  /// It may lie over the text of others.
  bool mayCover = false;

  /// What is not understood, by the name of the property.
  final _unclear = <String>{};
  Colour? _ink;
  Colour? _fill;
  Colour? _link;
  double? _size;
  bool _isUnseen;
  bool _isBold;
  bool _isItalic;
  bool _isStruck;
  bool _isPreformatted;
  Colour? _ground = Colour.clear;
  bool _hasPicture = false;
  bool _isHidden = false;
  bool _isRound = false;
  double _radius = 0;
  double _border = 0;
  bool _isNoWrap;

  /// Said about this element. A cell gets as wide as its words then.
  bool _setsNoWrap = false;
  double _opacity = 1;

  /// As a part of the size of the letters, which may be said later, or in points.
  double? _lineShare;
  double? _linePoints;
  double? get _line =>
      _linePoints ?? (_lineShare == null ? null : _lineShare! * (_size ?? 16));
  String _display = '';
  String _position = 'static';
  bool _floats = false;
  String _across = 'visible';
  String _down = 'visible';

  /// With one of the two a browser changes the other one, too.
  bool get _cuts => [_across, _down].any(const {'hidden', 'clip'}.contains);
  bool get _scrolls => [_across, _down].any(const {'auto', 'scroll'}.contains);
  bool _hasOddFont;

  /// `width`, `max-height`, `margin-left`, `top` and the like, in points.
  final _lengthsOf = <String, double>{};

  String get _tag => element.localName ?? '';

  void _byItself({required bool isOld}) {
    switch (_tag) {
      case 'a' when element.attributes.containsKey('href'):
        _ink = parent.link;
      case 'b' || 'strong' || 'th':
        _isBold = true;
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        _isBold = true;
        _grow(const [2, 1.5, 1.17, 1, .83, .67][int.parse(_tag[1]) - 1]);
      case 'small' || 'sub' || 'sup':
        _grow(1 / 1.2);
      case 'big':
        _grow(1.2);
      case 'i' || 'em' || 'cite' || 'dfn' || 'var' || 'address':
        _isItalic = true;
      case 's' || 'strike' || 'del':
        _isStruck = true;
      case 'pre':
        _isPreformatted = true;
      case 'nobr':
        _setsNoWrap = _isNoWrap = true;
      case 'mark':
        _ground = const Colour(255, 255, 0);
        _ink = Colour.black;
      case 'button':
        _ground = const Colour(239, 239, 239);
        _ink = Colour.black;
      case 'marquee' || 'bdo':
        mayCover = true;
      case 'details' when element.attributes.containsKey('name'):
        // Of those with one name only one is open.
        mayCover = true;
      case 'table' when isOld:
        _ink = parent.bodyInk;
        _size = 16;
    }
  }

  /// Some browsers stop at 6 points, others never.
  void _grow(num factor) =>
      _size = _size == null ? null : max(_size! * factor, min(_size!, 5));

  void _byAttributes() {
    final attributes = element.attributes;
    void colour(String name, void Function(Colour?) set) {
      final value = trimSpaces(lower(attributes[name] ?? ''));
      if (value.isNotEmpty) set(Colour.ofAttribute(value));
    }

    if (attributes.containsKey('hidden')) _isHidden = true;
    if (const {'table', 'img', 'iframe'}.contains(_tag)) {
      _floats = const {
        'left',
        'right',
      }.contains(lower(attributes['align'] ?? ''));
    }
    if (attributes.containsKey('popover')) mayCover = true;
    if (attributes.containsKey('nowrap') && _tag.startsWith('t')) {
      _isNoWrap = true;
    }
    _isRtl = switch (lower(attributes['dir'] ?? '')) {
      'rtl' => true,
      'ltr' => false,
      _ => parent.isRtl,
    };
    if (const {
      'body', 'table', 'thead', 'tbody', 'tfoot', 'tr', 'td', 'th', //
      'marquee',
    }.contains(_tag)) {
      colour('bgcolor', (value) => _ground = value);
      if (trimSpaces(attributes['background'] ?? '').isNotEmpty) {
        _hasPicture = true;
      }
    }
    if (_tag == 'body') {
      colour('text', (value) => _ink = value);
      colour('link', (value) => _link = value);
    }
    // Space around every cell.
    for (final name in const ['cellpadding', 'cellspacing']) {
      final space = int.tryParse(attributes[name] ?? '') ?? 0;
      if (space > (parent.isClipped ? 25 : 100)) mayCover = true;
    }
    if (_tag == 'font') {
      colour('color', (value) => _ink = value);
      final written = _fontSize.firstMatch(attributes['size'] ?? '');
      if (written != null) {
        final number = int.parse(written[2]!);
        final step = switch (written[1]) {
          '+' => 3 + number,
          '-' => 3 - number,
          _ => number,
        };
        _size = const [
          10.0,
          13.0,
          16.0,
          18.0,
          24.0,
          32.0,
          48.0,
        ][step.clamp(1, 7) - 1];
      }
      if (isOddFont(lower(attributes['face'] ?? ''))) _hasOddFont = true;
    }
  }

  static final _fontSize = RegExp(r'^\s*([+-]?)(\d{1,3})');

  void apply(Declaration one) {
    final (:name, :value, isImportant: _) = one;
    if (_harmless.contains(name) || _foreign.hasMatch(name)) {
      _format(name, value);
      return;
    }
    _isUnderstood(name, value) ? _unclear.remove(name) : _unclear.add(name);
  }

  void _format(String name, String value) {
    switch (name) {
      case 'font-weight':
        final weight = int.tryParse(value);
        _isBold = weight != null
            ? weight >= 600
            : const {'bold', 'bolder'}.contains(value);
      case 'font-style':
        _isItalic = value != 'normal';
      case 'text-decoration-line':
        _isStruck = value.contains('line-through');
      case 'direction':
        _isRtl = value == 'rtl';
    }
  }

  bool _isUnderstood(String name, String value) {
    switch (name) {
      case 'color':
        if (value == 'inherit') {
          _ink = parent.ink;
        } else {
          _ink = const {'windowtext', 'canvastext'}.contains(value)
              ? Colour.black
              : Colour.read(value);
        }
        return true;
      case '-webkit-text-fill-color':
        _fill = Colour.read(value);
        return true;
      case 'background-color':
        _ground = Colour.read(value);
        return true;
      case 'background-image':
        _hasPicture = value != 'none';
        return true;
      case 'background':
        return _background(value);
      case 'opacity':
        final match = _written.firstMatch(value);
        if (match == null || value.endsWith('.') || match[2] != '') {
          return false;
        }
        _opacity = double.parse(value).clamp(0, 1);
        return true;
      case 'font-size':
        _size = value == 'inherit' ? parent.size : _letters(value);
        return true;
      case 'font':
        return _font(value);
      case 'font-family':
        _hasOddFont = isOddFont(value);
        return true;
      case 'vertical-align':
        return _isLowered(value);
      case 'border-spacing':
        return _isAtMost(value, parent.isClipped ? 25 : 100);
      case 'text-underline-offset':
        return value == 'auto' || !value.startsWith('-') && _isAtMost(value, 9);
      case 'line-height':
        _lineShare = _linePoints = null;
        final match = _written.firstMatch(value);
        if (match == null || match[1]!.endsWith('.')) {
          return value == 'normal' || value == 'inherit';
        }
        final number = double.parse(match[1]!);
        switch (match[2]) {
          case '' || 'em':
            _lineShare = number;
          case '%':
            _lineShare = number / 100;
          default:
            _linePoints = _length(value);
        }
        return _line != null;
      case 'display':
        _display = value;
        return _displays.contains(value);
      case 'visibility':
        _isUnseen = value == 'hidden' || value == 'collapse';
        return _isUnseen || value == 'visible';
      case 'overflow' || 'overflow-x' || 'overflow-y':
        final both = value.split(' ');
        if (name != 'overflow-y') _across = both.first;
        if (name != 'overflow-x') _down = both.last;
        return both.every(
          const {'hidden', 'clip', 'auto', 'scroll', 'visible'}.contains,
        );
      case 'position':
        _position = value;
        return const {
          'static', 'relative', 'absolute', 'fixed', //
        }.contains(value);
      case 'float':
        _floats = value != 'none';
        return const {'none', 'left', 'right'}.contains(value);
      case 'white-space':
        _setsNoWrap = _isNoWrap = value == 'nowrap' || value == 'pre';
        _isPreformatted = value.startsWith('pre') && value != 'pre-line';
        return const {
          'normal', 'nowrap', 'pre', 'pre-wrap', 'pre-line', 'break-spaces', //
        }.contains(value);
      case 'height' || 'max-height' || 'min-height' when value.endsWith('%'):
        // Of something that has no height of its own it is none.
        _lengthsOf.remove(name);
        return true;
      case 'height' || 'max-height' || 'min-height':
      case 'width' || 'max-width' || 'min-width':
      case 'top' || 'left' || 'right' || 'bottom':
      case 'text-indent' || 'letter-spacing' || 'word-spacing':
      case 'margin-top' || 'margin-right' || 'margin-bottom' || 'margin-left':
      case 'padding-top' || 'padding-right':
      case 'padding-bottom' || 'padding-left':
        final length = _length(value, em: _size ?? 16);
        if (length == null) {
          _lengthsOf.remove(name);
        } else {
          _lengthsOf[name] = length;
        }
        return length != null || value == _nothing(name);
      case 'margin' || 'padding':
        final all = _lengths(value, em: _size ?? 16);
        if (all.length > 4 || all.contains(null)) return false;
        for (final (index, side) in const [
          'top', 'right', 'bottom', 'left', //
        ].indexed) {
          final which = switch (all.length) {
            1 => 0,
            2 => index % 2,
            3 => index == 3 ? 1 : index,
            _ => index,
          };
          _lengthsOf['$name-$side'] = all[which]!;
        }
        return true;
      case 'border' || 'border-top' || 'border-right' || 'border-bottom':
      case 'border-left' || 'border-width' || 'border-top-width':
      case 'border-right-width' || 'border-bottom-width':
      case 'border-left-width' || 'outline' || 'outline-width':
      case 'outline-offset':
        for (final part in value.split(' ')) {
          _border = max(_border, _length(part) ?? 0);
        }
        return _isAtMost(value, name.startsWith('outline') ? 4 : 30);
      case 'text-decoration' || 'text-decoration-thickness':
        _isStruck = value.contains('line-through');
        return _isAtMost(value, 2);
      case 'gap' || 'row-gap' || 'column-gap':
        return _isAtMost(value, 60);
      case 'border-radius' || '-webkit-border-radius':
      case 'border-top-left-radius' || 'border-top-right-radius':
      case 'border-bottom-left-radius' || 'border-bottom-right-radius':
        final radius = _lengths(value.replaceAll(' / ', ' ')).nonNulls;
        _isRound = value.contains('%');
        _radius = radius.fold(0, max);
        return !value.contains('(');
      case 'list-style' || 'list-style-type':
        return !value.contains(RegExp('["\']'));
      case 'box-shadow' || '-webkit-box-shadow':
        return !value.contains('inset') &&
            !value.contains(' -') &&
            _isAtMost(value, 40) &&
            // What makes it larger than the box, not what makes it soft.
            !value.contains(_wideShadow);
      case 'color-scheme':
        return value.startsWith('light') || value == 'normal';
      case '-webkit-text-stroke' || '-webkit-text-stroke-width':
        return value == '0' || value == '0px';
      case 'zoom':
        return value == '1' || value == '100%' || value == 'normal';
      case 'z-index':
        return !value.startsWith('-');
      case 'filter':
        // Old ones, which no browser knows any more.
        return value == 'none' ||
            value.startsWith('alpha(') ||
            value.startsWith('progid:');
      case _ when name.startsWith('--'):
        return true;
      default:
        return _off.contains(name) &&
            const {'none', 'normal', 'auto'}.contains(value);
    }
  }

  static String _nothing(String name) => switch (name) {
    'max-height' || 'max-width' => 'none',
    'letter-spacing' || 'word-spacing' => 'normal',
    'text-indent' => '',
    _ when name.startsWith('padding') => '',
    _ => 'auto',
  };

  static bool _isAtMost(String value, double most) {
    if (value.contains(_worked)) return false;
    for (final part in value.replaceAll(_calls, '').split(' ')) {
      if (!part.startsWith(_digit)) continue;
      final length = _length(part);
      if (length == null || length.abs() > most) return false;
    }
    return true;
  }

  static final _wideShadow = RegExp(
    r'(?:^|[ ,])(?:[\d.]+(?:px)? ){3}(?:[7-9]|\d{2,}|[\d.]+(?!px)[a-z])',
  );
  static final _worked = RegExp(r'(?:var|calc|min|max|clamp|env)\(');
  static final _digit = RegExp(r'[+-]?\.?\d');
  static final _calls = RegExp(r'\([^()]*\)');

  double? _letters(String value) {
    final around = parent.size;
    return switch (value) {
      'xx-small' => 9,
      'x-small' => 10,
      'small' => 13,
      'medium' || 'initial' => 16,
      'large' => 18,
      'x-large' => 24,
      'xx-large' => 32,
      'smaller' => around == null ? null : around / 1.2,
      'larger' => around == null ? null : around * 1.2,
      _ when around == null && RegExp('[^r]em|%').hasMatch(value) => null,
      _ => _length(value, em: around ?? 16, whole: around ?? 16),
    };
  }

  /// `italic bold 12px/1.5 Arial, sans-serif`, in this order.
  bool _font(String value) {
    if (value == 'inherit') {
      _size = parent.size;
      return true;
    }
    final match = _shortFont.firstMatch(value);
    if (match == null || _noFamily.hasMatch(match[4]!)) {
      _size = null;
      return false;
    }
    _size = _letters(match[2]!);
    _isBold = match[1]!.contains(RegExp('bold|[6-9]00'));
    _isItalic = match[1]!.contains('italic');
    _hasOddFont = isOddFont(match[4]!);
    _lineShare = _linePoints = null;
    final line = match[3];
    return line == null ||
        line == 'normal' ||
        _isUnderstood('line-height', line);
  }

  static final _shortFont = RegExp(
    r'^((?:(?:normal|italic|oblique) )?(?:small-caps )?(?:(?:bold|[1-9]00) )?)'
    r'((?:\d|\.)[\w.%]*)(?: ?/ ?([\w.%]+))? '
    '((?:$_family)(?: ?, ?(?:$_family))*)\$',
  );
  static const _family =
      '"[^"]+"|\'[^\']+\'|-?[a-z_][\\w-]*(?: [a-z_][\\w-]*)*';
  static final _noFamily = RegExp(
    r'\b(?:inherit|initial|unset|revert|revert-layer|default)\b',
  );

  /// Only in the usual order. A browser takes others too, but drops those with
  /// anything twice.
  bool _background(String value) {
    final match = _shortGround.firstMatch(value);
    if (match == null ||
        match[1] != null && match[3] != null ||
        _twice.hasMatch(value)) {
      _ground = null;
      return true;
    }
    final written = match[1] ?? match[3];
    _ground = written == null ? Colour.clear : Colour.read(written);
    _hasPicture = match[2] != null;
    return true;
  }

  static final _twice = RegExp(
    r'\b(?:scroll|fixed)\b.*\b(?:scroll|fixed)\b|repeat.* [^r].*repeat|^[^ ]* ?/'
    r'|\b(top|left|right|bottom)\b.*\b\1\b|(?:^| )(?!0(?: |$))\d+(?= |$)',
  );
  static const _colour = r'(?:#[0-9a-f]+|[a-z]+|rgba?\([^()]*\))';
  static const _no =
      'none|repeat|repeat-x|repeat-y|no-repeat|scroll|fixed'
      '|local|top|left|right|bottom|center|cover|contain|auto|inherit|initial'
      '|unset|revert';
  static const _place = r'(?:top|left|right|bottom|center|-?[\d.]+(?:px|%)?)';
  static final _shortGround = RegExp(
    '^(?:none|((?!(?:$_no)\\b)$_colour)?'
    r'(?: ?(?:none|(url\([^()]*\)|[a-z-]+gradient\(.*\))))?'
    '(?: ?(?:repeat|repeat-x|repeat-y|no-repeat))?(?: ?(?:scroll|fixed))?'
    '(?: ?(?:top|bottom|center)(?: $_place)?| ?$_place(?: (?:top|bottom|center|-?[\\d.]+(?:px|%)?))?)?'
    '(?: ?/ ?[\\w.%]+(?: [\\w.%]+)?)?'
    '(?: ?(?:repeat|repeat-x|repeat-y|no-repeat))?(?: ?(?:scroll|fixed))?'
    '(?: ((?!(?:$_no)\\b)$_colour))?)\$',
  );

  static const _far = -999;

  bool get _isInlineByName => _inlineNames.contains(_tag);

  Look look() {
    double? of(String name) => _lengthsOf[name];
    final isPart =
        _isInlineByName &&
            _display.isEmpty &&
            !_floats &&
            _position != 'absolute' &&
            _position != 'fixed' ||
        _display == 'inline';
    final isOfTable = const {
      'table', 'tr', 'td', 'th', 'tbody', 'thead', 'tfoot', //
    }.contains(_tag);
    final height = _least(of('height'), of('max-height'));
    final width = _least(of('width'), of('max-width'));
    final isOut = _position == 'absolute' || _position == 'fixed';
    final cuts = (_cuts || _scrolls) && !isPart;

    var isHidden = _isHidden && _display.isEmpty || _display == 'none';
    if (cuts && !isOfTable) {
      if (height != null && height <= 4 && (of('min-height') ?? 0) <= 4) {
        isHidden |= (of('padding-top') ?? 0) + (of('padding-bottom') ?? 0) <= 4;
      }
      if (width != null && width <= 4 && (of('min-width') ?? 0) <= 4) {
        isHidden |= (of('padding-left') ?? 0) + (of('padding-right') ?? 0) <= 4;
      }
    }
    if (isOut && ((of('left') ?? 0) <= _far || (of('top') ?? 0) <= _far)) {
      isHidden = true;
    }
    final indent = of('text-indent') ?? 0;
    if (indent <= _far && !isPart) isHidden = true;
    if (isHidden) return parent.hidden();

    final sides = ['margin', 'padding'].expand(
      (name) => [
        for (final side in ['top', 'right', 'bottom', 'left'])
          of('$name-$side') ?? 0,
      ],
    );
    double back(Iterable<double> lengths) =>
        lengths.fold(0, (sum, by) => by < 0 ? sum - by : sum);
    final shift =
        parent.shift +
        max(
          back([
            of('margin-top') ?? 0,
            of('margin-bottom') ?? 0,
            if (_position == 'relative') ...[
              -(of('top') ?? 0).abs(),
              -(of('bottom') ?? 0).abs(),
            ],
          ]),
          back([
            of('margin-left') ?? 0,
            of('margin-right') ?? 0,
            if (_position == 'relative') ...[
              -(of('left') ?? 0).abs(),
              -(of('right') ?? 0).abs(),
            ],
          ]),
        );
    final hasGround = _hasPicture || _ground != Colour.clear;
    if (_position == 'relative' && hasGround ||
        _unclear.isNotEmpty ||
        isOut ||
        // They paint or move the cells below them.
        _tag.startsWith('col') && (_isUnseen || _lengthsOf['width'] == 0) ||
        shift > 6 ||
        // The ground of a part of a line goes on over the lines around it.
        isPart &&
            (max(of('padding-top') ?? 0, of('padding-bottom') ?? 0) > 14 &&
                    hasGround ||
                _border > 14)) {
      mayCover = true;
    }

    final isClipped = parent.isClipped || cuts && _cuts;
    // Browsers move what is in these by themselves.
    final own = switch (_tag) {
      'ul' || 'ol' || 'blockquote' || 'dd' || 'menu' || 'dir' => 40,
      _ => 0,
    };
    final beside =
        max(of('margin-left') ?? 0, 0) + (of('padding-left') ?? 0) + own;
    final isFull =
        height != null &&
        (hasGround || !isOfTable) &&
        (_needsMore(height) || hasGround && !isOfTable && !_isLine(height));
    // How wide a table gets is not worked out.
    final isWideTable =
        _tag == 'table' && min(parent.room, parent.groundRoom) < viewWidth ||
        _tag == 'tr' && element.children.length > 4 && parent.isClipped;
    final ownWidth = of('width') ?? of('min-width') ?? _width;
    // What does not fit goes on below it, where something else can lie over it.
    final isShort =
        parent.isShort ||
        !isPart &&
            !isOfTable &&
            height != null &&
            height < 120 &&
            !_isLine(height);
    final isNarrow =
        isFull ||
        _isRound ||
        // More than the round ends of a button.
        _radius > 60 && (height ?? 0) > 100 ||
        _line != null && _line! < (_size ?? 16) * .7 ||
        !isPart &&
            (height != null && height < 14 && !isOfTable ||
                width != null && width < 20);
    final isDoubtful =
        parent.isDoubtful ||
        cuts &&
            (height != null ||
                width != null && width < 300 ||
                isOfTable && _cuts ||
                parent.isRow ||
                _display.contains('flex') ||
                _display.contains('grid')) ||
        _isRtl && (width != null && width < 200 || isClipped) ||
        (ownWidth ?? 0) > max(viewWidth * 1.7, 0) ||
        _isUnseen ||
        indent < 0 && -indent > beside + 8 ||
        indent > 300 ||
        // What pushes the words on within a line.
        isPart &&
            (isClipped || parent.groundRoom < viewWidth) &&
            sides.any((length) => length > 16) ||
        indent > 60 && (isClipped || parent.groundRoom < viewWidth) ||
        sides.any((length) => length > 400) ||
        (of('letter-spacing') ?? 0) < -1 ||
        (of('letter-spacing') ?? 0) > 10 ||
        (of('word-spacing') ?? 0).abs() > 10 ||
        isClipped &&
            (_isNoWrap ||
                isWideTable ||
                _isPreformatted ||
                parent.inset + beside > min(parent.room, viewWidth) * .4 ||
                _display.contains('flex') ||
                _display.contains('grid') ||
                (ownWidth ?? 0) > min(parent.room, viewWidth) ||
                sides.any((length) => length > 80) ||
                (_line ?? 0) > 80);

    final behind = parent.grounds.last;
    final ground = _hasPicture || _ground == null
        ? null
        : behind == null && _ground!.alpha < 1
        ? null
        : behind == null
        ? _ground
        : _ground!.over(behind);
    return Look(
      isUnseen: _isUnseen,
      isDoubtful: isDoubtful,
      isNarrow: isNarrow,
      isShort: isShort,
      isClipped: isClipped,
      escapes:
          parent.escapes ||
          _floats ||
          isOut ||
          parent.isInline && !isPart && parent.grounds.length > 1 ||
          parent.isNarrow ||
          (ownWidth ?? 0) > parent.groundRoom * 1.1 ||
          isFull ||
          isWideTable ||
          parent.groundRoom < viewWidth &&
              (_isPreformatted || beside > parent.groundRoom * .3) ||
          _setsNoWrap && !isOfTable,
      ink: _ink,
      fill: _fill,
      link: _tag == 'body' && _link != null ? _link : parent.link,
      // The first one of the two fills the page.
      grounds: !hasGround
          ? parent.grounds
          : _tag == 'html' ||
                _tag == 'body' &&
                    parent.grounds.length == 1 &&
                    identical(parent.grounds.first, Colour.white)
          ? [ground]
          : _with(parent.grounds, ground),
      opacity: parent.opacity * _opacity,
      size: _size,
      isBold: _isBold,
      isItalic: _isItalic,
      isStruck: _isStruck,
      isPreformatted: _isPreformatted,
      isInline: isPart,
      isRow: _display.contains('flex') || _display.contains('grid'),
      isRtl: _isRtl,
      groundRoom: hasGround ? width ?? double.infinity : parent.groundRoom,
      inset: cuts || !isClipped ? 0 : parent.inset + beside,
      room: cuts && width != null ? min(parent.room, width) : parent.room,
      bodyInk: _tag == 'body' ? _ink : parent.bodyInk,
      shift: shift,
      hasOddFont: _hasOddFont,
      lineShare: _lineShare,
      linePoints: _linePoints,
      boxRoom: isPart
          ? parent.boxRoom
          : isOfTable
          ? double.infinity
          : width ?? parent.boxRoom,
      isNoWrap: _isNoWrap,
    );
  }

  /// The last one is the one behind the text; of the others the order does not
  /// matter, and nobody has more than a few.
  static List<Colour?> _with(List<Colour?> all, Colour? one) => [
    for (final other in all.length > 12 ? const <Colour?>[null] : all)
      if (other != one) other,
    one,
  ];

  double? get _width => double.tryParse(element.attributes['width'] ?? '');

  /// Whether it is a line of words such as a button, that fits into [height].
  bool _isLine(double height) =>
      (_size ?? 99) <= height &&
      (_line ?? 0) <= height * 1.2 &&
      (_held?.isLine ?? false);

  /// Whether the words need more lines than fit into [height], by a rough count
  /// that is rather too high.
  bool _needsMore(double height) {
    final (:letters, :breaks, isLine: _) =
        _held ?? (letters: 0, breaks: 0, isLine: true);
    final width = _lengthsOf['width'] ?? viewWidth;
    final lines =
        (letters * (_size ?? 16) * .47 / max(width, 1)).ceil() + breaks;
    final line = max(max((_size ?? 16) * 1.25, _line ?? 0), 18);
    return lines > 1
        ? lines * line > height
        : lines * min(line, 18) > height + 10;
  }

  static double? _least(double? one, double? other) =>
      one == null || other == null ? one ?? other : min(one, other);
}

const _inlineNames = {
  'a', 'abbr', 'acronym', 'b', 'bdi', 'bdo', 'big', 'cite', 'code', 'data', //
  'del', 'dfn', 'em', 'font', 'i', 'ins', 'kbd', 'label', 'mark', 'nobr', 'q',
  's', 'samp', 'small', 'span', 'strike', 'strong', 'sub', 'sup', 'time', 'tt',
  'u', 'var', 'o:p',
};
