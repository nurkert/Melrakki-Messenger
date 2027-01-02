// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import '../content/head_reader.dart' show personOf;
import '../store/mail_limits.dart';

/// A mail that is about to be written. Who gets a blind copy is
/// not in it, and has no place here: see `SendWork.recipients`.
final class MailDraft {
  const MailDraft({
    required this.from,
    required this.to,
    this.cc = const [],
    required this.subject,
    required this.text,
    required this.written,
    this.answersTo,
    this.references = const [],
    this.files = const [],
  });

  final MailContact from;
  final List<MailContact> to;
  final List<MailContact> cc;
  final String subject;
  final String text;
  final DateTime written;

  /// The Message-ID of the mail that this answers, without brackets, and those
  /// before it.
  final String? answersTo;
  final List<String> references;
  final List<MailFileToSend> files;
}

/// The address of [contact] as networks write it, or null if no mail can go
/// there: a part before the @ with other letters than ASCII needs servers that
/// take them, which nobody can know beforehand.
String? addressOnWire(String address) {
  final person = personOf('', address);
  final identity = person.identity;
  if (identity == null || identity.length > MailLimits.address) return null;
  final at = identity.lastIndexOf('@');
  return _local.hasMatch(identity.substring(0, at)) ? identity : null;
}

final _local = RegExp(
  r"^[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+(\.[A-Za-z0-9!#$%&'*+/=?^_`{|}~-]+)*$",
);

/// A Message-ID that nobody has used yet, without brackets. It says nothing
/// about the device or the time.
String newMessageId(String address, {Random? random}) {
  final chance = random ?? Random.secure();
  final name = [
    for (var i = 0; i < 16; i++)
      chance.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ].join();
  return '$name@${address.substring(address.lastIndexOf('@') + 1)}';
}

/// Writes [draft] as the bytes of a mail (RFC 5322, 2045 and 2047). They are
/// ASCII, no line has more than 998 characters, and every line ends with CRLF,
/// so no server has a reason to change them on the way. Fails with
/// [MailFailure.invalidAddress] for somebody to whom no mail can go.
///
/// [html] is the text once more with its format, see `formattedMail`.
Uint8List writeMail(
  MailDraft draft, {
  required String messageId,
  String? html,
}) {
  final head = StringBuffer();
  void header(String name, String value) => head.write('$name: $value\r\n');
  header('Date', _dateOf(draft.written));
  header('From', _person(draft.from));
  header('To', draft.to.map(_person).join(',\r\n '));
  if (draft.cc.isNotEmpty) {
    header('Cc', draft.cc.map(_person).join(',\r\n '));
  }
  header('Subject', _words(draft.subject, _isPlainText));
  header('Message-ID', '<$messageId>');
  // What others wrote there could hold anything.
  bool isId(String id) => _id.hasMatch(id);
  if (draft.answersTo case final id? when isId(id)) {
    header('In-Reply-To', '<$id>');
  }
  final references = draft.references.where(isId).toList();
  if (references.isNotEmpty) {
    header('References', references.map((id) => '<$id>').join('\r\n '));
  }
  header('MIME-Version', '1.0');
  // An equals sign followed by an underscore is in no text in quoted-printable
  // and in no base64, so no part can hold it.
  final border = '=_${messageId.substring(0, messageId.lastIndexOf('@'))}';
  final plain = _textPart('plain', draft.text);
  // The last one is the best, for whoever can show it.
  final text = html == null
      ? plain
      : 'Content-Type: multipart/alternative; boundary="$border.a"\r\n\r\n'
            '--$border.a\r\n$plain\r\n--$border.a\r\n'
            '${_textPart('html', html)}\r\n--$border.a--\r\n';
  if (draft.files.isEmpty) return ascii.encode('$head$text');
  header('Content-Type', 'multipart/mixed; boundary="$border"');
  head.write('\r\n--$border\r\n$text');
  for (final file in draft.files) {
    head.write('\r\n--$border\r\n${_fileHead(file)}\r\n');
    final body = base64.encode(file.bytes);
    for (var at = 0; at < body.length; at += 76) {
      head.write('${body.substring(at, min(at + 76, body.length))}\r\n');
    }
  }
  head.write('\r\n--$border--\r\n');
  return ascii.encode('$head');
}

String _textPart(String kind, String text) =>
    'Content-Type: text/$kind; charset=utf-8\r\n'
    'Content-Transfer-Encoding: quoted-printable\r\n\r\n'
    '${quotedPrintable(text)}';

final _type = RegExp(r'^[a-z0-9][a-z0-9+.-]{0,60}/[a-z0-9][a-z0-9+.-]{0,60}$');

/// A name that is not plain stands there as RFC 2231 has it, in pieces that keep
/// the lines short.
String _fileHead(MailFileToSend file) {
  final small = file.type.toLowerCase();
  // These may not be in base64.
  final isPlain =
      _type.hasMatch(small) &&
      !small.startsWith('multipart/') &&
      !small.startsWith('message/');
  final clean = cleanFileName(file.name);
  final name = clean.isEmpty ? 'file' : clean;
  final simple = name.replaceAll(RegExp(r'[^A-Za-z0-9 ._()+-]'), '_');
  final coded = [
    for (final byte in utf8.encode(name))
      _plainInName(byte)
          ? String.fromCharCode(byte)
          : '%${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}',
  ];
  final lines = <String>[];
  if (simple != name || simple.length > 60) {
    for (var at = 0; at < coded.length; at += 20) {
      final piece = coded.sublist(at, min(at + 20, coded.length)).join();
      lines.add('filename*${at ~/ 20}*=${at == 0 ? "utf-8''" : ''}$piece');
    }
  } else {
    lines.add('filename="$name"');
  }
  return 'Content-Type: ${isPlain ? small : 'application/octet-stream'}\r\n'
      'Content-Transfer-Encoding: base64\r\n'
      'Content-Disposition: attachment;\r\n ${lines.join(';\r\n ')}\r\n';
}

bool _plainInName(int byte) =>
    byte >= 0x30 && byte <= 0x39 ||
    byte >= 0x41 && byte <= 0x5A ||
    byte >= 0x61 && byte <= 0x7A ||
    byte == 0x2D ||
    byte == 0x2E ||
    byte == 0x5F;

/// The header block of what [writeMail] has written, with its empty line.
Uint8List headBlockOf(Uint8List mail) {
  final end = ascii.decode(mail).indexOf('\r\n\r\n') + 4;
  return Uint8List.sublistView(mail, 0, end);
}

final _id = RegExp(r'^[!-;=?-~]{1,900}$');

const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _two(int number) => '$number'.padLeft(2, '0');

/// In UTC: where the writer is, is nobody's business.
String _dateOf(DateTime time) {
  final t = time.toUtc();
  return '${_days[t.weekday - 1]}, ${_two(t.day)} ${_months[t.month - 1]} '
      '${t.year} ${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)} +0000';
}

String _person(MailContact contact) {
  final address = addressOnWire(contact.address);
  if (address == null) throw const MailException(MailFailure.invalidAddress);
  final name = cleanName(contact.name, longest: 200);
  return name.isEmpty ? '<$address>' : '${_words(name, _isAtoms)} <$address>';
}

/// Words that need no quotes in a name.
final _isAtoms = RegExp(r"^[A-Za-z0-9!#$%&'*+/=^_`{|}~ -]{1,60}$");
final _isPlainText = RegExp(r'^[ -~]{0,60}$');
final _rest = RegExp(r'^ | $|  |=\?');

/// As it is if [isPlain] and short, otherwise in encoded words, each of which
/// holds whole characters and stands on a line of its own.
String _words(String text, RegExp isPlain) {
  final clean = cleanName(text, longest: MailLimits.subject);
  if (isPlain.hasMatch(clean) && !_rest.hasMatch(clean)) return clean;
  final words = <String>[];
  var held = <int>[];
  void close() {
    if (held.isNotEmpty) words.add('=?utf-8?B?${base64.encode(held)}?=');
    held = [];
  }

  for (final rune in clean.runes) {
    final bytes = utf8.encode(String.fromCharCode(rune));
    // With its frame a word has at most 75 characters.
    if (held.length + bytes.length > 45) close();
    held.addAll(bytes);
  }
  close();
  return words.join('\r\n ');
}

/// [text] as UTF-8 in quoted-printable (RFC 2045, section 6.7).
String quotedPrintable(String text) {
  final result = StringBuffer();
  final lines = text.replaceAll(RegExp(r'\r\n?'), '\n').split('\n');
  for (final (index, line) in lines.indexed) {
    // A text that ends with a line end needs none more.
    if (index == lines.length - 1 && line.isEmpty && index > 0) break;
    final bytes = utf8.encode(line);
    var length = 0;
    for (final (i, byte) in bytes.indexed) {
      final isLast = i == bytes.length - 1;
      final isPlain =
          byte > 32 && byte < 127 && byte != 0x3D ||
          (byte == 32 || byte == 9) && !isLast;
      // Some programs change a line that begins with "From ", and a dot alone
      // has a meaning for servers.
      final isOdd =
          length == 0 &&
          (byte == 0x2E || byte == 0x46 && _beginsFrom(bytes, i));
      final sign = isPlain && !isOdd
          ? String.fromCharCode(byte)
          : '=${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}';
      // Room for the sign that says that the line goes on.
      if (length + sign.length > 75) {
        result.write('=\r\n');
        length = 0;
      }
      result.write(sign);
      length += sign.length;
    }
    result.write('\r\n');
  }
  return result.toString();
}

bool _beginsFrom(List<int> bytes, int at) =>
    at + 5 <= bytes.length &&
    ascii.decode(bytes.sublist(at, at + 5), allowInvalid: true) == 'From ';

/// What programs know as the beginning of a signature (RFC 3676, section 4.3).
String _below(String signature) => '\n\n-- \n$signature';

/// The line above a mail that is passed on. Whatever stands from there on has
/// somebody else written. That it is there says so for certain, and that it is
/// not says nothing: the user can change it.
final _passesOn = RegExp(r'^-{10} .+ -{10}$', multiLine: true);

/// [text] up to such a line, and the rest. For mails that were begun before both
/// were kept apart.
(String own, String passedOn) partPassedOn(String text) =>
    switch (_passesOn.firstMatch(text)?.start) {
      null => (text, ''),
      final at => (text.substring(0, at), text.substring(at)),
    };

/// [text] with [signature] below it, if there is one, and below that [passedOn],
/// which somebody else has written.
String withSignature(String text, String signature, {String passedOn = ''}) {
  final own = signature.isEmpty
      ? text
      : '${text.trimRight()}${_below(signature)}';
  return passedOn.trim().isEmpty
      ? own
      : own.trim().isEmpty
      ? passedOn
      : '${own.trimRight()}\n\n$passedOn';
}

/// What was given to [withSignature] as its text. One that is not [signature]
/// stays: it may be words of the user.
String withoutSignature(String text, String signature) {
  final end = _below(signature);
  return signature.isEmpty || !text.endsWith(end)
      ? text
      : text.substring(0, text.length - end.length);
}

/// What was given to [withSignature] as its text and as what it passes on.
/// Where nobody can tell them apart all of it counts as from somebody else: no
/// sign is read in that.
(String text, String passedOn) partsAround(String mail, String signature) {
  // The mail ends with a line end of its own.
  final all = mail.trimRight();
  if (signature.isNotEmpty) {
    final between = '${_below(signature)}\n\n';
    // Without words above it the lines before it can be gone.
    final text = '\n\n${all.trimLeft()}';
    final at = text.indexOf(between);
    if (at >= 0) {
      return (
        text.substring(0, at).trim(),
        text.substring(at + between.length),
      );
    }
  }
  final (own, passedOn) = partPassedOn(all);
  return passedOn.isEmpty ? ('', all) : (own.trim(), passedOn);
}

/// `Re: ` in front of [subject], unless one is there, in any of the ways that
/// are common.
String answerSubject(String subject) =>
    _isAnswer.hasMatch(subject) ? subject : 'Re: $subject';

final _isAnswer = RegExp(
  r'^(re|aw|antw|sv|vs|ref|rif|res|odp)(\[\d+\])?:',
  caseSensitive: false,
);

/// `Fwd: ` in front of [subject], unless one is there.
String forwardSubject(String subject) =>
    _isForward.hasMatch(subject) ? subject : 'Fwd: $subject'.trimRight();

final _isForward = RegExp(
  r'^(fwd?|wg|tr|rv|enc|doorst)(\[\d+\])?:',
  caseSensitive: false,
);

/// How much of a mail is quoted in an answer.
const _longestQuote = 50000;

/// [text] with what it answers below it, in no language: who wrote it and when,
/// and the words behind `>`.
String withQuote(
  String text, {
  required String author,
  required DateTime written,
  required String quote,
}) {
  final words = quote.trim();
  if (words.isEmpty) return text;
  final cut = words.length > _longestQuote
      ? '${words.substring(0, _longestQuote)} ...'
      : words;
  final t = written.toUtc();
  final day = '${t.year}-${_two(t.month)}-${_two(t.day)}';
  final who = cleanName(author, longest: 200);
  return [
    text.trimRight(),
    '',
    '$who, $day ${_two(t.hour)}:${_two(t.minute)} UTC:',
    for (final line in cut.split('\n'))
      line.startsWith('>') ? '>$line' : '> $line'.trimRight(),
  ].join('\n');
}

final _quoteBegin = RegExp(r'\n\n[^\n]*, \d{4}-\d\d-\d\d \d\d:\d\d UTC:\n>');

/// What was given to [withQuote] as its text.
String withoutQuote(String text) {
  final plain = text.replaceAll('\r\n', '\n');
  for (final found in _quoteBegin.allMatches(plain).toList().reversed) {
    final rest = plain.substring(found.end - 1).trimRight().split('\n');
    if (rest.every((line) => line.startsWith('>'))) {
      return plain.substring(0, found.start);
    }
  }
  return plain.trimRight();
}
