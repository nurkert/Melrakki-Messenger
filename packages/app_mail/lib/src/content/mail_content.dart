// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'mail_head.dart';

/// What came of reading a mail: its content, or that only its source can be
/// shown. It never fails.
sealed class ReadMail {
  const ReadMail(this.warnings);

  /// Null only if not even the headers could be read.
  MailHead? get head;

  /// Of the headers and of everything else.
  final Set<MailWarning> warnings;
}

enum SourceReason {
  /// Larger than what is read at all, or with more parts, or deeper.
  tooMuch,

  /// It says that it has parts, but none can be found, or nothing in it could
  /// be decoded.
  broken,

  /// Worth another try: a phone may have slept meanwhile.
  tookTooLong,

  /// A fault of ours.
  failed,
}

/// A mail that is shown as `MailSource`.
final class SourceOnly extends ReadMail {
  const SourceOnly(
    this.reason, {
    this.head,
    Set<MailWarning> warnings = const {},
  }) : super(warnings);

  final SourceReason reason;

  @override
  final MailHead? head;
}

final class MailContent extends ReadMail {
  const MailContent({
    required this.head,
    required this.body,
    required this.plain,
    required this.files,
    required this.invitations,
    required this.seal,
    required Set<MailWarning> warnings,
  }) : super(warnings);

  @override
  final MailHead head;

  /// What is shown, in its order. Empty if the sender wrote nothing, or if
  /// [seal] says that it cannot be opened.
  final List<BodyPart> body;

  /// The same as plain text, as the sender wrote it: for a preview, the search
  /// and an answer. Null if there is only HTML.
  final String? plain;

  /// Every part that is not text of [body], so that nothing goes unseen.
  final List<MailFile> files;
  final List<MailInvitation> invitations;
  final MailSeal? seal;

  /// The picture that HTML names with `cid:`. The first one counts.
  MailFile? pictureOf(String contentId) {
    for (final file in files) {
      if (file.kind == FileKind.picture && file.contentId == contentId) {
        return file;
      }
    }
    return null;
  }
}

sealed class BodyPart {
  const BodyPart();
}

/// HTML as the sender wrote it. Nothing in it is safe yet.
final class HtmlPart extends BodyPart {
  const HtmlPart(this.html, {this.isCut = false});

  final String html;
  final bool isCut;
}

final class TextPart extends BodyPart {
  const TextPart(this.text, {this.marks = const [], this.isCut = false});

  /// With `\n` at the end of each line, and without control characters.
  final String text;

  /// Quotes and the signature, in their order. They are still in [text].
  final List<TextMark> marks;
  final bool isCut;
}

/// A picture between texts.
final class PicturePart extends BodyPart {
  const PicturePart(this.file);

  final MailFile file;
}

enum TextMarkKind {
  /// Lines with `>`.
  quote,

  /// Everything from a line of dashes and a few headers on: the mail that is
  /// answered or passed on, as some programs put it below.
  original,

  /// From `-- ` on.
  signature,
}

/// Whole lines of a text, from [start] to before [end].
final class TextMark {
  const TextMark(this.kind, this.start, this.end, {this.depth = 1});

  final TextMarkKind kind;
  final int start;
  final int end;

  /// Of a quote within a quote.
  final int depth;

  @override
  bool operator ==(Object other) =>
      other is TextMark &&
      other.kind == kind &&
      other.start == start &&
      other.end == end &&
      other.depth == depth;

  @override
  int get hashCode => Object.hash(kind, start, end, depth);

  @override
  String toString() => '${kind.name} $start-$end, $depth';
}

enum FileKind {
  file,

  /// By its type, and never SVG. Its bytes are not looked at yet.
  picture,

  /// Can be opened with `openMail`.
  mail,
  invitation,

  /// `winmail.dat`: attachments that only Outlook packs like this.
  outlook,

  /// Belongs to [MailContent.seal].
  signature,

  /// The mail itself, encrypted or packed into its signature. With PGP these are
  /// two: which version it is, and the encrypted mail.
  sealed,
}

/// Where a file is shown.
enum FilePlace {
  /// In the list of attachments.
  attached,

  /// In the HTML, which names it.
  inText,

  /// Between texts, as a [PicturePart].
  betweenTexts,

  /// Nowhere: it belongs to [MailContent.seal].
  ofSeal,
}

/// Any part that is not shown as text. Its bytes are read with `readFile`.
final class MailFile {
  const MailFile({
    required this.path,
    required this.kind,
    required this.place,
    required this.type,
    required this.name,
    required this.hasOddName,
    required this.contentId,
    required this.start,
    required this.end,
    required this.encoding,
  });

  /// The place in the mail, as IMAP counts: `2.1`.
  final String path;
  final FileKind kind;
  final FilePlace place;

  /// What the sender claims, in small letters.
  final String type;

  /// Safe to show and to save under. Empty if there is none.
  final String name;

  /// The sender's name was made to be read as another one: a path, characters
  /// that hide something, or an ending behind another one.
  final bool hasOddName;
  final String? contentId;

  /// Its bytes in the mail, still encoded.
  final int start;
  final int end;

  /// 0 as it is, 1 quoted-printable, 2 base64.
  final int encoding;

  /// In the mail. Without its encoding it is smaller.
  int get size => end - start;

  /// About how many bytes `readFile` gives.
  int get decodedSize => encoding == 2 ? size * 3 ~/ 4 : size;
}

/// An event somebody invites to (RFC 6047), not interpreted: [data] is what a
/// reader for calendars needs.
final class MailInvitation {
  const MailInvitation({
    required this.method,
    required this.data,
    required this.file,
  });

  /// `REQUEST`, `REPLY`, `CANCEL` and the like. Null without one.
  final String? method;
  final String data;
  final MailFile file;
}

/// S/MIME, and mails encrypted with PGP/MIME. Nothing of it is checked or opened.
/// A mail signed with PGP is read like any other, with its signature as a file.
enum MailSeal {
  /// S/MIME. The text can be read. Whether the signature is good, nobody has looked.
  signed,

  /// Signed, with the text packed into the signature: it cannot be shown.
  signedInside,
  encrypted,
}

/// A mail within a mail, with the bytes its files are read from.
typedef OpenedMail = ({Uint8List raw, ReadMail mail});
