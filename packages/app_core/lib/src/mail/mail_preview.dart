// SPDX-License-Identifier: AGPL-3.0-or-later
import '../chat/names.dart';

/// The first words of a mail that say something, for one line below its
/// subject. [words] are the first ones that its sender wrote.
///
/// Newsletters begin with what nobody wants to read: a link to their website,
/// the subject once more, their own name and a greeting. That is left out, and
/// also addresses of websites and lines of signs. What is left is never changed,
/// only where it begins. If too little is left, the words stay as they are:
/// better too many than none.
///
/// It says nothing about whether a mail is honest.
String mailPreviewOf(String words, {String subject = '', String sender = ''}) {
  final plain = _plain(words);
  if (plain.isEmpty) return '';
  var left = plain;
  // Each step can bring up what another one takes away.
  for (var round = 0; round < 6; round++) {
    final before = left;
    left = _without(left, subject);
    left = _without(left, sender, needsEnd: true);
    left = _trimmed(left.replaceFirst(_notices, ''));
    left = _trimmed(left.replaceFirst(_greeting, ''));
    if (left == before) break;
  }
  // The head of a letter: signs and names without a sentence, then the greeting.
  final late = _greetingInside.firstMatch(left);
  if (late != null && !_sentenceEnd.hasMatch(left.substring(0, late.start))) {
    final rest = _trimmed(left.substring(late.end));
    if (_saysMuch(rest)) left = rest;
  }
  return _saysMuch(left) || left.isNotEmpty && left.length == plain.length
      ? left
      : plain;
}

/// So much is looked at.
const _most = 1200;

String _plain(String words) {
  final short = words.length > _most ? words.substring(0, _most) : words;
  return _trimmed(
    cleanName(short, longest: _most)
        .replaceAll(_fillers, '')
        .replaceAll(_pictures, ' ')
        .replaceAll(_links, ' ')
        .replaceAll(_signs, ' ')
        .replaceAll(_emptyBrackets, ' ')
        .replaceAll(_gaps, ' '),
  );
}

String _trimmed(String text) => text.replaceFirst(_start, '').trim();

/// Enough for a line to be worth reading.
bool _saysMuch(String text) => _letters.allMatches(text).length >= 8;

/// [text] without [part] at its beginning, however it is written there.
String _without(String text, String part, {bool needsEnd = false}) {
  final wanted = _letters.allMatches(part.toLowerCase()).map((m) => m[0]);
  if (wanted.isEmpty) return text;
  var end = 0;
  final letters = _letters.allMatches(text).iterator;
  for (final one in wanted) {
    if (!letters.moveNext() || letters.current[0]!.toLowerCase() != one) {
      return text;
    }
    end = letters.current.end;
  }
  // "Apple" is no beginning of "Apples", and "Lena" none of "Lena writes": a
  // name can be a part of the sentence.
  final rest = text.substring(end);
  if (rest.startsWith(_letters)) return text;
  if (needsEnd && !rest.startsWith(_partEnd)) return text;
  return _trimmed(rest);
}

final _letters = RegExp(r'[\p{L}\p{N}]', unicode: true);
final _gaps = RegExp(r'\s+');

/// What newsletters put there so that programs show nothing else.
final _fillers = RegExp(
  '[\\u00AD\\u034F\\u061C\\u115F\\u1160\\u17B4\\u17B5\\u180E\\u2000-\\u200F'
  '\\u2028-\\u202F\\u205F-\\u206F\\u2800\\u3164\\uFEFF\\uFFA0]+(?=\\s|\$|'
  '[\\u00AD\\u034F\\u061C\\u115F\\u1160\\u17B4\\u17B5\\u180E\\u2000-\\u200F'
  '\\u2028-\\u202F\\u205F-\\u206F\\u2800\\u3164\\uFEFF\\uFFA0])',
);
final _pictures = RegExp(
  r'\[(?:image|img|cid|bild|logo)\b[^\]]{0,200}\]',
  caseSensitive: false,
);
final _links = RegExp(r'[<(\[]?\b(?:https?://|www\.)\S+', caseSensitive: false);

/// Lines of signs, as plain text has them for a rule.
final _signs = RegExp(r'([-=_*~#+|•·.–—])(?:\s?\1){2,}');
final _emptyBrackets = RegExp(r'[<(\[]\s*[>)\]]');
final _start = RegExp(r'^[\s|•·:;,.!?\-–—>*_#/\\]+');
final _partEnd = RegExp(r'\s*(?:$|[|•·:\-–—]|\p{Lu}|\p{N})', unicode: true);
final _sentenceEnd = RegExp(r'[.!?](?:\s|$)');

/// "View in browser" and the like, at the beginning.
final _notices = RegExp(
  '^(?:${[
    // "If this mail is not shown well, click here."
    '(?:if|wenn|falls|sollten?|wird|werden|(?:having )?(?:trouble|problems?)|'
        'probleme|can\'t|cannot|can’t)\\b(?=[^.?!|]{0,80}$_mail)[^.?!|]{0,80}?'
        '(?:view|read|see|display|show|dargestellt|angezeigt|anzeigen|lesen|'
        'darstellung|anzeige)\\w*[^.?!|]{0,80}[.?!|]?',
    '(?:please |bitte )?(?:click|klicken? sie|klicke?|tap)'
        '(?: bitte)? (?:here|hier)\\b[^.?!|]{0,40}[.!|]?',
    // "View this email in your browser"
    '(?:view|read|open|see)(?: this| the| our| it)?(?: $_mail)?(?: version)? '
        '(?:in|with)(?: a| your| the)?(?: web)? ?browser',
    '(?:view|read|see)(?: this| the| our| it)?(?: $_mail)?(?: version)? online',
    '(?:diese[nrs]? |die |den )?(?:$_mail )?(?:im (?:web-?)?browser|online|als '
        'webseite) (?:ansehen|anzeigen|anschauen|öffnen|lesen)',
    '(?:zur |view |see |show )?(?:web|online)[- ]?(?:version|ansicht|view)\\b',
    // French, Spanish, Dutch and Italian.
    '(?:voir|afficher|lire)\\b[^.?!|]{0,40}\\b(?:navigateur|en ligne)',
    'ver\\b[^.?!|]{0,40}\\bnavegador',
    '(?:bekijk|lees)\\b[^.?!|]{0,40}\\b(?:browser|online)',
    '(?:visualizza|leggi)\\b[^.?!|]{0,40}\\b(?:browser|online)',
    'skip to (?:main )?content',
    'zum inhalt springen',
    '(?:this is an automat|dies ist eine automat)[^.!|]{0,120}[.!|]',
  ].join('|')})\\s*',
  caseSensitive: false,
);

const _mail = '(?:e-?mails?|mails?|newsletters?|messages?|nachricht(?:en)?)';

const _greetings =
    r'(?:hallo|hi|hey|hello|dear|liebe[rs]?|moin|servus|guten (?:tag|morgen|abend)|'
    r'good (?:morning|afternoon|evening)|sehr geehrte[rs]?|bonjour|hola|ciao|beste|'
    r'grüezi|welcome|willkommen)';

/// A greeting with a name, up to its comma.
final _greeting = RegExp(
  '^$_greetings\\b[^,!.?:|]{0,60}[,!:]\\s*',
  caseSensitive: false,
);
final _greetingInside = RegExp(
  '(?<=\\s)$_greetings\\b[^,!.?:|]{0,60}[,!]\\s*',
  caseSensitive: false,
);
