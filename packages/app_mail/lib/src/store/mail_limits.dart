// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

/// How much of what comes from a server or a sender is stored. What is only
/// shown is cut. What names something is never cut, because the rest could name
/// something else: it is left out, or refused.
abstract final class MailLimits {
  /// Of the header block of one mail. Of a longer one the beginning is stored,
  /// and the mail is never taken for a copy of another one by it.
  static const head = 256 * 1024;

  /// Of a whole mail, or one part of it. Providers take 25 to 150 MB.
  static const bytes = 100 * 1000 * 1000;

  static const subject = 1000;
  static const preview = 300;

  /// Own words of a mail that can be found. Few people write more, and programs
  /// that do say the same again and again.
  static const words = 10000;
  static const signature = 10000;

  /// 64 letters, @ and a domain of 255 as in RFC 5321. Relays write longer parts
  /// before the @, but hardly ever a longer whole.
  static const address = 320;

  /// A line of a mail has at most 998 characters (RFC 5322).
  static const messageId = 998;
  static const providerId = 255;
  static const folderPath = 1000;
  static const contentType = 127;

  /// People of To and of Cc that are stored to be shown. The header block has
  /// all of them.
  static const people = 100;

  /// To whom one mail can be sent.
  static const recipients = 1000;
  static const parts = 500;

  /// Message IDs of earlier mails that one mail names: the first and the last
  /// ones. Each costs a look and a row.
  static const references = 50;

  /// Addresses of `Reply-To` that are stored.
  static const answersTo = 10;

  /// As many mails with one Message-ID are looked at when it matters which one
  /// was meant. With more of them the ID says nothing.
  static const sameId = 50;

  /// Copies of an own mail that are shown as one.
  static const copies = 10;

  /// Mails of one thread that are shown together, and beside them those of
  /// people who are not a part of it.
  static const thread = 1000;
  static const strangers = 100;

  /// A name that the user gives to a conversation or a lane.
  static const name = 100;
  static const folders = 2000;
  static const accounts = 50;
  static const identities = 100;
  static const trustedServers = 20;

  /// Rows in one page of a list.
  static const page = 200;

  /// How many mails that could be the same one are compared byte by byte, of
  /// those with the same time and once more of the others. A sender can make any
  /// number of them, with header blocks that differ in the last byte only, and
  /// nothing else is stored meanwhile. After that the mail counts as new.
  static const candidates = 10;

  /// UIDs, UIDVALIDITY and UIDNEXT have 32 bits.
  static const uid = 0xFFFFFFFF;

  /// The longest time from the server that is believed, beyond the own clock.
  static const ahead = Duration(days: 1);
}

/// Whatever a caller gives that cannot be right. Never says what it was.
Never refuse([RefusalReason reason = RefusalReason.invalidInput]) =>
    throw AccountException.refused(reason);

final _control = RegExp('[\u0000-\u001F\u007F-\u009F\u2028\u2029]');

/// Half of a pair changes on its way through the database.
final _broken = RegExp(
  '[\\uD800-\\uDBFF](?![\\uDC00-\\uDFFF])|(?<![\\uD800-\\uDBFF])[\\uDC00-\\uDFFF]',
);

/// A text that names something, or null if it cannot: it is empty, too long,
/// or has characters that no name of a server or a mail has.
String? nameOrNull(String? text, int longest) =>
    text == null ||
        text.isEmpty ||
        text.length > longest ||
        _control.hasMatch(text) ||
        _broken.hasMatch(text)
    ? null
    : text;

String nameOrRefuse(String? text, int longest) =>
    nameOrNull(text, longest) ??
    refuse(
      (text?.length ?? 0) > longest
          ? RefusalReason.tooLong
          : RefusalReason.invalidInput,
    );

/// Without letters that nobody sees and that could turn a line around. One that
/// joins two emojis stays.
final _unseen = RegExp(
  '[\u00AD\u180E\u200B\u200E\u200F\u202A-\u202E\u2060-\u206F\uFEFF]',
);
final _gaps = RegExp('[\\s\u0000-\u001F\u007F-\u009F]+');

/// [text] on one line, as `MailWords` stores it.
String searchWords(String text) {
  final line = text
      .replaceAll(_broken, '')
      .replaceAll(_unseen, '')
      .replaceAll(_gaps, ' ')
      .trim();
  // Not in the middle of a pair.
  return line.length <= MailLimits.words
      ? line
      : line.substring(0, MailLimits.words).replaceAll(_broken, '');
}

/// Milliseconds since 1970, within what a [DateTime] and other programs know.
int millisOf(DateTime time) =>
    time.millisecondsSinceEpoch.clamp(0, 253402300799999);

/// The same for a date that somebody claims: one that cannot be is none.
int? claimedMillisOf(DateTime? time) =>
    time != null && millisOf(time) == time.millisecondsSinceEpoch
    ? millisOf(time)
    : null;

DateTime timeOf(int millis) => DateTime.fromMillisecondsSinceEpoch(millis);
