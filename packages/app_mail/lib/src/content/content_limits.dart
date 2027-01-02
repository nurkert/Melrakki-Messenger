// SPDX-License-Identifier: AGPL-3.0-or-later

/// How much of a mail is read. A sender chooses every byte of it, so each of
/// these is checked before the memory for more is used. What is beyond them is
/// in the source, which is never cut.
abstract final class ContentLimits {
  /// Of a whole mail. Providers take 25 to 150 MB.
  static const mail = 100 * 1000 * 1000;

  /// Multiparts and mails within each other.
  static const depth = 32;

  /// Also those of mails within the mail: a digest has hundreds.
  static const parts = 2000;

  /// Headers of the mail itself.
  static const headers = 2000;

  /// Bytes of one value. Of a longer one the beginning is read.
  static const field = 64 * 1024;

  /// The same for a list of people.
  static const peopleField = 512 * 1024;

  /// In all fields of one name together.
  static const people = 5000;

  /// Message IDs in `References`: the first one and the last ones are kept.
  static const references = 200;
  static const unsubscribe = 10;

  /// Of one text, in bytes, and of all texts together.
  static const text = 4 * 1000 * 1000;
  static const texts = 8 * 1000 * 1000;

  /// Places that are marked in one text.
  static const marks = 5000;
  static const quoteDepth = 50;

  /// Of an invitation.
  static const invitation = 256 * 1024;

  /// Mails in mails that are opened one after the other.
  static const mails = 5;

  /// After this time the mail is shown as source. It is real time, so a device
  /// that slept meanwhile can pass it: see `SourceReason.tookTooLong`.
  static const time = Duration(seconds: 10);

  /// For the headers of one mail alone. They take some thousandths of a second.
  static const head = Duration(seconds: 2);
}
