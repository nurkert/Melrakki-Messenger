// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import '../touch/app_haptics.dart';
import 'app_bubble.dart' show foundTextStyle, splitAt;
import 'app_bubble_corner.dart';

/// A text with headings, lists, code and tables for an `AppBubble`.
@immutable
final class AppFormatted {
  const AppFormatted({
    required this.blocks,
    required this.onLink,
    required this.onCopy,
    this.placesIn,
  });

  final List<ShownBlock> blocks;
  final ValueChanged<ShownLink> onLink;

  /// Gets the code that somebody wants to have.
  final ValueChanged<String> onCopy;

  /// What a search found in a part of the text, in its order, without overlaps.
  final List<TextRange> Function(String text)? placesIn;
}

/// Draws an [AppFormatted]. Everything has the colour of the bubble, whatever
/// that is, so the writer cannot imitate the app.
class AppFormattedText extends StatelessWidget {
  const AppFormattedText(
    this.formatted, {
    super.key,
    required this.color,
    required this.quiet,
    this.name,
    this.corner,
  });

  final AppFormatted formatted;
  final Color color;
  final Color quiet;

  /// Above the text.
  final Widget? name;

  /// At the end of the last line, or below what has no such line.
  final Widget? corner;

  static const _gap = 7.0;

  /// The ground of code, and the lines: a trace of the letters.
  Color get _trace => color.withValues(alpha: 0.1);
  Color get _line => color.withValues(alpha: 0.25);

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final blocks = formatted.blocks;
    final last = blocks.last;
    final endsInLine =
        corner != null && last is ShownText && !last.isPreformatted;
    final above = endsInLine ? blocks.sublist(0, blocks.length - 1) : blocks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        ?name,
        if (above.isNotEmpty) _column(theme, above, color),
        if (endsInLine) ...[
          if (above.isNotEmpty) SizedBox(height: theme.space(_gap)),
          AppTextWithCorner(text: _words(last, color), corner: corner),
        ] else if (corner != null)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Align(
              alignment: AlignmentDirectional.centerEnd,
              child: corner,
            ),
          ),
      ],
    );
  }

  Widget _column(
    AppThemeData theme,
    List<ShownBlock> blocks,
    Color color, {
    bool isBold = false,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (i, block) in blocks.indexed)
        Padding(
          padding: EdgeInsets.only(
            top: i == 0
                ? 0
                : theme.space(
                    block is ShownText && block.heading > 0
                        ? 2 * _gap
                        // A list within an item belongs to its words.
                        : block is ShownList && blocks.length == 2
                        ? _gap / 2
                        : _gap,
                  ),
          ),
          child: switch (block) {
            ShownText(isPreformatted: true) => _Code(
              block,
              color: color,
              quiet: quiet,
              ground: _trace,
              places: _placesIn(block),
              onCopy: formatted.onCopy,
            ),
            ShownText() => _words(block, color, isBold: isBold),
            ShownList() => _list(theme, block, color),
            ShownQuote(:final children) => DecoratedBox(
              decoration: BoxDecoration(
                border: BorderDirectional(
                  start: BorderSide(color: _line, width: 3),
                ),
              ),
              child: Padding(
                padding: const EdgeInsetsDirectional.only(start: 11),
                child: _column(theme, children, quiet),
              ),
            ),
            ShownTable() => _table(theme, block, color),
            ShownLine() => Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: SizedBox(height: 1, child: ColoredBox(color: _line)),
            ),
            // None can be in a message.
            ShownPicture() => const SizedBox(),
          },
        ),
    ],
  );

  List<TextRange> _placesIn(ShownText text) =>
      formatted.placesIn?.call(text.spans.map((span) => span.text).join()) ??
      const [];

  Widget _words(ShownText text, Color color, {bool isBold = false}) => _Words(
    text,
    color: color,
    ground: _trace,
    isBold: isBold,
    places: _placesIn(text),
    onLink: formatted.onLink,
  );

  Widget _list(AppThemeData theme, ShownList list, Color color) {
    final ShownList(:items, :isOrdered, :start) = list;
    final style = theme.text(AppTextSizes.body, color: quiet);
    return Builder(
      builder: (context) {
        // All words of a list begin below each other.
        final letters = isOrdered ? '${start + items.length - 1}.'.length : 1;
        final width =
            MediaQuery.textScalerOf(context).scale(AppTextSizes.body) *
            math.max(0.62 * letters, 0.7);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (i, item) in items.indexed)
              Padding(
                padding: EdgeInsets.only(top: i == 0 ? 0 : theme.space(4)),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: width,
                      child: Text(
                        isOrdered ? '${start + i}.' : '•',
                        softWrap: false,
                        overflow: TextOverflow.visible,
                        textAlign: TextAlign.end,
                        style: style,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(child: _column(theme, item, color)),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  /// As wide as it needs to be. What does not fit is reached sideways.
  Widget _table(AppThemeData theme, ShownTable table, Color color) {
    final columns = table.rows.fold(0, (most, r) => math.max(most, r.length));
    return Align(
      alignment: AlignmentDirectional.centerStart,
      heightFactor: 1,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.all(
            color: _line,
            borderRadius: theme.radius(AppRadii.xs),
          ),
          children: [
            for (final row in table.rows)
              TableRow(
                children: [
                  for (var i = 0; i < columns; i++)
                    i >= row.length
                        ? const SizedBox()
                        : ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 240),
                            child: Padding(
                              padding: EdgeInsets.symmetric(
                                horizontal: 9,
                                vertical: theme.space(5),
                              ),
                              child: _column(
                                theme,
                                row[i].children,
                                color,
                                isBold: row[i].isHeader,
                              ),
                            ),
                          ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

List<InlineSpan> _marked(
  AppThemeData theme,
  List<TextRange> places,
  String text,
  int start,
  TextStyle style, [
  TapGestureRecognizer? tap,
]) => [
  for (final (from, to, isFound) in splitAt(places, start, start + text.length))
    TextSpan(
      text: text.substring(from - start, to - start),
      style: isFound ? style.merge(foundTextStyle(theme)) : style,
      mouseCursor: tap == null ? null : SystemMouseCursors.click,
      recognizer: tap,
    ),
];

class _Words extends StatefulWidget {
  const _Words(
    this.text, {
    required this.color,
    required this.ground,
    required this.isBold,
    required this.places,
    required this.onLink,
  });

  final ShownText text;
  final Color color;
  final Color ground;
  final bool isBold;
  final List<TextRange> places;
  final ValueChanged<ShownLink> onLink;

  @override
  State<_Words> createState() => _WordsState();
}

class _WordsState extends State<_Words> {
  final _taps = <ShownLink, TapGestureRecognizer>{};

  @override
  void didUpdateWidget(_Words old) {
    super.didUpdateWidget(old);
    if (!identical(old.text, widget.text)) _forget();
  }

  @override
  void dispose() {
    _forget();
    super.dispose();
  }

  void _forget() {
    for (final tap in _taps.values) {
      tap.dispose();
    }
    _taps.clear();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final ShownText(:spans, :heading) = widget.text;
    final parts = <InlineSpan>[];
    var at = 0;
    for (final span in spans) {
      final link = span.link;
      // A name that somebody mentions, or a chat, is no page.
      final isPage = link != null && !_isMatrix(link);
      var style = TextStyle(
        fontWeight: span.isBold || link != null && !isPage
            ? FontWeight.w700
            : null,
        fontStyle: span.isItalic ? FontStyle.italic : null,
        backgroundColor: span.isCode ? widget.ground : null,
        decoration: TextDecoration.combine([
          if (isPage) TextDecoration.underline,
          if (span.isStruck) TextDecoration.lineThrough,
        ]),
      );
      if (span.isCode) {
        // Such letters are wider than others of the same size.
        style = inFixedWidth(style)
            .copyWith(fontSize: heading > 0 ? null : AppTextSizes.small);
      }
      parts.addAll(
        _marked(
          theme,
          widget.places,
          span.text,
          at,
          style,
          link == null ? null : _tapOn(link),
        ),
      );
      at += span.text.length;
    }
    return Text.rich(
      TextSpan(children: parts),
      style: theme.text(
        switch (heading) {
          1 => AppTextSizes.heading,
          2 => AppTextSizes.title,
          _ => AppTextSizes.body,
        },
        weight: heading > 0 || widget.isBold ? FontWeight.w700 : null,
        color: widget.color,
      ),
    );
  }

  TapGestureRecognizer _tapOn(ShownLink link) =>
      (_taps[link] ??= TapGestureRecognizer())
        ..onTap = () => widget.onLink(link);

  static bool _isMatrix(ShownLink link) =>
      link.target.isScheme('matrix') || link.target.host == 'matrix.to';
}

/// Keeps its lines: a long one is reached sideways. The button gives all of it.
class _Code extends StatefulWidget {
  const _Code(
    this.text, {
    required this.color,
    required this.quiet,
    required this.ground,
    required this.places,
    required this.onCopy,
  });

  final ShownText text;
  final Color color;
  final Color quiet;
  final Color ground;
  final List<TextRange> places;
  final ValueChanged<String> onCopy;

  @override
  State<_Code> createState() => _CodeState();
}

class _CodeState extends State<_Code> {
  /// Runs while a sign says that it was copied.
  Timer? _copied;

  @override
  void dispose() {
    _copied?.cancel();
    super.dispose();
  }

  void _copy(String code) {
    AppHaptics.of(context).mark();
    widget.onCopy(code);
    _copied?.cancel();
    setState(
      () => _copied = Timer(
        AppDurations.hint,
        () => setState(() => _copied = null),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final code = widget.text.spans.map((span) => span.text).join();
    return DecoratedBox(
      decoration: BoxDecoration(
        color: widget.ground,
        borderRadius: theme.radius(AppRadii.s),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(11, 9, 11, 9),
              child: Text.rich(
                TextSpan(
                  children: _marked(
                    theme,
                    widget.places,
                    code,
                    0,
                    const TextStyle(),
                  ),
                ),
                softWrap: false,
                // Code is written from left to right in every language.
                textDirection: TextDirection.ltr,
                style: inFixedWidth(
                  theme.text(AppTextSizes.small, color: widget.color),
                ),
              ),
            ),
          ),
          // The menu of the message has a way for the keyboard and for a screen
          // reader.
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _copy(code),
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: AppIcon(
                  _copied != null ? AppIcons.check : AppIcons.copy,
                  size: 16,
                  color: widget.quiet,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
