// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:re2/re2.dart';

import 'data_reader.dart' show orderNumberOf;
import 'order_limits.dart';

/// A pattern that the user has typed in for the subjects of one domain. It runs
/// on RE2: a subject that somebody has made for it costs no more than any other.
final class OrderPattern {
  OrderPattern._(this._pattern);

  /// Null if [source] is none, is too large, or takes no number out of a text.
  static OrderPattern? of(String source) {
    if (source.isEmpty || source.length > OrderLimits.pattern) return null;
    final Re2 pattern;
    try {
      pattern = Re2(source, maxBytes: 96 * 1024);
    } on FormatException {
      return null;
      // What Dart throws if the library is not there, or for half a letter.
      // ignore: avoid_catching_errors
    } on ArgumentError {
      return null;
    }
    if (pattern.groupCount < 1) {
      pattern.dispose();
      return null;
    }
    return OrderPattern._(pattern);
  }

  final Re2 _pattern;

  String? numberIn(String subject) =>
      orderNumberOf(_pattern.firstMatch(subject)?.group(1));

  void dispose() => _pattern.dispose();
}
