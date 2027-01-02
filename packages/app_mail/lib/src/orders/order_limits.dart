// SPDX-License-Identifier: AGPL-3.0-or-later

/// How much is looked at to find out about orders. Whoever sends a mail chooses
/// every number in it.
abstract final class OrderLimits {
  /// Reading the data of one mail. It is a run of its own, so that whatever a
  /// mail holds here, it is shown as before.
  static const time = Duration(seconds: 3);

  /// Letters of the HTML of one part, and of one piece of JSON.
  static const html = 2 * 1000 * 1000;
  static const json = 200 * 1000;
  static const pieces = 20;

  /// Values within each other, and in all.
  static const depth = 16;
  static const nodes = 5000;

  /// Of one mail.
  static const orders = 10;

  /// Kinds of things in one order that are named. Beyond that they are counted.
  static const items = 20;
  static const itemCount = 9999;

  static const number = 40;
  static const name = 200;
  static const address = 2000;

  /// Words of a rule, and letters of each and of a pattern.
  static const words = 10;
  static const word = 40;
  static const pattern = 300;

  /// The newest mails of a conversation, or of a domain, that are looked at.
  static const mails = 2000;

  /// Mails that have to be alike before a rule is proposed.
  static const alike = 3;

  /// Cards that are shown before the user agrees to them.
  static const preview = 3;
}
