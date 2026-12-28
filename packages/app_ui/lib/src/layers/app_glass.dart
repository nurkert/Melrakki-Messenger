// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui' as ui show Gradient;
import 'dart:ui' show ImageFilter;

import 'package:flutter/widgets.dart';

import '../controls/app_pressable.dart' show AppControlSizes;
import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// The one height of what floats at the top, whether it is round or long: the
/// way back, the title, a count, and the buttons above the list.
abstract final class AppFloat {
  /// Lines this close are read as one block, and two of them fit into the
  /// height that a finger needs anyway.
  static const lineHeight = 1.2;

  /// Grows with the text, because a title has two lines.
  static double heightOf(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final lines =
        (scaler.scale(AppTextSizes.title) + scaler.scale(AppTextSizes.small)) *
        lineHeight;
    return math.max(AppControlSizes.touch, (lines + 6).ceilToDouble());
  }

  /// Of circles that have no pill beside them, at the head of the list. In very
  /// large text they would take the room of the name, so they stop there.
  static double roundOf(BuildContext context) =>
      math.min(heightOf(context), 64);
}

/// The surface of a floating control. Frosted, or solid when the person or the
/// system asks for less transparency.
///
/// What lies behind is blurred and dimmed towards the ground, so words on the
/// glass can be read whatever passes below it. Glass in one [BackdropGroup]
/// shares the costly look at what lies behind.
class AppGlass extends StatelessWidget {
  const AppGlass({
    super.key,
    this.radius = AppRadii.full,
    this.padding = EdgeInsets.zero,
    this.isSolid = false,
    this.isOnEdge = false,
    required this.child,
  });

  final double radius;
  final EdgeInsetsGeometry padding;

  /// Without anything shining through, for a control that lies on text.
  final bool isSolid;

  /// It lies on an [AppTopEdge], which has blurred everything already.
  final bool isOnEdge;
  final Widget child;

  /// More saturation, as light through real glass has, then only so much of it
  /// as [AppEdge.shine] says, on the darkest or the lightest ground.
  static ColorFilter _through({required bool isDark}) {
    const vivid = [
      [1.394, -0.358, -0.036],
      [-0.106, 1.142, -0.036],
      [-0.106, -0.358, 1.464],
    ];
    const shine = AppEdge.shine;
    final rest = isDark ? 0.0 : 255 * (1 - shine);
    return ColorFilter.matrix([
      for (final row in vivid) ...[
        for (final part in row) part * shine,
        0,
        rest,
      ],
      0, 0, 0, 1, 0, //
    ]);
  }

  static final _filters = {
    for (final isDark in [false, true])
      isDark: ImageFilter.compose(
        outer: _through(isDark: isDark),
        inner: ImageFilter.blur(sigmaX: 9, sigmaY: 9),
      ),
  };

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    final colors = theme.colors;
    final corners = theme.radius(radius);
    final solid = isSolid || theme.reduceTransparency;
    final content = DecoratedBox(
      decoration: BoxDecoration(
        color: solid ? colors.dialog : colors.glass,
        borderRadius: corners,
        border: Border.all(color: colors.glassRim.first.color, width: 0.5),
      ),
      child: Padding(padding: padding, child: child),
    );
    return CustomPaint(
      painter: _ShadowAround(theme.shadow(colors.floatingShadow), corners),
      child: solid || isOnEdge
          ? content
          : ClipRRect(
              borderRadius: corners,
              child: BackdropFilter.grouped(
                filter: _filters[theme.isDark]!,
                child: content,
              ),
            ),
    );
  }
}

/// Only outside the shape. Inside it would show through and look dirty.
class _ShadowAround extends CustomPainter {
  const _ShadowAround(this.shadows, this.corners);

  final List<BoxShadow> shadows;
  final BorderRadius corners;

  @override
  void paint(Canvas canvas, Size size) {
    final shape = corners.toRRect(Offset.zero & size).scaleRadii();
    final around = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect((Offset.zero & size).inflate(100))
      ..addRRect(shape);
    canvas
      ..save()
      ..clipPath(around);
    for (final shadow in shadows) {
      canvas.drawRRect(
        shape.shift(shadow.offset).inflate(shadow.spreadRadius),
        shadow.toPaint(),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ShadowAround old) =>
      corners != old.corners || shadows != old.shadows;
}

/// Lets content fade into the ground of a dialog or a sheet, whose buttons stand
/// still below it. Where something floats, there is an [AppTopEdge] above and
/// nothing below: the content goes on to the edge of the screen.
class AppScrollEdge extends StatelessWidget {
  const AppScrollEdge({
    super.key,
    this.covered = 0,
    this.atTop = true,
    this.fade = 28,
    this.ground,
  });

  /// Nothing shows in this part, such as below the clock of a phone.
  final double covered;

  /// How far the fade goes beyond that.
  final double fade;
  final bool atTop;

  /// What it fades into. Null is the window.
  final Color? ground;

  @override
  Widget build(BuildContext context) {
    final color = ground ?? AppTheme.of(context).colors.window;
    return IgnorePointer(
      child: SizedBox(
        height: covered + fade,
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: atTop ? Alignment.topCenter : Alignment.bottomCenter,
              end: atTop ? Alignment.bottomCenter : Alignment.topCenter,
              stops: [covered / (covered + fade), 1],
              colors: [color, color.withValues(alpha: 0)],
            ),
          ),
        ),
      ),
    );
  }
}

/// Lies between what scrolls and the fixed elements at the top, behind which it
/// goes away: blurred and covered by the ground as far down as those reach and a
/// little further, and only then running out.
///
/// What cannot be seen cannot be pressed either: behind the fixed elements the
/// layer takes every touch.
class AppTopEdge extends StatelessWidget {
  const AppTopEdge({
    super.key,
    required this.covered,
    this.ground,
    this.isOverBubbles = false,
  });

  /// From the top to the lowest edge of the fixed elements, as they really are.
  final double covered;

  /// What it covers with. Null is the window.
  final Color? ground;

  /// Whether bubbles go away behind it. An own one is black on white or white on
  /// black: a wide blur would carry that far beyond the bubble, as a dark or a
  /// glowing bar, and a thin cover would leave it there.
  final bool isOverBubbles;

  /// It is over so far below the fixed elements.
  static const reach = AppEdge.below + AppEdge.run;

  /// A row that begins so far below them, with some room of its own at its top,
  /// can be read.
  static const clear = reach - 12;

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      IgnorePointer(child: _layer(context)),
      Positioned(
        left: 0,
        right: 0,
        top: 0,
        height: covered,
        child: const Listener(behavior: HitTestBehavior.opaque),
      ),
    ],
  );

  /// In even steps, without a corner at the beginning or the end: a corner in
  /// the course of a black bubble looks like an edge.
  static final _fade = [
    for (var i = 8; i >= 0; i--)
      Curves.easeInOut.transform(math.pow(i / 8, 0.7).toDouble()),
  ];

  Widget _layer(BuildContext context) {
    final theme = AppTheme.of(context);
    final color = ground ?? theme.colors.window;
    final whole = covered + AppEdge.below;
    if (theme.reduceTransparency) {
      return Container(
        height: whole,
        decoration: BoxDecoration(
          color: color,
          border: Border(bottom: BorderSide(color: theme.colors.separator)),
        ),
      );
    }
    final blur = isOverBubbles ? AppEdge.bubbleBlur : AppEdge.blur;
    final height = whole + AppEdge.run;
    // From where on it covers how much.
    final cover = isOverBubbles
        ? [
            for (final (i, part) in _fade.indexed)
              (
                covered + reach * i / (_fade.length - 1),
                AppEdge.bubbleVeil * part,
              ),
          ]
        : [
            for (final (at, part) in const [
              (0.0, 1.0),
              (0.35, 0.62),
              (0.7, 0.18),
              (1.0, 0.0),
            ])
              (
                whole + AppEdge.run * at,
                (theme.isDark ? AppEdge.veilDark : AppEdge.veilLight) * part,
              ),
          ];
    return SizedBox(
      height: height,
      child: Stack(
        children: [
          // One blur that runs out by a mask, or its end would be seen as a
          // line. Not two: each of them costs as much as all of the list.
          Positioned.fill(
            child: ClipRect(
              child: BackdropFilter.grouped(
                filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                child: CustomPaint(
                  painter: isOverBubbles
                      // Over before the cover is, which hides what it spreads.
                      ? _Mask(covered + reach * 0.4, covered + reach * 0.9)
                      : _Mask(whole + AppEdge.run * 0.45, height),
                ),
              ),
            ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  stops: [for (final (at, _) in cover) at / height],
                  colors: [
                    for (final (_, part) in cover)
                      color.withValues(alpha: part),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Leaves what the layer around it holds as it is down to [from] and nothing of
/// it from [to] on.
class _Mask extends CustomPainter {
  const _Mask(this.from, this.to);

  final double from, to;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawRect(
    Offset.zero & size,
    Paint()
      ..blendMode = BlendMode.dstIn
      ..shader = ui.Gradient.linear(Offset(0, from), Offset(0, to), const [
        Color(0xFF000000),
        Color(0x00000000),
      ]),
  );

  @override
  bool shouldRepaint(_Mask old) => from != old.from || to != old.to;
}
