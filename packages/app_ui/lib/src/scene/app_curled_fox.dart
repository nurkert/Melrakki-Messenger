// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'place_room.dart';
import 'scenes.g.dart';

/// The arctic fox asleep, curled up into a speech bubble: the sign of the app,
/// beside its name and on its cover. Decoration: the name says what it is. It
/// is the same in every direction of reading.
class AppCurledFox extends StatelessWidget {
  const AppCurledFox({super.key, this.size = 44});

  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    // Once painted it stays, whatever moves around it.
    child: RepaintBoundary(
      child: CustomPaint(
        size: Size.square(size),
        painter: _MarkPainter(isDark: AppTheme.of(context).isDark),
      ),
    ),
  );
}

/// Hides everything: the ground of the window with the sleeping fox in the
/// middle, without a word. The lock page has its sign at the same place. The
/// runner of iOS draws the same there while the app is not in front, and while
/// it starts, so nothing jumps when one takes the place of the other.
/// `app/test/cover_test.dart` compares both.
class AppCover extends StatelessWidget {
  const AppCover({super.key});

  static const signSize = PlaceRoom.signSize;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: AppTheme.of(context).colors.window,
    child: const Center(child: AppCurledFox(size: signSize)),
  );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter({required this.isDark});

  final bool isDark;

  @override
  void paint(Canvas canvas, Size size) =>
      paintSign(canvas, Offset.zero & size, isDark: isDark);

  @override
  bool shouldRepaint(_MarkPainter old) => isDark != old.isDark;
}

/// Draws the sign into [place].
///
/// While it fades each part does so by itself, and for that moment they show
/// through each other a little. A layer for all of them would cost more, and the
/// drawing program of the Android emulator ends in it.
void paintSign(
  Canvas canvas,
  Rect place, {
  required bool isDark,
  double opacity = 1,
  double awake = 0,
  Offset look = Offset.zero,
}) {
  Paint faded(Paint paint) => opacity == 1
      ? paint
      : (Paint.from(paint)
          ..color = paint.color.withValues(alpha: paint.color.a * opacity));
  // One point on every side for the edge.
  final scale = (place.shortestSide - 2) / markBounds.longestSide;
  canvas
    ..save()
    ..translate(place.center.dx, place.center.dy)
    ..scale(scale)
    ..translate(-markBounds.center.dx, -markBounds.center.dy);
  if (!isDark) {
    // A white tail on a white ground needs an edge. A hard one, no shadow.
    canvas
      ..save()
      ..clipPath(markTail)
      ..drawPath(
        markBubble,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round
          ..strokeWidth = 2 / scale
          ..color = AppSceneColors.light.furDeep.withValues(alpha: opacity),
      )
      ..restore();
  }
  canvas
    ..save()
    ..clipPath(markBubble);
  for (final part in mark.where((part) => part.isInside)) {
    canvas.drawPath(part.path, faded(part.paint));
  }
  canvas.restore();
  if (awake > 0) {
    canvas
      ..translate(_neck.dx, _neck.dy - _lift * awake)
      ..rotate(_tilt * awake)
      ..translate(-_neck.dx, -_neck.dy);
  }
  final shut = opacity * (1 - awake).clamp(0.0, 1.0);
  for (final part in mark.where((part) => !part.isInside)) {
    if (!part.isEye || awake <= 0) {
      canvas.drawPath(part.path, faded(part.paint));
    } else if (shut > 0) {
      canvas.drawPath(
        part.path,
        Paint.from(part.paint)
          ..color = part.paint.color.withValues(alpha: shut),
      );
    }
  }
  if (awake > 0) {
    final ink = Paint()
      ..color = AppSceneColors.light.ink.withValues(
        alpha: opacity * awake.clamp(0.0, 1.0),
      );
    for (final (at, lean) in _openEyes) {
      canvas
        ..save()
        ..translate(at.dx + look.dx, at.dy + look.dy)
        ..rotate(lean)
        ..drawOval(
          Rect.fromCenter(
            center: Offset.zero,
            width: _openEye.width,
            height: _openEye.height * awake.clamp(0.0, 1.0),
          ),
          ink,
        )
        ..restore();
    }
  }
  canvas.restore();
}

/// Around here the head turns when the fox lifts it, so far and so high.
const _neck = Offset(600, 690);
const _tilt = 0.06;
const _lift = 34.0;

/// The open eyes are those of every fox that is awake: two plain ovals, each
/// leaning 20 degrees outwards, see "The fox" in DESIGN.md. They stand where
/// the closed ones do, and are a little larger than the rule has them, as in
/// `brand/app-icon-small.svg`: this fox is never drawn large while it is awake.
const _openEye = Size(54, 72);
const _openEyes = [
  (Offset(330, 568), -20 * math.pi / 180),
  (Offset(524, 572), 20 * math.pi / 180),
];
