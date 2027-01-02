// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui';

/// One field of colour of a scene, or a line in it.
final class SceneShape {
  const SceneShape(
    this.path,
    this.tone, {
    this.width,
    this.alpha = 1,
    this.clips = const [],
  });

  final Path path;

  /// The variable in the drawing, see `AppSceneColors.byVariable`.
  final String tone;

  /// Of a line. Null fills the path.
  final double? width;
  final double alpha;

  /// Only what lies in all of them is drawn.
  final List<Path> clips;

  Paint paint(Map<String, Color> colors) {
    final color = colors[tone]!;
    final paint = Paint()
      ..isAntiAlias = true
      ..color = color.withValues(alpha: color.a * alpha);
    if (width case final width?) {
      paint
        ..style = PaintingStyle.stroke
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round;
    }
    return paint;
  }
}

/// One field of the sleeping fox. It has its own colours on every ground, so no
/// variables as a [SceneShape] has.
final class MarkPart {
  MarkPart(
    this.path, {
    Color color = const Color(0xFF000000),
    Gradient? gradient,
    double alpha = 1,
    double? width,
    this.isInside = false,
    this.isEye = false,
  }) : paint = Paint()
         ..color = color.withValues(alpha: alpha)
         ..shader = gradient
         ..style = width == null ? PaintingStyle.fill : PaintingStyle.stroke
         ..strokeWidth = width ?? 0
         ..strokeJoin = StrokeJoin.round;

  final Path path;
  final Paint paint;

  /// Whether it ends where the bubble does.
  final bool isInside;

  /// One of the closed eyes, which go when the fox opens them.
  final bool isEye;
}
