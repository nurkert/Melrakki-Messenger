// SPDX-License-Identifier: AGPL-3.0-or-later

/// How much is done to find out who sent a mail.
abstract final class SenderLimits {
  /// Bytes of a mail whose signature is checked. Providers take 25 to 150 MB, but
  /// what is larger than this is nearly always a file.
  static const mail = 25 * 1000 * 1000;

  /// The names of keys that are asked for because of one mail. An honest one has
  /// one or two signatures of its own domain.
  static const keys = 3;

  /// For reading and checking, without the network.
  static const time = Duration(seconds: 10);

  /// For one answer of a name server.
  static const answer = Duration(seconds: 10);

  /// Questions at the same time, also those that the system does not let go of.
  static const questions = 4;

  /// Answers that are remembered, and for how long. Many mails of one sender
  /// have the same key.
  static const answers = 200;
  static const remembered = Duration(hours: 1);

  /// A mail that is older when it comes here did not just arrive: this device
  /// sees the folder for the first time. Its key is not asked for by itself, and
  /// many senders have another one by now.
  static const arrival = Duration(days: 7);

  /// How long it is tried again if no name server answers, and how soon first.
  static const again = Duration(hours: 1);
}
