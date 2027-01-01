// SPDX-License-Identifier: AGPL-3.0-or-later

/// Half of a pair. A text with one cannot be drawn.
final _broken = RegExp(
  '[\\uD800-\\uDBFF](?![\\uDC00-\\uDFFF])|(?<![\\uD800-\\uDBFF])[\\uDC00-\\uDFFF]',
);

/// Control characters and line breaks.
final _breaks = RegExp('[\\u0000-\\u001F\\u007F-\\u009F\\u2028\\u2029\\s]+');

/// Marks that turn the direction of the text around them, and characters that
/// take no room. The two joiners stay: emoji and some scripts need them.
final _hidden = RegExp(
  '[\\u00AD\\u061C\\u180E\\u200B\\u200E\\u200F\\u202A-\\u202E'
  '\\u2060-\\u206F\\uFEFF\\uFFF9-\\uFFFB]',
);

/// Invisible copies of the ASCII characters. Only a few flags are made of them.
final _tags = RegExp(
  r'(\u{1F3F4}[\u{E0030}-\u{E0039}\u{E0061}-\u{E007A}]{4,6}\u{E007F})'
  r'|[\u{E0000}-\u{E007F}]',
  unicode: true,
);

/// Characters that show nothing, some of which count as letters. The first
/// range has the choice between two forms of a letter, as in Japanese names.
final _blank = RegExp(
  r'[\u{E0000}-\u{E0FFF}\u{1D173}-\u{1D17A}\s\u00AD\u034F\u061C\u115F\u1160'
  r'\u17B4\u17B5\u180B-\u180F\u200B-\u200F\u202A-\u202E\u2060-\u206F\u2800'
  r'\u3164\uFE00-\uFE0F\uFEFF\uFFA0\uFFF0-\uFFFB]',
  unicode: true,
);

/// A name that somebody else chose, on one line and without characters that
/// hide something. Empty if nothing of it could be seen. No honest name is
/// longer than [longest]; an ID can be.
String cleanName(String name, {int longest = 100}) {
  // Cut before the search as well; a server may send very long ones.
  final short = name.length > 1000 ? name.substring(0, 1000) : name;
  final line = short
      .replaceAll(_broken, '')
      .replaceAll(_hidden, '')
      .replaceAllMapped(_tags, (match) => match[1] ?? '')
      .replaceAll(_breaks, ' ')
      .trim();
  if (line.replaceAll(_blank, '').isEmpty) return '';
  return line.runes.length <= longest
      ? line
      : '${String.fromCharCodes(line.runes.take(longest)).trimRight()}…';
}

final _notInFileNames = RegExp('[<>:"|?*]');

/// Blank characters that take room, with every other blank one after them.
final _gap = RegExp(
  '[\\s\\u115F\\u1160\\u2800\\u3164\\uFFA0](?:${_blank.pattern})*',
  unicode: true,
);

/// Emoji need two that take no room in a row, and no script more.
final _hiddenRun = RegExp(
  '(?:(?![\\u{E0000}-\\u{E007F}])${_blank.pattern}){3,}',
  unicode: true,
);
final _gapBeforeExtension = RegExp(r' (?=\.[^. ]+$)');

/// A file name that somebody else chose, as [cleanName] and without a path.
/// What is too long is cut in the middle, and no gap stands before the
/// extension, so that it stays visible.
String cleanFileName(String name) {
  // Cut before the search as well, at the front: the end says what it is.
  final end = name.length > 1000 ? name.substring(name.length - 1000) : name;
  final last = end.substring(end.lastIndexOf(RegExp(r'[/\\]')) + 1);
  final clean = cleanName(last.replaceAll(_notInFileNames, '_'), longest: 1000)
      .replaceAll(_gap, ' ')
      .replaceAll(_hiddenRun, '')
      .replaceFirst(_gapBeforeExtension, '')
      .replaceFirst(RegExp(r'^[. ]+'), '')
      .replaceFirst(RegExp(r'[. ]+$'), '');
  final runes = clean.runes.toList();
  if (runes.length <= 100) return clean;
  return '${String.fromCharCodes(runes.take(79))}…'
      '${String.fromCharCodes(runes.skip(runes.length - 20))}';
}

/// Equal for names that nobody could tell apart by invisible characters,
/// spaces or capitals. Letters that only look alike are not found.
String comparableName(String name) =>
    cleanName(name).replaceAll(_blank, '').toLowerCase();

/// The form of a Matrix ID, also with the wide and small copies of its signs.
/// A time such as @12:30 is none: a server has a letter, a dot or brackets.
final _idLike = RegExp(
  r'[@\uFF20\uFE6B]\S*[:\uFF1A\uFE55\uFE13\uA789\u2236\u02D0]'
  r'\S*(?:\p{L}|\[|\.\p{N})',
  unicode: true,
);

/// What may follow an ID without being a part of it.
const _afterId = r'(?![\p{L}\p{N}.:_=/+-])';

/// Whether [name] looks like the Matrix ID of a person. An honest one is at
/// most the own ID, [userId]; everybody else shows the address of somebody
/// they are not.
bool posesAsId(String name, {String? userId}) {
  final clean = cleanName(name, longest: 1000);
  if (userId == null || userId.isEmpty) return _idLike.hasMatch(clean);
  final own = RegExp(RegExp.escape(userId) + _afterId, unicode: true);
  return _idLike.hasMatch(clean.replaceAll(own, ''));
}

final _blankNoSpace = RegExp('(?! )(?:${_blank.pattern})', unicode: true);

/// What a person sees of [name]: without the characters that show nothing, also
/// those that count as letters. Only to look at what a name says; to show it,
/// [cleanName] leaves in what emoji and some scripts need.
String visibleName(String name) =>
    cleanName(name).replaceAll(_gap, ' ').replaceAll(_blankNoSpace, '').trim();

/// Our own sign for what tells two people apart, see [PersonMark], with what
/// looks like it, before the end of a name.
final _markSign = RegExp(
  '[·•‧∙⋅・･᛫●\\u0387\\u1427\\u2981\\u2E31\\u2E33\\uA78F\\u318D\\u119E\\u26AB'
  '\\u2B24]\\s*(?=(?:(?!\\s)(?:[\\p{L}\\p{N}\\p{M}]|${_blank.pattern})){4,}\$)',
  unicode: true,
);

/// [name] as it may stand for [userId]: see [cleanName], and empty if it poses
/// as the ID of somebody else. Nobody can end their name in our own sign.
String cleanPersonName(String name, String? userId) =>
    posesAsId(name, userId: userId)
    ? ''
    : cleanName(name).replaceFirst(_markSign, '-');

/// No letters but those that look like a dash, a dot or a stroke.
final _numberLike = RegExp(
  r'^(?:[^\p{L}]|[\p{Lm}\u119E\u1427\u318D\uA78F])+$',
  unicode: true,
);
final _digit = RegExp(r'[\p{N}∙•·*]', unicode: true);

/// Whether [name] could be read as a telephone number, also one with a part
/// left out. As a name it is a claim that nobody has checked.
bool isNumberLike(String name) {
  final seen = visibleName(name);
  return _numberLike.hasMatch(seen) && _digit.allMatches(seen).length >= 6;
}

final _quotes = RegExp('["“”„‟«»‹›‘’‚‛]');

/// A telephone number that somebody is only called. In quotation marks it is
/// what was said; without them stands only a number that is known to be theirs.
String statedNumber(String name) =>
    '“${visibleName(name).replaceAll(_quotes, '').trim()}”';

/// Whether [name] was made by [statedNumber].
bool isStatedNumber(String name) => name.startsWith('“') && isNumberLike(name);

String _firstPartOf(String userId) {
  final end = userId.indexOf(':');
  return userId.substring(
    userId.startsWith('@') ? 1 : 0,
    end < 0 ? userId.length : end,
  );
}

final _notInTail = RegExp('[^a-zA-Z0-9]+');
final _anyDigit = RegExp('[0-9]');
final _onlyDigits = RegExp(r'^[0-9]{5,}$');

/// Whether the first part of [userId] was chosen by a person and says something
/// to others, such as `mira` in `@mira:example.org`. A program makes others: a
/// number, or many characters without a sense.
bool isReadableId(String userId) {
  final name = _firstPartOf(userId);
  return name.isNotEmpty &&
      // Long ones are names with a point between them, or made by a program.
      (name.length <= 24 || name.length <= 40 && !_anyDigit.hasMatch(name)) &&
      !name.contains('=') &&
      !name.split(_notInTail).any(_onlyDigits.hasMatch);
}

/// The name that somebody has given themselves or was given, on one line. Without
/// one the first part of their ID if a person can read it, and otherwise
/// nothing: see [PersonMark]. Many servers call new people by that part, which
/// is no name then. One that could be read as a telephone number is only
/// stated, see [statedNumber].
String nameFrom(Object? chosen, String userId) {
  final name = chosen is String ? cleanName(chosen) : '';
  final first = cleanName(_firstPartOf(userId));
  if (name.isNotEmpty && name != first && name != userId) {
    return isNumberLike(name) ? statedNumber(name) : name;
  }
  return isReadableId(userId) ? first : '';
}

/// What stands for somebody without a name, and beside a name that others have
/// too, in place of an ID that says nothing to a person.
final class PersonMark {
  const PersonMark(this.tail, {this.service});

  /// Null for somebody whose ID can be read: then that stands there.
  static PersonMark? of(String userId) =>
      isReadableId(userId) ? null : PersonMark(PersonTails.shortOf(userId));

  /// The end of the ID, see [PersonTails].
  final String tail;

  /// What people call the service that this person is at. Only for those whom a
  /// bridge that the user has confirmed has made.
  final String? service;

  @override
  bool operator ==(Object other) =>
      other is PersonMark && other.tail == tail && other.service == service;

  @override
  int get hashCode => Object.hash(tail, service);
}

/// The ends of IDs, as long as it takes to tell some people apart.
final class PersonTails {
  PersonTails(Iterable<String> userIds) {
    for (final id in userIds) {
      (_byEnd[shortOf(id)] ??= {}).add(_coreOf(id));
    }
  }

  final _byEnd = <String, Set<String>>{};

  static String _coreOf(String userId) =>
      _firstPartOf(userId).replaceAll(_notInTail, '');

  static String _end(String core, int length) =>
      core.length <= length ? core : core.substring(core.length - length);

  static String shortOf(String userId) => _end(_coreOf(userId), 4);

  String of(String userId) {
    final core = _coreOf(userId);
    final others = {...?_byEnd[_end(core, 4)]}..remove(core);
    var length = 4;
    while (length < core.length &&
        others.any((other) => _end(other, length) == _end(core, length))) {
      length += 2;
    }
    return _end(core, length);
  }
}

/// How much [name] looks like what the user would call somebody: the lower the
/// more. Services name people differently. One takes the name from the address
/// book of the user, another what somebody has made up for their own page, and a
/// number or a handle is hardly a name at all.
///
/// It says nothing about who that is.
int nameRank(String name) {
  final clean = name.trim();
  if (!_letter.hasMatch(clean)) return 5;
  // "lena.b_92" and "@lena"
  if (!clean.contains(' ') && _handle.hasMatch(clean)) return 4;
  final words = _word.allMatches(clean).map((word) => word[0]!).toList();
  final isOrnate = _ornament.hasMatch(clean);
  // Scripts without small and capital letters say nothing by them, and write a
  // whole name in one word.
  final hasCase = clean.toLowerCase() != clean.toUpperCase();
  final isWhole =
      !hasCase || words.where((word) => word.length > 1).length >= 2;
  final isHandle =
      hasCase &&
      words.length == 1 &&
      // "lenab" and "LB"
      (clean == clean.toLowerCase() || words.single.length <= 2);
  return switch ((isWhole, isOrnate)) {
    (true, false) => 0,
    (false, false) when !isHandle => 1,
    (_, true) when !isHandle => 2,
    _ => 3,
  };
}

final _word = RegExp(r'\p{L}[\p{L}\p{M}\u2019\x27-]*', unicode: true);
final _letter = RegExp(r'\p{L}', unicode: true);
final _handle = RegExp(r'^@|[_\d]|\p{L}\.\p{L}', unicode: true);

/// Pictures, and the letters that are drawn as ornaments.
final _ornament = RegExp(
  r'[\p{So}\u{1D400}-\u{1D7FF}\u{1F000}-\u{1FAFF}\u{2600}-\u{27BF}]',
  unicode: true,
);
