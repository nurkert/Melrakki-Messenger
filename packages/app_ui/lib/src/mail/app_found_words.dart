// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../timeline/app_bubble.dart' show foundTextStyle, splitAt;

/// Marks what a search found in the words of the mail below it.
class AppFoundWords extends InheritedWidget {
  const AppFoundWords({
    super.key,
    required this.query,
    required this.placesIn,
    required super.child,
  });

  /// What was looked for. Another one marks other places.
  final Object? query;

  /// In their order and without overlaps.
  final List<TextRange> Function(String text) placesIn;

  /// The places in [text], none where nobody searches.
  static List<TextRange> of(BuildContext context, String text) =>
      context.dependOnInheritedWidgetOfExactType<AppFoundWords>()?.placesIn(
        text,
      ) ??
      const [];

  /// [text] with what was found in it.
  static TextSpan spanOf(BuildContext context, String text) => TextSpan(
    children: spansOf(AppTheme.of(context), of(context, text), text, 0),
  );

  /// The part [text] of a longer one, in which it begins at [start] and which
  /// has the [places].
  static List<TextSpan> spansOf(
    AppThemeData theme,
    List<TextRange> places,
    String text,
    int start, [
    TextSpan Function(String text, TextStyle? found)? make,
  ]) => [
    for (final (from, to, isFound) in splitAt(
      places,
      start,
      start + text.length,
    ))
      (make ?? (text, style) => TextSpan(text: text, style: style))(
        text.substring(from - start, to - start),
        isFound ? foundTextStyle(theme) : null,
      ),
  ];

  @override
  bool updateShouldNotify(AppFoundWords old) => old.query != query;
}
