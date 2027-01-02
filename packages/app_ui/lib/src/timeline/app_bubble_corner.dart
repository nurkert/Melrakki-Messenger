// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../icons/app_icon.dart';
import '../icons/icon_data.dart';
import '../icons/icons.g.dart';
import '../layers/app_overlap.dart';
import '../people/app_readers.dart';
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// How far an own message is. All signs are equally wide, so nothing moves when
/// one takes the place of another.
enum AppBubbleSign { waiting, sent, problem }

/// Time and state of a message, in the lower corner of its bubble.
@immutable
final class AppBubbleCorner {
  const AppBubbleCorner({
    this.mark,
    this.onMark,
    this.time,
    this.sign,
    this.readHere,
    this.places = 0,
    this.keepsPlaces = false,
  });

  /// Said about the words, such as "edited", and what a press on it opens.
  final String? mark;
  final VoidCallback? onMark;

  /// Or what takes its place, such as how far a picture is.
  final String? time;
  final AppBubbleSign? sign;

  /// In the place of [sign], except of one that waits or warns.
  final AppReadHere? readHere;

  /// How many readers can come, three at most. There is room for them on the
  /// line of the corner, so that the bubble never gets higher for them.
  final int places;

  /// Whether that room is there from the beginning, empty. Then nothing at all
  /// moves when they come: the words of an own message begin where its bubble
  /// does, at the side that would give way.
  final bool keepsPlaces;

  bool get isEmpty => mark == null && time == null && sign == null;

  /// What stands beside the time.
  AppReadHere? get readers =>
      sign == AppBubbleSign.waiting || sign == AppBubbleSign.problem
      ? null
      : readHere;
}

/// An [AppBubbleCorner] as it looks in the [color] of its bubble.
class AppCornerText extends StatefulWidget {
  const AppCornerText(
    this.corner, {
    super.key,
    required this.color,
    this.isAlone = false,
  });

  final AppBubbleCorner corner;
  final Color color;

  /// Not at the end of a text, so that nothing has to keep its place.
  final bool isAlone;

  /// Between the sign and the time.
  static const _gap = 4.0;

  /// The letters beside it: whoever needs those large needs a sign too.
  static double _signOf(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(AppTextSizes.caption);

  /// A face needs a little more, and still makes no line higher.
  static double _faceOf(BuildContext context) => _signOf(context) * 4 / 3;

  /// How much wider it can become than it is now.
  double spareIn(BuildContext context) {
    final AppBubbleCorner(:places, :keepsPlaces, :readers, :sign) = corner;
    if (isAlone || keepsPlaces || places == 0) return 0;
    final now = readers?.people.length ?? (sign == null ? 0 : 1);
    if (now >= places) return 0;
    final size = _faceOf(context);
    return AppReaders.widthOf(places, size) -
        AppReaders.widthOf(now, size) +
        (now == 0 ? _gap : 0);
  }

  @override
  State<AppCornerText> createState() => _AppCornerTextState();
}

class _AppCornerTextState extends State<AppCornerText>
    with SingleTickerProviderStateMixin {
  /// Null where nothing has changed: most never do.
  AnimationController? _fade;

  /// What goes meanwhile.
  AppBubbleCorner? _before;

  static (AppBubbleSign?, String?) _lookOf(AppBubbleCorner corner) =>
      (corner.readers == null ? corner.sign : null, corner.readers?.names);

  @override
  void didUpdateWidget(AppCornerText old) {
    super.didUpdateWidget(old);
    final (from, to) = (_lookOf(old.corner), _lookOf(widget.corner));
    // A clock that becomes a check mark does so at once.
    if (from == to || from.$1 != null && to.$1 != null) return;
    final duration = AppTheme.of(context).duration(AppDurations.base);
    if (duration == Duration.zero) return;
    _before = old.corner;
    final fade = _fade ??= AnimationController(vsync: this)
      ..addStatusListener((status) {
        if (status.isCompleted) setState(() => _before = null);
      });
    fade.duration = duration;
    unawaited(fade.forward(from: 0));
  }

  @override
  void dispose() {
    _fade?.dispose();
    super.dispose();
  }

  static AppIconData? _iconOf(AppBubbleSign? sign) => switch (sign) {
    AppBubbleSign.waiting => AppIcons.clock,
    AppBubbleSign.sent => AppIcons.check,
    AppBubbleSign.problem => AppIcons.warning,
    null => null,
  };

  /// As a widget, which only what changes or has faces needs.
  Widget? _signOf(AppBubbleCorner corner, double face) {
    final color = widget.color;
    if (corner.readers case final readers?) {
      return AppReaders(readers, size: face, color: color);
    }
    return switch (_iconOf(corner.sign)) {
      null => null,
      final icon => Padding(
        padding: EdgeInsets.all(face / 8),
        child: AppIcon(icon, size: face * 3 / 4, color: color),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final corner = widget.corner;
    final AppBubbleCorner(:mark, :onMark, :time, :sign, :places) = corner;
    final style = theme
        .text(AppTextSizes.caption, color: widget.color)
        .copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    final face = AppCornerText._faceOf(context);
    final readers = corner.readers;
    final before = _before;
    final isKept = corner.keepsPlaces && !widget.isAlone;
    final count = math.max(
      readers?.people.length ?? (sign == null ? 0 : 1),
      isKept ? places : 0,
    );
    Widget? beside = before == null && readers == null
        ? null
        : _signOf(corner, face);
    if (before != null) {
      beside = Stack(
        alignment: AlignmentDirectional.centerEnd,
        clipBehavior: Clip.none,
        children: [
          if (_signOf(before, face) case final gone?)
            FadeTransition(
              opacity: ReverseAnimation(_fade!),
              child: IgnorePointer(child: gone),
            ),
          if (beside != null) FadeTransition(opacity: _fade!, child: beside),
        ],
      );
    }
    final clock = Text(time ?? '', style: style);
    return _WithSign(
      icon: beside == null ? _iconOf(sign) : null,
      color: widget.color,
      size: AppCornerText._signOf(context),
      room: count == 0
          ? 0
          : AppReaders.widthOf(count, face) + AppCornerText._gap,
      face: face,
      time: mark == null
          ? clock
          : Wrap(
              alignment: WrapAlignment.end,
              spacing: 6,
              children: [
                _mark(Text(mark, style: style), onMark),
                if (time != null) clock,
              ],
            ),
      beside: beside,
    );
  }

  static Widget _mark(Widget said, VoidCallback? onMark) => onMark == null
      ? said
      : MouseRegion(
          cursor: SystemMouseCursors.click,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onMark,
            child: said,
          ),
        );
}

enum _CornerPart { time, beside }

/// A time, and what is said before it, with a sign in front. Its end is the end
/// of the bubble: so the time never moves, whatever the sign becomes, and where
/// there is none the eye sees no gap. There is one at every bubble, so it is a single object and not a row
/// of them, and a sign that is no picture is only painted.
class _WithSign
    extends SlottedMultiChildRenderObjectWidget<_CornerPart, RenderBox> {
  const _WithSign({
    required this.icon,
    required this.color,
    required this.size,
    required this.room,
    required this.face,
    required this.time,
    this.beside,
  });

  final AppIconData? icon;
  final Color color;

  /// Of the [icon], and of a picture in its place.
  final double size, face;

  /// Before the time.
  final double room;
  final Widget time;
  final Widget? beside;

  @override
  Iterable<_CornerPart> get slots => _CornerPart.values;

  @override
  Widget? childForSlot(_CornerPart slot) => switch (slot) {
    _CornerPart.time => time,
    _CornerPart.beside => beside,
  };

  @override
  _RenderWithSign createRenderObject(BuildContext context) =>
      _RenderWithSign()
        ..update(this, isRtl: Directionality.of(context) == TextDirection.rtl);

  @override
  void updateRenderObject(BuildContext context, _RenderWithSign renderObject) =>
      renderObject.update(
        this,
        isRtl: Directionality.of(context) == TextDirection.rtl,
      );
}

class _RenderWithSign extends RenderBox
    with SlottedContainerRenderObjectMixin<_CornerPart, RenderBox> {
  AppIconData? _icon;
  Color _color = const Color(0x00000000);
  double _size = 0, _face = 0, _room = 0;
  bool _isRtl = false;

  void update(_WithSign next, {required bool isRtl}) {
    if (next.room != _room || next.face != _face || isRtl != _isRtl) {
      markNeedsLayout();
    }
    _icon = next.icon;
    _color = next.color;
    _size = next.size;
    _face = next.face;
    _room = next.room;
    _isRtl = isRtl;
    markNeedsPaint();
  }

  RenderBox get _time => childForSlot(_CornerPart.time)!;
  RenderBox? get _beside => childForSlot(_CornerPart.beside);

  BoxConstraints _forTime(BoxConstraints box) =>
      box.loosen().deflate(EdgeInsets.only(left: _room));

  @override
  double computeMinIntrinsicWidth(double height) =>
      _time.getMinIntrinsicWidth(height) + _room;

  @override
  double computeMaxIntrinsicWidth(double height) =>
      _time.getMaxIntrinsicWidth(height) + _room;

  @override
  double computeMinIntrinsicHeight(double width) =>
      _time.getMinIntrinsicHeight(math.max(0, width - _room));

  @override
  double computeMaxIntrinsicHeight(double width) =>
      _time.getMaxIntrinsicHeight(math.max(0, width - _room));

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) =>
      _time.getDistanceToActualBaseline(baseline);

  @override
  double? computeDryBaseline(BoxConstraints box, TextBaseline baseline) =>
      _time.getDryBaseline(_forTime(box), baseline);

  @override
  Size computeDryLayout(BoxConstraints constraints) {
    final time = _time.getDryLayout(_forTime(constraints));
    return constraints.constrain(Size(time.width + _room, time.height));
  }

  @override
  void performLayout() {
    final time = _time..layout(_forTime(constraints), parentUsesSize: true);
    size = constraints.constrain(
      Size(time.size.width + _room, time.size.height),
    );
    (time.parentData! as BoxParentData).offset = Offset(_isRtl ? 0 : _room, 0);
    if (_beside case final beside?) {
      // As high as it likes: it is a little higher than the letters, and no
      // line may become so for it.
      beside.layout(const BoxConstraints(), parentUsesSize: true);
      final end = size.width - _room + AppCornerText._gap;
      (beside.parentData! as BoxParentData).offset = Offset(
        _isRtl ? end : size.width - end - beside.size.width,
        (size.height - beside.size.height) / 2,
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
    final icon = _icon;
    if (icon == null) return;
    // In the middle of where a picture would be.
    final end = size.width - _room + AppCornerText._gap + (_face - _size) / 2;
    paintAppIcon(
      context.canvas,
      icon,
      offset +
              Offset(
                _isRtl ? end : size.width - end - _size,
                (size.height - _size) / 2,
              ) &
          Size.square(_size),
      _color,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in [?_beside, _time]) {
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

/// Hands the corner of a bubble to what stands in it, which knows where its last
/// line has room. See [AppCornerSpot].
class AppCornerScope extends InheritedWidget {
  const AppCornerScope({super.key, required this.corner, required super.child});

  final Widget? corner;

  @override
  bool updateShouldNotify(AppCornerScope old) => old.corner != corner;
}

/// A line of a bubble with the corner of that at its end, or below it if both do
/// not fit. For what knows itself which line that is.
class AppCornerLine extends StatelessWidget {
  const AppCornerLine({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => AppTextWithCorner(
    text: child,
    corner: context
        .dependOnInheritedWidgetOfExactType<AppCornerScope>()
        ?.corner,
  );
}

/// Puts the corner of the bubble around it below [child], at its end.
class AppCornerSpot extends StatelessWidget {
  const AppCornerSpot({super.key, this.rise = 0, required this.child});

  /// How much below its last line is empty, such as in a button for a finger.
  final double rise;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final corner = context
        .dependOnInheritedWidgetOfExactType<AppCornerScope>()
        ?.corner;
    if (corner == null) return child;
    return Column(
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

  /// One paragraph, or anything else on a single line.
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
        spare: _spareOf(corner, context),
      );

  static double _spareOf(Widget? corner, BuildContext context) =>
      switch (corner) {
        AppCornerText() => corner.spareIn(context),
        ExcludeSemantics(:final child) => _spareOf(child, context),
        _ => 0,
      };

  @override
  void updateRenderObject(
    BuildContext context,
    RenderTextWithCorner renderObject,
  ) => renderObject
    ..isRtl = Directionality.of(context) == TextDirection.rtl
    ..scale = MediaQuery.textScalerOf(context).scale(1)
    ..spare = _spareOf(corner, context);
}

class RenderTextWithCorner extends RenderBox
    with SlottedContainerRenderObjectMixin<AppCornerSlot, RenderBox> {
  RenderTextWithCorner({
    required this._isRtl,
    required this._scale,
    this._spare = 0,
  });

  /// How much wider the corner can become. A line that has no room for that has
  /// none for the corner either, so that nobody who reads makes a row higher.
  double _spare;
  set spare(double value) {
    if (_spare == value) return;
    _spare = value;
    markNeedsLayout();
  }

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

  /// From where to where the last line reaches, in either direction of writing.
  (double, double) _lastLine() {
    final paragraph = _text;
    // Something else is a single line, see [AppCornerLine].
    if (paragraph is! RenderParagraph) return (0, _text.size.width);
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
      fits = whole + _spare <= constraints.maxWidth;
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
    for (final child in [?_corner, _text, ?_name]) {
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
