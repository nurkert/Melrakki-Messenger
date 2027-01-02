// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_mail_native/app_mail_native.dart' show MailDomain;

export 'package:app_mail_native/app_mail_native.dart' show MailDomain;

/// Somebody in `From`, `To` and the like. All of it is what the sender claims.
final class MailPerson {
  const MailPerson({
    required this.name,
    required this.address,
    required this.isValid,
    this.domain = const MailDomain(),
  });

  /// Only a label, on one line and without characters that hide something.
  final String name;

  /// As it is written, with the domain in the letters that stand there.
  final String address;

  /// Whether it has the form of an address and a domain that can exist. If not,
  /// nobody can be written to, and nobody is known by it.
  final bool isValid;

  /// Of [address], as networks write it and with its owner.
  final MailDomain domain;

  /// The same for every way to write the domain. Null unless [isValid].
  String? get identity => isValid
      ? '${address.substring(0, address.lastIndexOf('@'))}@${domain.ascii}'
      : null;
}

/// Where a header stands in the bytes of the mail.
final class MailHeader {
  const MailHeader(this.name, this._start, this._valueStart, this._end);

  /// As it is written. Compare it without capitals.
  final String name;
  final int _start;
  final int _valueStart;
  final int _end;

  bool isNamed(String other) => name.toLowerCase() == other.toLowerCase();

  /// The whole header with its line end, byte for byte.
  Uint8List bytesIn(Uint8List raw) => Uint8List.sublistView(raw, _start, _end);

  /// Behind the colon, byte for byte.
  Uint8List valueIn(Uint8List raw) =>
      Uint8List.sublistView(raw, _valueStart, _end);
}

/// The mailing list a mail says it came through (RFC 2919).
final class MailList {
  const MailList(this.id, this.name, {this.post, this.isForMany = false});

  /// In small letters.
  final String id;
  final String name;

  /// Where one writes to everybody on it (RFC 2369), if it says so.
  final MailPerson? post;

  /// Whether people write to each other there. Newsletters have an ID too, but
  /// nobody can write to them: then it is only a letter from its sender.
  final bool isForMany;
}

/// How to leave a list (RFC 2369). Nothing of it is ever asked by itself.
final class Unsubscribe {
  const Unsubscribe({
    this.web = const [],
    this.mail = const [],
    this.isOneClick = false,
  });

  /// Only with https.
  final List<Uri> web;

  /// Addresses with `mailto:`.
  final List<Uri> mail;

  /// The sender says that one request to the first of [web] is enough
  /// (RFC 8058). It counts only if a signature covers both headers.
  final bool isOneClick;
}

/// What the headers of a mail say.
final class MailHead {
  const MailHead({
    required this.headers,
    required this.headerCount,
    required this.from,
    required this.sender,
    required this.author,
    required this.sentBy,
    required this.replyTo,
    required this.to,
    required this.cc,
    required this.bcc,
    required this.peopleCount,
    required this.subject,
    required this.date,
    required this.messageId,
    required this.inReplyTo,
    required this.references,
    required this.list,
    required this.unsubscribe,
    required this.isMachineMade,
    required this.warnings,
  });

  /// In their order, the topmost first. At most `ContentLimits.headers`.
  final List<MailHeader> headers;
  final int headerCount;

  /// Everybody in every `From`.
  final List<MailPerson> from;

  /// Who wrote it, as far as that is clear: null unless there is exactly one
  /// `From` with exactly one valid address, written in a way that every program
  /// reads the same.
  final MailPerson? sender;

  /// Whose mail it is: [sender], or the only address in a `From` that is not
  /// written as it should be, such as `Hut (North): News <news@example.org>`.
  /// Only for putting the mail where it belongs. Programs may read it in another
  /// way, so nothing confirms such a mail. Null if there is more than one
  /// address to choose from, or none.
  final MailPerson? author;

  /// `Sender`: who sent it for somebody else.
  final List<MailPerson> sentBy;
  final List<MailPerson> replyTo;
  final List<MailPerson> to;
  final List<MailPerson> cc;
  final List<MailPerson> bcc;

  /// Of `To` and `Cc`, also those beyond the limit.
  final int peopleCount;

  /// On one line, empty without one.
  final String subject;
  final DateTime? date;

  /// Without brackets, as all message IDs here.
  final String? messageId;
  final List<String> inReplyTo;

  /// From the first mail of the thread to the last one.
  final List<String> references;
  final MailList? list;
  final Unsubscribe? unsubscribe;

  /// It says that a program has sent it to many, or by itself, or has headers
  /// that only such programs write. Not of an answer
  /// that comes by itself while somebody is away: that is from a person.
  final bool isMachineMade;
  final Set<MailWarning> warnings;
}

/// What is odd about a mail. Each is a hint and no proof: some honest programs
/// write such mails, and a forged one can be without any.
enum MailWarning {
  /// No `From`, or nobody in it.
  noFrom,

  /// More than one `From`. Programs differ in which one they show.
  severalFrom,

  /// More than one address in `From`.
  severalAuthors,

  /// A `From` that programs read differently, or that has no valid address.
  brokenFrom,

  /// The name in `From` holds an address, and not the one behind it.
  addressInName,

  /// Characters in a name of `From` or in the subject that turn the direction,
  /// or that nobody can see.
  hiddenCharacters,

  /// Another header twice that may be there once, such as `Subject`.
  repeatedHeader,

  /// More headers or people than were read.
  moreInHead,

  /// Two types, encodings or dispositions for one part. Programs differ in
  /// which one they follow.
  repeatedType,

  /// The parts do not end, or begin, where they should, or lines between the
  /// headers belong to none.
  brokenBorders,

  /// Text before or after all parts, which most programs do not show.
  textOutsideParts,

  /// An alternative from which programs choose differently.
  differentTexts,

  /// NUL, which some programs take for the end.
  nul,

  /// A single CR anywhere, or a single LF among whole line ends.
  mixedLineEnds,

  /// Base64 or quoted-printable with mistakes, or an encoding nobody knows.
  badEncoding,

  /// Letters that do not exist in the character set, or a set nobody knows.
  badLetters,

  /// The mail says that its text is on another server, or in other mails.
  textElsewhere,

  /// A longer text than is read.
  textCut,
}

/// What reading the headers of a mail has come to. With `isLate` there was no
/// answer. That says little about the mail: the time is real time, and the
/// device can have slept.
typedef HeadInTime = ({MailHead? head, bool isLate});
