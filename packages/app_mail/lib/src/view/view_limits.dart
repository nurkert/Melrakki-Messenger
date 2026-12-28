// SPDX-License-Identifier: AGPL-3.0-or-later

/// HTML with more in it than is read.
final class TooMuchHtml implements Exception {
  const TooMuchHtml();
}

/// How much of a mail is turned into something to look at. Beyond that its plain
/// text or its source is shown.
abstract final class ViewLimits {
  /// Elements and texts within each other, and in all. A megabyte of the
  /// shortest elements has about 300,000.
  static const depth = 250;
  static const nodes = 400000;

  /// Letters of the HTML of one part. Pictures can stand in it.
  static const html = 4 * 1000 * 1000;

  /// Of the pictures that stand in the HTML itself, in bytes.
  static const pictures = 4 * 1000 * 1000;

  /// Letters of one piece, and what one row of a table may hold.
  static const piece = 1200;
  static const cells = 12;

  /// Lines and changes of the look in one piece.
  static const lines = 40;
  static const spans = 100;

  /// Pieces of a mail. A hundred thousand lines are more than anybody reads.
  static const pieces = 100000;

  /// Letters of the text for the list of mails that a mail may hide without more
  /// words. Programs show about a hundred.
  static const preview = 300;

  /// Domains of the user that links are compared with.
  static const domains = 500;

  /// Comparisons of selectors with elements. A second of a fast computer; the
  /// largest newsletters need a tenth of it.
  static const steps = 20 * 1000 * 1000;

  /// Reading the mail and working out what is seen, together.
  static const time = Duration(seconds: 10);
}
