// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icons.g.dart';
import '../layers/app_overlap.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// How far an own message is. All signs are equally wide, so nothing moves when
/// one takes the place of another.
enum AppBubbleSign { waiting, sent, problem }

/// Time and state of a message, in the lower corner of its bubble.
@immutable
final class AppBubbleCorner {
  const AppBubbleCorner({this.mark, this.onMark, this.time, this.sign});

  /// Said about the words, such as "edited", and what a press on it opens.
  final String? mark;
  final VoidCallback? onMark;

  /// Or what takes its place, such as how far a picture is.
  final String? time;
  final AppBubbleSign? sign;

  bool get isEmpty => mark == null && time == null && sign == null;
}

/// An [AppBubbleCorner] as it looks in the [color] of its bubble.
class AppCornerText extends StatelessWidget {
  const AppCornerText(this.corner, {super.key, required this.color});

  final AppBubbleCorner corner;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final AppBubbleCorner(:mark, :onMark, :time, :sign) = corner;
    final style = theme
        .text(AppTextSizes.caption, color: color)
        .copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    final now = [
      if (time != null) Flexible(child: Text(time, style: style)),
      if (sign != null)
        Padding(
          padding: EdgeInsetsDirectional.only(start: time == null ? 0 : 3),
          child: AppIcon(
            switch (sign) {
              AppBubbleSign.waiting => AppIcons.clock,
              AppBubbleSign.sent => AppIcons.check,
              AppBubbleSign.problem => AppIcons.warning,
            },
            size: AppTextSizes.caption,
            color: color,
          ),
        ),
    ];
    final state = Row(mainAxisSize: MainAxisSize.min, children: now);
    if (mark == null) return state;
    final said = Text(mark, style: style);
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 6,
      children: [
        if (onMark == null)
          said
        else
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onMark,
              child: said,
            ),
          ),
        if (now.isNotEmpty) state,
      ],
    );
  }
}

/// Hands the corner of a bubble to what stands in it, which knows where its last
/// line has room. See [AppCornerSpot].
class AppCornerScope extends InheritedWidget {
  const AppCornerScope({super.key, required this.corner, required super.child});

  final Widget? corner;

  @override
  bool updateShouldNotify(AppCornerScope old) => old.corner != corner;
}

/// Puts the corner of the bubble around it at the end of [child].
class AppCornerSpot extends StatelessWidget {
  const AppCornerSpot({
    super.key,
    this.isFree = false,
    this.least = 0,
    this.rise = 0,
    required this.child,
  });

  /// Whether the end of the last line of [child] is free if it is at least
  /// [least] wide, at the usual size of the text.
  final bool isFree;
  final double least;

  /// How much below its last line is empty, such as in a button for a finger.
  final double rise;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final corner = context
        .dependOnInheritedWidgetOfExactType<AppCornerScope>()
        ?.corner;
    if (corner == null) return child;
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return LayoutBuilder(
      builder: (context, box) => isFree && box.maxWidth >= least * scale
          ? Stack(
              children: [
                child,
                PositionedDirectional(end: 0, bottom: 0, child: corner),
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                child,
                AppOverlap(
                  above: rise,
                  child: Align(
                    alignment: AlignmentDirectional.centerEnd,
                    child: corner,
                  ),
                ),
              ],
            ),
    );
  }
}

enum AppCornerSlot { text, corner }

/// A [text] with a [corner] at the end of its last line, or on a line of its own
/// if that is full. The text keeps its lines whatever stands in the corner.
class AppTextWithCorner
    extends SlottedMultiChildRenderObjectWidget<AppCornerSlot, RenderBox> {
  const AppTextWithCorner({
    super.key,
    required this.text,
    required this.corner,
  });

  /// Holds one paragraph.
  final Widget text;
  final Widget corner;

  @override
  Iterable<AppCornerSlot> get slots => AppCornerSlot.values;

  @override
  Widget childForSlot(AppCornerSlot slot) => switch (slot) {
    AppCornerSlot.text => text,
    AppCornerSlot.corner => corner,
  };

  @override
  RenderTextWithCorner createRenderObject(BuildContext context) =>
      RenderTextWithCorner(
        isRtl: Directionality.of(context) == TextDirection.rtl,
        scale: MediaQuery.textScalerOf(context).scale(1),
      );

  @override
  void updateRenderObject(
    BuildContext context,
    RenderTextWithCorner renderObject,
  ) => renderObject
    ..isRtl = Directionality.of(context) == TextDirection.rtl
    ..scale = MediaQuery.textScalerOf(context).scale(1);
}

class RenderTextWithCorner extends RenderBox
    with SlottedContainerRenderObjectMixin<AppCornerSlot, RenderBox> {
  RenderTextWithCorner({required this._isRtl, required this._scale});

  bool _isRtl;
  set isRtl(bool value) {
    if (_isRtl == value) return;
    _isRtl = value;
    markNeedsLayout();
  }

  double _scale;
  set scale(double value) {
    if (_scale == value) return;
    _scale = value;
    markNeedsLayout();
  }

  /// Between the last word and the corner.
  static const gap = 10.0;

  /// How much higher the small text stands to share the line of the large one.
  static const _raise = 1.0;

  RenderBox get _text => childForSlot(AppCornerSlot.text)!;
  RenderBox get _corner => childForSlot(AppCornerSlot.corner)!;

  static RenderParagraph? _paragraphIn(RenderObject box) {
    if (box is RenderParagraph) return box;
    RenderParagraph? found;
    box.visitChildren((child) => found ??= _paragraphIn(child));
    return found;
  }

  /// From where to where the last line reaches, in either direction of writing.
  (double, double) _lastLine() {
    final paragraph = _paragraphIn(_text);
    if (paragraph == null) return (0, _text.size.width);
    final length = paragraph.text.toPlainText().length;
    final Size(:width, :height) = paragraph.size;
    int at(double x) =>
        paragraph.getPositionForOffset(Offset(x, height - 1)).offset;
    // One character more, in case the line begins within a word.
    final from = math.max(0, math.min(at(0), at(width)) - 1);
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: from, extentOffset: length),
    );
    var (left, right) = (width, 0.0);
    for (final box in boxes) {
      // The middle tells lines apart, as an emoji can be higher than its line.
      if ((box.top + box.bottom) / 2 < height - _lineOf(paragraph)) continue;
      left = math.min(left, box.left);
      right = math.max(right, box.right);
    }
    // Nothing: it ends with an empty line.
    return left > right
        ? (_isRtl ? width : 0, _isRtl ? width : 0)
        : (left, right);
  }

  double _lineOf(RenderParagraph paragraph) => paragraph.getFullHeightForCaret(
    TextPosition(offset: paragraph.text.toPlainText().length),
  );

  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    _text.getMinIntrinsicWidth(height),
    _corner.getMinIntrinsicWidth(height),
  );

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _text.getMaxIntrinsicWidth(height) +
      gap +
      _corner.getMaxIntrinsicWidth(height);

  @override
  double computeMinIntrinsicHeight(double width) =>
      _text.getMinIntrinsicHeight(width) + _corner.getMinIntrinsicHeight(width);

  @override
  double computeMaxIntrinsicHeight(double width) =>
      computeMinIntrinsicHeight(width);

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) {
    final distance = _text.getDistanceToActualBaseline(baseline);
    return distance == null
        ? null
        : distance + (_text.parentData! as BoxParentData).offset.dy;
  }

  @override
  void performLayout() {
    final loose = constraints.loosen();
    _text.layout(loose, parentUsesSize: true);
    _corner.layout(loose, parentUsesSize: true);
    final (words, corner) = (_text.size, _corner.size);
    final (left, right) = _lastLine();
    final used = _isRtl ? words.width - left : right;
    final least = used + gap + corner.width;
    final fits = least <= constraints.maxWidth;
    size = constraints.constrain(
      Size(
        math.max(words.width, fits ? least : corner.width),
        fits
            ? math.max(words.height, corner.height)
            : words.height + corner.height,
      ),
    );
    (_text.parentData! as BoxParentData).offset = Offset(
      _isRtl ? size.width - words.width : 0,
      0,
    );
    (_corner.parentData! as BoxParentData).offset = Offset(
      _isRtl ? 0 : size.width - corner.width,
      size.height - corner.height - (fits ? _raise * _scale : 0),
    );
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in children) {
      context.paintChild(
        child,
        offset + (child.parentData! as BoxParentData).offset,
      );
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in [_corner, _text]) {
      final isHit = result.addWithPaintOffset(
        offset: (child.parentData! as BoxParentData).offset,
        position: position,
        hitTest: (result, at) => child.hitTest(result, position: at),
      );
      if (isHit) return true;
    }
    return false;
  }
}
