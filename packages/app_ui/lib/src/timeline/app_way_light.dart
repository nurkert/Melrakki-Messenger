// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../lanes/lane_colors.dart';
import '../theme/app_theme.dart';

/// The still light at the outer edge of a message, in the colour of the service
/// that it came through: at the left for others, at the right for the user. It
/// runs out into the bubble before the words begin.
///
/// Never the only sign: the menu, the details and a screen reader name the
/// service.
@immutable
final class AppWayLight {
  const AppWayLight(
    this.color, {
    required this.isAtRight,
    this.isSolid = false,
  });

  /// Of [service], as strong as it has to be on a message with these [grounds].
  factory AppWayLight.on(
    AppThemeData theme,
    Color service, {
    required List<Color> grounds,
    required bool isAtRight,
  }) => AppWayLight(
    theme.wayLight(service, on: grounds),
    isAtRight: isAtRight,
    isSolid: theme.reduceTransparency,
  );

  final Color color;
  final bool isAtRight;

  /// Somebody wants no lights, but more contrast: then its colour is whole, and
  /// narrower.
  final bool isSolid;

  /// Nothing of it lies further in. The words begin at 13.
  static const width = 12.0;

  /// On a picture, where something can be seen up to the edge.
  static const narrow = 7.0;

  /// How much of it there is on the way in, in equal steps.
  static const _soft = [0.8, 0.58, 0.37, 0.2, 0.09, 0.025, 0.0];
  static const _whole = [1.0, 1.0, 1.0, 0.0, 0.0, 0.0, 0.0];

  static const _steps = [0.0, 1 / 6, 2 / 6, 3 / 6, 4 / 6, 5 / 6, 1.0];

  /// One gradient in the shape that is there already: no blur and no layer.
  void paint(Canvas canvas, RRect shape, {double width = width}) {
    if (color.a == 0 || shape.isEmpty) return;
    final box = shape.outerRect;
    final from = isAtRight ? box.right : box.left;
    final to = isAtRight ? from - width : from + width;
    canvas
      ..save()
      ..clipRect(Rect.fromPoints(Offset(from, box.top), Offset(to, box.bottom)))
      ..drawRRect(
        shape,
        Paint()
          ..shader = ui.Gradient.linear(Offset(from, 0), Offset(to, 0), [
            for (final share in isSolid ? _whole : _soft)
              color.withValues(alpha: color.a * share),
          ], _steps),
      )
      ..restore();
  }

  /// The same beside something that has no shape of its own, such as a sticker:
  /// a glow at the edge of [box], strongest in its middle.
  void paintFree(Canvas canvas, Rect box) {
    if (color.a == 0 || box.isEmpty) return;
    final from = Offset(isAtRight ? box.right : box.left, box.center.dy);
    final half = box.height * 0.42;
    canvas
      ..save()
      ..clipRect(box)
      ..translate(from.dx, from.dy)
      ..scale(width / half, 1)
      ..drawCircle(
        Offset.zero,
        half,
        Paint()
          ..shader = ui.Gradient.radial(Offset.zero, half, [
            for (final share in isSolid ? _whole : _soft)
              color.withValues(alpha: color.a * share),
          ], _steps),
      )
      ..restore();
  }

  /// From nothing to [to] and back, or from one colour to another.
  static AppWayLight? lerp(AppWayLight? from, AppWayLight? to, double t) {
    final end = to ?? from;
    return end == null || t == 1 && to == null
        ? null
        : AppWayLight(
            Color.lerp(from?.color, to?.color, t)!,
            isAtRight: end.isAtRight,
            isSolid: end.isSolid,
          );
  }

  @override
  bool operator ==(Object other) =>
      other is AppWayLight &&
      color == other.color &&
      isAtRight == other.isAtRight &&
      isSolid == other.isSolid;

  @override
  int get hashCode => Object.hash(color, isAtRight, isSolid);
}

/// Where the shape of a message also knows its light, which comes and goes
/// little by little.
abstract interface class AppLitShape implements ValueListenable<BorderRadius> {
  AppWayLight? get light;
}
