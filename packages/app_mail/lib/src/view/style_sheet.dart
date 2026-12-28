// SPDX-License-Identifier: AGPL-3.0-or-later
/// Reads the part of CSS that mails need, and only if it is written plainly.
/// This is no parser for CSS: whatever is unusual, such as an escape, a rule in a
/// rule or a sign that does not belong there, ends in `isClear: false`. Then the
/// mail gets the note, and nobody has to know what a browser makes of it.
library;

/// `name: value`, both in small letters, with single spaces.
typedef Declaration = ({String name, String value, bool isImportant});

/// [declarations] for everything that [selector] names.
final class StyleRule {
  const StyleRule(this.selector, this.declarations);

  final Selector selector;
  final List<Declaration> declarations;
}

/// How wide the window is thought to be, in points.
const viewWidth = 600.0;

/// CSS and HTML mean only the letters of ASCII. Dart also turns the sign for
/// Kelvin into a "k".
String lower(String text) =>
    text.replaceAllMapped(_capitals, (match) => match[0]!.toLowerCase());
final _capitals = RegExp('[A-Z]+');

/// Spaces as CSS knows them. For Dart the one that does not break is one, too.
String trimSpaces(String text) => text.replaceAll(_outerSpaces, '');
final _outerSpaces = RegExp(r'^[ \t\n]+|[ \t\n]+$');
final _spaces = RegExp(r'[ \t\n]+');

/// The declarations of a `style` attribute or of a rule.
({List<Declaration> found, bool isClear}) readDeclarations(String css) {
  final parts = _split(css);
  final found = <Declaration>[];
  var isClear = parts != null;
  for (final (:head, :body) in parts ?? const <_Part>[]) {
    if (body != null) {
      isClear = false;
      continue;
    }
    if (head.isEmpty) continue;
    final match = _declaration.firstMatch(head);
    if (match == null) {
      // These were never valid, and are written for old programs.
      isClear &= _hack.hasMatch(head);
      continue;
    }
    found.add((
      name: lower(match[1]!),
      value: lower(trimSpaces(match[2]!).replaceAll(_spaces, ' ')),
      isImportant: match[3] != null,
    ));
  }
  return (found: found, isClear: isClear);
}

final _declaration = RegExp(
  r'^(-{0,2}[a-zA-Z_][\w-]*)[ \t\n]*:([^!]*)(![ \t\n]*important)?$',
  caseSensitive: false,
);
final _hack = RegExp(r'^\*[a-z-]+[ \t\n]*:[^!]*$', caseSensitive: false);

/// A style sheet. Rules for a window or a state that is not there are left out.
({List<StyleRule> rules, bool isClear}) readSheet(
  String css, {
  required bool Function(Declaration) isHarmless,
}) {
  final rules = <StyleRule>[];
  var isClear = true;

  void read(String css, {required bool applies}) {
    final parts = _split(css);
    if (parts == null) {
      isClear = false;
      return;
    }
    var isBroken = false;
    for (final (:head, :body) in parts) {
      if (head.startsWith('@')) {
        final name = lower(_atName.stringMatch(head) ?? '');
        if (_silentAt.contains(name)) continue;
        if (name == '@font-face' && body != null) {
          isClear &= _isPlainFont(readDeclarations(body));
          continue;
        }
        if (name == '@media' && body != null) {
          final holds = mediaHolds(head.substring(6));
          if (holds != false) read(body, applies: applies && (holds ?? false));
        } else if (name != '@import' ||
            !isListOfFonts(_imported.firstMatch(head)?.group(1) ?? '')) {
          isClear = false;
        }
        continue;
      }
      if (body == null) {
        // For a browser it belongs to the next rule, which is broken by it.
        if (head.isNotEmpty) isBroken = true;
        continue;
      }
      if (isBroken) {
        isBroken = isClear = false;
        continue;
      }
      final (:found, isClear: isPlain) = readDeclarations(body);
      isClear &= isPlain;
      final selectors = readSelectors(head);
      if (selectors == null || !applies) {
        isClear &= found.every(isHarmless);
      } else {
        for (final selector in selectors) {
          if (selector != null) rules.add(StyleRule(selector, found));
        }
      }
    }
    if (isBroken) isClear = false;
  }

  // Around a whole sheet these change nothing.
  read(css.replaceAll(_wrapping, ''), applies: true);
  return (rules: rules, isClear: isClear);
}

final _wrapping = RegExp(r'^[ \t\r\n]*<!--|-->[ \t\r\n]*$');
final _atName = RegExp('^@[a-zA-Z-]+');

/// They name fonts and paper, or movements that do nothing on their own.
const _silentAt = {
  '@charset', //
  '@keyframes', '@-webkit-keyframes', '@list', '@page',
  '@-ms-viewport', '@viewport',
};

/// A font from the web is never loaded. One of this computer can have letters
/// that nobody sees, so its names have to be the same.
bool _isPlainFont(({List<Declaration> found, bool isClear}) font) {
  String bare(String name) => name.replaceAll(RegExp('[^a-z0-9]'), '');
  final family = font.found.where((one) => one.name == 'font-family');
  if (!font.isClear || family.length != 1) return false;
  final name = bare(family.first.value);
  return font.found.every(
    (one) => switch (one.name) {
      'src' =>
        !one.value.contains('data:') &&
            _localFont
                .allMatches(one.value)
                .every((match) => bare(match[1]!).startsWith(name)) &&
            !_emptyFont.hasMatch(name),
      'font-family' ||
      'font-style' ||
      'font-weight' ||
      'font-display' ||
      'unicode-range' ||
      'font-stretch' ||
      'panose-1' => true,
      final other => other.startsWith('mso-'),
    },
  );
}

final _imported = RegExp(
  '^@import +(?:url\\()? ?["\']?([^"\'()]*)["\']? ?\\)?\$',
);

/// The one service from which half of all newsletters take their fonts. It
/// answers with nothing but `@font-face`.
bool isListOfFonts(String address) =>
    _fontService.hasMatch(address) && !_emptyFont.hasMatch(lower(address));
final _fontService = RegExp(r'^(?:https?:)?//fonts\.googleapis\.com/css2?\?');

final _localFont = RegExp(r'local\(([^)]*)\)?');
final _emptyFont = RegExp('lastresort|blank|redact');

/// Whether a query like `screen and (max-width: 480px)` holds. Null if that is
/// not known.
bool? mediaHolds(String query) {
  bool? result = false;
  for (final part in lower(query).split(',')) {
    final holds = _queryHolds(trimSpaces(part.replaceAll(_spaces, ' ')));
    if (holds == true) return true;
    if (holds == null) result = null;
  }
  return result;
}

bool? _queryHolds(String query) {
  if (query.isEmpty) return true;
  if (!_wellFormed.hasMatch(query)) return null;
  if (query.startsWith('not ')) {
    final holds = _queryHolds(query.substring(4));
    return holds == null ? null : !holds;
  }
  bool? result = true;
  for (final part in query.replaceFirst('only ', '').split(' and ')) {
    final width = _widthQuery.firstMatch(part);
    final bool? holds;
    if (width != null) {
      final points =
          double.parse(width[3]!) * (width[4] == 'px' ? 1 : _letterSize);
      if (width[2] == null) {
        holds = width[1] == 'max' ? viewWidth <= points : viewWidth >= points;
      } else {
        // Between a phone and a large screen nobody knows.
        final isSmall = points < 700;
        holds = !isSmall && points < 3000
            ? null
            : isSmall != (width[1] == 'max');
      }
    } else {
      holds = switch (part) {
        'all' || 'screen' || '(prefers-color-scheme:light)' => true,
        'print' || 'speech' || 'tv' || 'handheld' || 'projection' => false,
        // Written for one program.
        'yahoo' || 'aol' => false,
        '(prefers-color-scheme:dark)' ||
        '(prefers-color-scheme: dark)' => false,
        '(prefers-color-scheme: light)' => true,
        _ => null,
      };
    }
    if (holds == false) return false;
    if (holds == null) result = null;
  }
  return result;
}

/// A type first, and `only` or `not` only in front of one. A browser drops all
/// that is written in another way.
final _wellFormed = RegExp(
  r'^(?:(?:(?:only|not) )?(?!and\b|or\b|not\b|only\b)[a-z]+|\([^()]*\))'
  r'(?: and \([^()]*\))*$',
);

const _letterSize = 16;
final _widthQuery = RegExp(
  r'^\( ?(max|min)-(device-)?width ?: ?(\d{1,5}(?:\.\d+)?)(px|em|rem) ?\)$',
);

typedef _Part = ({String head, String? body});

/// Cuts at every `;` and after every `{…}` that stand in nothing else. Null for
/// anything unusual.
List<_Part>? _split(String css) {
  if (_unusual.hasMatch(css)) return null;
  final text = _withoutComments(css.replaceAll(_lineEnds, '\n'));
  if (text == null) return null;
  final parts = <_Part>[];
  var start = 0;
  String? head;
  var braces = 0;
  final brackets = <String>[];
  for (final match in _signs.allMatches(text)) {
    final sign = match[0]!;
    switch (sign) {
      case '{' when brackets.isEmpty:
        if (braces++ == 0) {
          head = trimSpaces(text.substring(start, match.start));
          start = match.end;
        }
      case '}' when brackets.isEmpty && braces > 0:
        if (--braces == 0) {
          parts.add((head: head!, body: text.substring(start, match.start)));
          start = match.end;
        }
      case ';' when brackets.isEmpty:
        if (braces > 0) continue;
        final end = trimSpaces(text.substring(start, match.start));
        parts.add((head: end, body: null));
        start = match.end;
      case '(' || '[':
        brackets.add(sign);
      case ')' when brackets.lastOrNull == '(':
        brackets.removeLast();
      case ']' when brackets.lastOrNull == '[':
        brackets.removeLast();
      case ';':
        // Within an address.
        break;
      case _ when sign.length > 1:
        // A text in quotes.
        break;
      default:
        return null;
    }
  }
  if (braces > 0 || brackets.isNotEmpty) return null;
  final rest = trimSpaces(text.substring(start));
  if (rest.isNotEmpty) parts.add((head: rest, body: null));
  return parts;
}

/// Escapes, control characters and marks for comments of HTML.
final _unusual = RegExp(r'[\\\u0000-\u0008\u000B\u000E-\u001F]|<!--|-->');
final _lineEnds = RegExp('\r\n?|\f');
final _signs = RegExp('"[^"\n]*"|\'[^\'\n]*\'|[{}();"\'\\[\\]]');

String? _withoutComments(String css) {
  if (!css.contains('/*')) return css;
  final result = StringBuffer();
  var start = 0;
  for (final match in _comments.allMatches(css)) {
    final sign = match[0]!;
    if (sign.length > 1 && !sign.startsWith('/')) continue;
    if (sign.length < 4) return null;
    // Between two letters it would end a word there.
    if (match.start > 0 &&
        match.end < css.length &&
        _inWord.hasMatch(css[match.start - 1]) &&
        _inWord.hasMatch(css[match.end])) {
      return null;
    }
    result
      ..write(css.substring(start, match.start))
      ..write(' ');
    start = match.end;
  }
  result.write(css.substring(start));
  return '$result';
}

final _comments = RegExp(
  '"[^"\n]*"|\'[^\'\n]*\'|/\\*[^]*?\\*/|/\\*|url\\([^)]*/\\*',
  caseSensitive: false,
);
final _inWord = RegExp(r'[^ \t\n{}();:,>]');

/// What stands before `{`: null in the list for one that never holds here, such
/// as `a:hover`; null for all if one of them is not understood, because then a
/// browser may drop the whole rule or not.
List<Selector?>? readSelectors(String head) {
  if (head.contains('|')) return null;
  final all = <Selector?>[];
  for (final text in head.split(',')) {
    final steps = <SelectorStep>[];
    var at = 0;
    final selector = trimSpaces(text);
    var holds = true;
    var combinator = '';
    PseudoElement? element;
    while (at < selector.length) {
      final name = _type.matchAsPrefix(selector, at);
      at = name?.end ?? at;
      final conditions = <Condition>[];
      while (true) {
        final match = _condition.matchAsPrefix(selector, at);
        if (match == null) break;
        if (element != null) return null;
        at = match.end;
        if (match[1] case final id?) {
          conditions.add((kind: ConditionKind.id, name: id, value: null));
        } else if (match[2] case final own?) {
          conditions.add((kind: ConditionKind.ofClass, name: own, value: null));
        } else if (match[3] case final attribute?) {
          conditions.add((
            kind: switch (match[4]) {
              null => ConditionKind.has,
              '=' => ConditionKind.equals,
              '^=' => ConditionKind.starts,
              r'$=' => ConditionKind.ends,
              '*=' => ConditionKind.contains,
              _ => ConditionKind.word,
            },
            name: lower(attribute),
            value: match[5] ?? match[6] ?? match[7],
          ));
        } else {
          final state = lower(match[8]!).replaceAll(' ', '');
          if (_absent.contains(state)) {
            holds = false;
          } else if (_places[state] case final kind?) {
            conditions.add((kind: kind, name: '', value: null));
          } else if (state == ':before' || state == '::before') {
            element = PseudoElement.before;
          } else if (state == ':after' || state == '::after') {
            element = PseudoElement.after;
          } else {
            return null;
          }
        }
      }
      if (name == null && conditions.isEmpty && element == null) return null;
      final type = name == null || name[0] == '*' ? null : lower(name[0]!);
      steps.add(SelectorStep(type, conditions, combinator));
      if (at == selector.length) break;
      final next = _combinator.matchAsPrefix(selector, at);
      if (next == null || next.end == at || next.end == selector.length) {
        return null;
      }
      if (element != null) return null;
      final sign = trimSpaces(next[0]!);
      combinator = sign.isEmpty ? ' ' : sign;
      at = next.end;
    }
    if (steps.isEmpty) return null;
    all.add(holds ? Selector(steps, element) : null);
  }
  return all;
}

final _type = RegExp(r'\*|[a-zA-Z][\w-]*');
final _condition = RegExp(
  r'#([a-zA-Z_][\w-]*)|\.(-?[a-zA-Z_][\w-]*)'
  r'|\[ *([a-zA-Z][\w-]*) *(?:([~^$*]?=) *(?:"([^"]*)"|'
  "'([^']*)'"
  r'|([a-zA-Z_][\w-]*)) *)?\]'
  r'|(::?[a-zA-Z-]+(?:\([a-zA-Z0-9]*\))?)',
);
final _combinator = RegExp(r'[ \t\n]*[>+~]?[ \t\n]*');

/// Nobody points at anything while a mail is looked at.
const _absent = {
  ':hover', ':active', ':focus', ':focus-within', ':focus-visible', //
  ':visited', ':target', '::selection', '::-moz-selection',
};
const _places = {
  ':link': ConditionKind.link,
  ':first-child': ConditionKind.first,
  ':last-child': ConditionKind.last,
  ':nth-child(odd)': ConditionKind.odd,
  ':nth-child(even)': ConditionKind.even,
};

enum PseudoElement { before, after }

enum ConditionKind {
  id,
  ofClass,
  has,
  equals,
  starts,
  ends,
  contains,
  word, //
  link,
  first,
  last,
  odd,
  even,
}

typedef Condition = ({ConditionKind kind, String name, String? value});

/// `td.a[b]`, and how it hangs together with the step before.
final class SelectorStep {
  const SelectorStep(this.type, this.conditions, this.combinator);

  final String? type;
  final List<Condition> conditions;
  final String combinator;
}

final class Selector {
  Selector(this.steps, this.element);

  final List<SelectorStep> steps;
  final PseudoElement? element;

  /// Identifiers, then classes, then names, as one number.
  late final int weight = steps.fold(element == null ? 0 : 1, (sum, step) {
    var own = step.type == null ? 0 : 1;
    for (final condition in step.conditions) {
      own += condition.kind == ConditionKind.id ? 1000000000000 : 1000000;
    }
    return sum + own;
  });
}
