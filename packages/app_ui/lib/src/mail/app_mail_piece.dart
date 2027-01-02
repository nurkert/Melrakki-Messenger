// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:app_core/app_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../input/app_text_menu.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_found_words.dart';
import 'app_mail_pictures.dart';
import 'app_mail_texts.dart';

/// One piece of a mail: a text, a row of a table, a picture or a line. Nothing
/// of it has colours, sizes or a look that the sender chose, so nothing can look
/// like the app itself.
class AppMailPiece extends StatelessWidget {
  const AppMailPiece({
    super.key,
    required this.piece,
    required this.texts,
    required this.pictures,
    required this.onLink,
    this.isTight = false,
  });

  final ShownPiece piece;

  /// Only as wide as its words, for a short text in a bubble.
  final bool isTight;
  final AppMailTexts texts;
  final AppMailPictures pictures;
  final ValueChanged<ShownLink> onLink;

  static const _step = 20.0;

  /// So far may letters reach out of their place. The frame leaves more, so none
  /// can reach what the app says above the mail or beside it.
  static const _reach = 6.0;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final ShownPiece(:block, :indent, :quotes, :marker, :isContinued) = piece;
    if (isTight && block is ShownText) {
      return Padding(
        padding: EdgeInsets.only(
          top: isContinued ? 0 : theme.space(2),
          bottom: theme.space(isContinued ? 0 : 2),
        ),
        child: ClipRect(
          clipper: const _Fence(_reach),
          child: _block(context, block),
        ),
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        // Many levels must leave room for the words.
        final step = indent + quotes == 0
            ? 0.0
            : math.min(_step, box.maxWidth * 0.4 / (indent + quotes));
        Widget content = _block(context, block);
        if (marker != null) {
          content = Stack(
            clipBehavior: Clip.none,
            children: [
              content,
              PositionedDirectional(
                start: -step * indent,
                width: math.max(step * indent - 6, 0),
                top: 0,
                child: _Marker(marker),
              ),
            ],
          );
        }
        content = Padding(
          padding: EdgeInsetsDirectional.only(
            start: step * indent,
            top: isContinued ? 0 : theme.space(5),
            bottom: theme.space(isContinued ? 0 : 5),
          ),
          child: content,
        );
        for (var level = 0; level < quotes; level++) {
          content = DecoratedBox(
            decoration: BoxDecoration(
              border: BorderDirectional(
                start: BorderSide(color: theme.colors.separator, width: 2),
              ),
            ),
            child: Padding(
              padding: EdgeInsetsDirectional.only(start: math.min(step, 12)),
              child: content,
            ),
          );
        }
        return ClipRect(clipper: const _Fence(_reach), child: content);
      },
    );
  }

  Widget _block(BuildContext context, ShownBlock block, {bool isBold = false}) {
    final theme = AppTheme.of(context);
    return switch (block) {
      ShownText() => _MailText(
        block,
        isBold: isBold,
        isQuiet: piece.quotes > 0,
        isTight: isTight,
        texts: texts,
        onLink: onLink,
      ),
      ShownPicture() => Align(
        alignment: AlignmentDirectional.centerStart,
        heightFactor: 1,
        child: AppMailPicture(
          picture: block,
          pictures: pictures,
          texts: texts,
          onLink: block.link == null ? null : () => onLink(block.link!),
        ),
      ),
      ShownLine() => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: SizedBox(
          height: 1,
          width: double.infinity,
          child: ColoredBox(color: theme.colors.separator),
        ),
      ),
      ShownTable() => _row(context, block),
      // They were cut into pieces of their own.
      ShownList() || ShownQuote() => const SizedBox(),
    };
  }

  Widget _row(BuildContext context, ShownTable table) {
    final theme = AppTheme.of(context);
    final row = table.rows.first;
    final columns = table.columns;
    Widget cell(ShownCell cell) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final block in cell.children)
          _block(context, block, isBold: cell.isHeader),
      ],
    );
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: theme.colors.separator)),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: LayoutBuilder(
          builder: (context, box) {
            // On a phone, or with large letters, the cells stand below each
            // other.
            if (box.maxWidth < columns.length * 76 * scale) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final one in row)
                    if (one.children.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 1),
                        child: cell(one),
                      ),
                ],
              );
            }
            var at = 0;
            final shares = [
              for (final one in row)
                () {
                  final end = math.min(at + one.columns, columns.length);
                  var share = 0.0;
                  for (; at < end; at++) {
                    share += columns[at] + 4;
                  }
                  return math.max(share, 1);
                }(),
            ];
            final rest = [for (; at < columns.length; at++) columns[at] + 4]
                .fold(0.0, (a, b) => a + b);
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, one) in row.indexed)
                  Expanded(
                    flex: (shares[index] * 10).round(),
                    child: Padding(
                      padding: const EdgeInsetsDirectional.only(end: 10),
                      child: cell(one),
                    ),
                  ),
                if (rest > 0) Spacer(flex: (rest * 10).round()),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// Cuts off what is further than [reach] from the piece: a tower of signs above
/// a letter, or a letter that is wider than the screen.
class _Fence extends CustomClipper<Rect> {
  const _Fence(this.reach);

  final double reach;

  @override
  Rect getClip(Size size) => (Offset.zero & size).inflate(reach);

  @override
  bool shouldReclip(_Fence old) => old.reach != reach;
}

class _Marker extends StatelessWidget {
  const _Marker(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    maxLines: 1,
    softWrap: false,
    overflow: TextOverflow.visible,
    textAlign: TextAlign.end,
    style: AppTheme.of(context)
        .text(AppTextSizes.body, color: AppTheme.of(context).colors.textMuted),
  );
}

/// The direction of the first letter that has one.
TextDirection? _directionOf(ShownText text) {
  var left = 200;
  for (final span in text.spans) {
    for (final rune in span.text.runes) {
      if (rune >= 0x590 && rune <= 0x8FF ||
          rune >= 0xFB1D && rune <= 0xFDFF ||
          rune >= 0xFE70 && rune <= 0xFEFF ||
          rune >= 0x10800 && rune <= 0x10FFF ||
          rune >= 0x1E800 && rune <= 0x1EFFF) {
        return TextDirection.rtl;
      }
      if (rune >= 0x41 && rune <= 0x5A ||
          rune >= 0x61 && rune <= 0x7A ||
          rune >= 0xC0) {
        return TextDirection.ltr;
      }
      if (--left == 0) return null;
    }
  }
  return null;
}

/// A text with its links. Each can be pressed; with the keyboard, the text takes
/// the focus once and Enter opens its link, or a list of them.
class _MailText extends StatefulWidget {
  const _MailText(
    this.text, {
    required this.isBold,
    required this.isQuiet,
    required this.isTight,
    required this.texts,
    required this.onLink,
  });

  final ShownText text;
  final bool isBold;
  final bool isQuiet;
  final bool isTight;
  final AppMailTexts texts;
  final ValueChanged<ShownLink> onLink;

  @override
  State<_MailText> createState() => _MailTextState();
}

class _MailTextState extends State<_MailText> {
  /// The links in the order of the text, each with its words.
  var _links = <(ShownLink, String)>[];
  var _taps = <TapGestureRecognizer>[];

  @override
  void initState() {
    super.initState();
    _collect();
  }

  @override
  void didUpdateWidget(_MailText old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text) _collect();
  }

  @override
  void dispose() {
    for (final tap in _taps) {
      tap.dispose();
    }
    super.dispose();
  }

  void _collect() {
    for (final tap in _taps) {
      tap.dispose();
    }
    _links = [];
    for (final span in widget.text.spans) {
      final link = span.link;
      if (link == null) continue;
      if (_links.isNotEmpty && identical(_links.last.$1, link)) {
        _links.last = (link, _links.last.$2 + span.text);
      } else {
        _links.add((link, span.text));
      }
    }
    _taps = [
      for (final (link, _) in _links)
        TapGestureRecognizer()..onTap = () => widget.onLink(link),
    ];
  }

  void _openByKey() {
    if (_links.length == 1) return widget.onLink(_links.single.$1);
    final box = context.findRenderObject()! as RenderBox;
    unawaited(
      showAppMenu(
        context,
        position: box.localToGlobal(box.size.topLeft(Offset.zero)),
        closeLabel: widget.texts.close,
        entries: [
          for (final (link, words) in _links.take(12))
            AppMenuEntry(
              _short(words.trim().isEmpty ? link.place : words.trim()),
              () => widget.onLink(link),
            ),
        ],
      ),
    );
  }

  static String _short(String words) {
    final letters = words.replaceAll('\n', ' ').characters;
    return letters.length > 40 ? '${letters.take(40)}…' : '$letters';
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final ShownText(:spans, :heading) = widget.text;
    final style = switch (heading) {
      0 => theme.text(
        AppTextSizes.body,
        weight: widget.isBold ? FontWeight.w600 : null,
        color: widget.isQuiet ? colors.textMuted : null,
      ),
      1 => theme.text(AppTextSizes.heading, weight: FontWeight.w600),
      2 => theme.text(AppTextSizes.title, weight: FontWeight.w600),
      _ => theme.text(AppTextSizes.body, weight: FontWeight.w600),
    };
    final parts = <InlineSpan>[];
    var index = -1;
    ShownLink? last;
    void endLink() {
      final link = last;
      if (link != null && link.doubts.isNotEmpty) {
        parts.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            // A text makes what stands in it larger by itself.
            child: MediaQuery.withNoTextScaling(
              child: _LinkDoubt(link: link, texts: widget.texts),
            ),
          ),
        );
      }
      last = null;
    }

    final places = AppFoundWords.of(
      context,
      spans.length == 1
          ? spans.single.text
          : spans.map((span) => span.text).join(),
    );
    var at = 0;
    for (final span in spans) {
      final link = span.link;
      if (!identical(link, last)) {
        endLink();
        if (link != null) index++;
        last = link;
      }
      var own = TextStyle(
        fontWeight: span.isBold ? FontWeight.w600 : null,
        fontStyle: span.isItalic ? FontStyle.italic : null,
        decoration: switch ((link != null, span.isStruck)) {
          (true, true) => TextDecoration.combine([
            TextDecoration.underline,
            TextDecoration.lineThrough,
          ]),
          (true, false) => TextDecoration.underline,
          (false, true) => TextDecoration.lineThrough,
          (false, false) => null,
        },
        color: link == null ? null : colors.text,
      );
      if (span.isCode) own = inFixedWidth(own);
      parts.addAll(
        AppFoundWords.spansOf(
          theme,
          places,
          span.text,
          at,
          (text, found) => TextSpan(
            text: text,
            style: own.merge(found),
            mouseCursor: link == null ? null : SystemMouseCursors.click,
            recognizer: link == null ? null : _taps[index],
          ),
        ),
      );
      at += span.text.length;
    }
    endLink();
    final direction = _directionOf(widget.text);
    final text = Semantics(
      headingLevel: heading == 0 ? null : heading,
      child: Text.rich(
        TextSpan(children: parts),
        textDirection: direction,
        // Words of another direction still begin at their own side.
        textAlign: TextAlign.start,
        style: style,
        selectionColor: colors.fill,
      ),
    );
    return SizedBox(
      width: widget.isTight ? null : double.infinity,
      child: _links.isEmpty ? text : _Focused(onOpen: _openByKey, child: text),
    );
  }
}

/// Takes the keyboard for the links of a text, without being a button to a
/// screen reader or a mouse: they reach every link by itself.
class _Focused extends StatefulWidget {
  const _Focused({required this.onOpen, required this.child});

  final VoidCallback onOpen;
  final Widget child;

  @override
  State<_Focused> createState() => _FocusedState();
}

class _FocusedState extends State<_Focused> {
  bool _hasRing = false;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return FocusableActionDetector(
      includeFocusSemantics: false,
      onShowFocusHighlight: (has) => setState(() => _hasRing = has),
      onFocusChange: (has) {
        if (!has) return;
        unawaited(
          Scrollable.ensureVisible(
            context,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          ),
        );
      },
      actions: {
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onOpen();
            return null;
          },
        ),
      },
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          borderRadius: theme.radius(AppRadii.xs),
          border: _hasRing
              ? Border.all(
                  color: theme.colors.text,
                  width: 2,
                  strokeAlign: BorderSide.strokeAlignOutside,
                )
              : null,
        ),
        child: widget.child,
      ),
    );
  }
}

/// Says behind a link where it really leads.
class _LinkDoubt extends StatelessWidget {
  const _LinkDoubt({required this.link, required this.texts});

  final ShownLink link;
  final AppMailTexts texts;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final words = link.doubts.contains(LinkDoubt.imitation)
        ? texts.imitates(link.place)
        : texts.leadsTo(link.place);
    return SelectionContainer.disabled(
      child: Padding(
        padding: const EdgeInsetsDirectional.only(start: 6),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: colors.card,
            border: Border.all(color: colors.warning),
            borderRadius: theme.radius(AppRadii.s),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppIcon(
                  AppIcons.warning,
                  size: AppTextSizes.body,
                  color: colors.warning,
                ),
                const SizedBox(width: 5),
                Flexible(
                  child: Text(
                    words,
                    style: theme.text(
                      AppTextSizes.small,
                      weight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
