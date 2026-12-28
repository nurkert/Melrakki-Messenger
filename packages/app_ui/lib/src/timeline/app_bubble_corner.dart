// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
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
    final hasState = time != null || sign != null;
    final state = _WithSign(
      icon: switch (sign) {
        AppBubbleSign.waiting => AppIcons.clock,
        AppBubbleSign.sent => AppIcons.check,
        AppBubbleSign.problem => AppIcons.warning,
        null => null,
      },
      color: color,
      child: Text(time ?? '', style: style),
    );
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
        if (hasState) state,
      ],
    );
  }
}

/// A time with a sign behind it. There is one at every block, so it is a single
/// object and not a row of them.
class _WithSign extends SingleChildRenderObjectWidget {
  const _WithSign({
    required this.icon,
    required this.color,
    required super.child,
  });

  final AppIconData? icon;
  final Color color;

  /// As high as the letters beside it: whoever needs those large needs it too.
  static double _sizeOf(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(AppTextSizes.caption);

  @override
  _RenderWithSign createRenderObject(BuildContext context) => _RenderWithSign(
    icon,
    color,
    _sizeOf(context),
    isRtl: Directionality.of(context) == TextDirection.rtl,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderWithSign renderObject) =>
      renderObject.update(
        icon,
        color,
        _sizeOf(context),
        isRtl: Directionality.of(context) == TextDirection.rtl,
      );
}

class _RenderWithSign extends RenderShiftedBox {
  _RenderWithSign(this._icon, this._color, this._size, {required this._isRtl})
    : super(null);

  AppIconData? _icon;
  Color _color;
  bool _isRtl;

  double _size;

  void update(
    AppIconData? icon,
    Color color,
    double size, {
    required bool isRtl,
  }) {
    if ((icon == null) != (_icon == null) || isRtl != _isRtl || size != _size) {
      markNeedsLayout();
    }
    _size = size;
    _icon = icon;
    _color = color;
    _isRtl = isRtl;
    markNeedsPaint();
  }

  double get _room => _icon == null ? 0 : _size + 3;

  @override
  double computeMinIntrinsicWidth(double height) =>
      super.computeMinIntrinsicWidth(height) + _room;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      super.computeMaxIntrinsicWidth(height) + _room;

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final words = child!.getDryLayout(
      constraints.loosen().deflate(EdgeInsets.only(left: _room)),
    );
    return constraints.constrain(Size(words.width + _room, words.height));
  }

  @override
  void performLayout() {
    final child = this.child!
      ..layout(
        constraints.loosen().deflate(EdgeInsets.only(left: _room)),
        parentUsesSize: true,
      );
    size = constraints.constrain(
      Size(child.size.width + _room, child.size.height),
    );
    (child.parentData! as BoxParentData).offset = Offset(_isRtl ? _room : 0, 0);
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    super.paint(context, offset);
    final icon = _icon;
    if (icon == null) return;
    final place = Offset(
      _isRtl ? 0 : size.width - _size,
      (size.height - _size) / 2,
    );
    paintAppIcon(
      context.canvas,
      icon,
      offset + place & Size.square(_size),
      _color,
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

enum AppCornerSlot { name, text, corner }

/// A [text] with a [corner] at the end of its last line, or on a line of its own
/// if that is full. The text keeps its lines whatever stands in the corner.
class AppTextWithCorner
    extends SlottedMultiChildRenderObjectWidget<AppCornerSlot, RenderBox> {
  const AppTextWithCorner({
    super.key,
    this.name,
    required this.text,
    this.corner,
  });

  /// One line above the text, if there is one.
  final Widget? name;

  /// Holds one paragraph.
  final Widget text;
  final Widget? corner;

  @override
  Iterable<AppCornerSlot> get slots => AppCornerSlot.values;

  @override
  Widget? childForSlot(AppCornerSlot slot) => switch (slot) {
    AppCornerSlot.name => name,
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

  /// No line of a message is lower.
  static const _lowestLine = AppTextSizes.body * 1.2;

  RenderBox get _text => childForSlot(AppCornerSlot.text)!;
  RenderBox? get _corner => childForSlot(AppCornerSlot.corner);
  RenderBox? get _name => childForSlot(AppCornerSlot.name);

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
    // One line, as in most messages, is as wide as all of it.
    if (paragraph.size.height < 2 * _lowestLine * _scale) {
      return (0, paragraph.size.width);
    }
    final length = paragraph.text.toPlainText().length;
    final Size(:width, :height) = paragraph.size;
    int at(double x) =>
        paragraph.getPositionForOffset(Offset(x, height - 1)).offset;
    // One character more, in case the line begins within a word.
    final from = math.max(0, math.min(at(0), at(width)) - 1);
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: from, extentOffset: length),
    );
    final line = paragraph.getFullHeightForCaret(TextPosition(offset: length));
    var (left, right) = (width, 0.0);
    for (final box in boxes) {
      // The middle tells lines apart, as an emoji can be higher than its line.
      if ((box.top + box.bottom) / 2 < height - line) continue;
      left = math.min(left, box.left);
      right = math.max(right, box.right);
    }
    // Nothing: it ends with an empty line.
    return left > right
        ? (_isRtl ? width : 0, _isRtl ? width : 0)
        : (left, right);
  }

  /// How much higher the corner stands than the lower edge of the text, so that
  /// both words stand on one line. The fonts round their heights, so only the
  /// layout knows it.
  double _rise(RenderBox corner) {
    final text = _text.getDistanceToBaseline(TextBaseline.alphabetic);
    final small = corner.getDistanceToBaseline(TextBaseline.alphabetic);
    if (text == null || small == null) return 0;
    final lines = (_text.size.height / (AppTextSizes.body * 1.4 * _scale))
        .round();
    final below = _text.size.height / math.max(1, lines) - text;
    final rise = below - (corner.size.height - small);
    // Letters of another font, or a corner with two lines, say nothing.
    return rise.abs() > 3 * _scale ? 0 : rise;
  }

  @override
  double computeMinIntrinsicWidth(double height) => math.max(
    _text.getMinIntrinsicWidth(height),
    _corner?.getMinIntrinsicWidth(height) ?? 0,
  );

  @override
  double computeMaxIntrinsicWidth(double height) {
    final corner = _corner;
    return math.max(
      _text.getMaxIntrinsicWidth(height) +
          (corner == null ? 0 : gap + corner.getMaxIntrinsicWidth(height)),
      _name?.getMaxIntrinsicWidth(height) ?? 0,
    );
  }

  @override
  double computeMinIntrinsicHeight(double width) =>
      (_name?.getMinIntrinsicHeight(width) ?? 0) +
      _text.getMinIntrinsicHeight(width) +
      (_corner?.getMinIntrinsicHeight(width) ?? 0);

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

  void _put(RenderBox child, double x, double y) =>
      (child.parentData! as BoxParentData).offset = Offset(x, y);

  @override
  void performLayout() {
    final loose = constraints.loosen();
    final name = _name?..layout(loose, parentUsesSize: true);
    final corner = _corner?..layout(loose, parentUsesSize: true);
    _text.layout(loose, parentUsesSize: true);
    final words = _text.size;
    final said = name?.size ?? Size.zero;
    final state = corner?.size ?? Size.zero;
    var least = state.width;
    var fits = true;
    if (corner != null) {
      final (left, right) = _lastLine();
      final whole = (_isRtl ? words.width - left : right) + gap + state.width;
      fits = whole <= constraints.maxWidth;
      if (fits) least = whole;
    }
    size = constraints.constrain(
      Size(
        math.max(math.max(words.width, said.width), least),
        said.height +
            (fits
                ? math.max(words.height, state.height)
                : words.height + state.height),
      ),
    );
    if (name != null) _put(name, _isRtl ? size.width - said.width : 0, 0);
    _put(_text, _isRtl ? size.width - words.width : 0, said.height);
    if (corner != null) {
      _put(
        corner,
        _isRtl ? 0 : size.width - state.width,
        size.height - state.height - (fits ? _rise(corner) : 0),
      );
    }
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
    for (final child in [?_corner, _text]) {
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
