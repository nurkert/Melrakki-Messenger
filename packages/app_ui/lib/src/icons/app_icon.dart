// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../tokens.g.dart';
import 'icon_data.dart';

/// Draws an icon in the colour and size of the surrounding [IconTheme].
///
/// Icons are decoration for screen readers: the control around one carries the
/// label. Shapes with a direction, such as "back", mirror in right-to-left text.
class AppIcon extends StatelessWidget {
  const AppIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.mirrored = false,
    this.inCircle = false,
  });

  final AppIconData icon;
  final double? size;
  final Color? color;

  /// Whether the icon points along the reading direction.
  final bool mirrored;

  /// Whether it is alone in a circle: then its weight is in the middle, not its
  /// outline. In an [AppIconCircle] it always is.
  final bool inCircle;

  @override
  Widget build(BuildContext context) {
    final theme = IconTheme.of(context);
    final flip = mirrored && Directionality.of(context) == TextDirection.rtl;
    return ExcludeSemantics(
      child: CustomPaint(
        size: Size.square(size ?? theme.size ?? AppTextSizes.heading),
        painter: _IconPainter(
          icon,
          color ?? theme.color ?? AppColors.light.text,
          flip,
          inCircle || AppIconCircle._isAround(context),
        ),
      ),
    );
  }
}

/// What is below is the only sign in a circle.
class AppIconCircle extends InheritedWidget {
  const AppIconCircle({super.key, required super.child});

  static bool _isAround(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppIconCircle>() != null;

  @override
  bool updateShouldNotify(AppIconCircle old) => false;
}

class _IconPainter extends CustomPainter {
  const _IconPainter(this.icon, this.color, this.flip, this.isCentred);

  final AppIconData icon;
  final Color color;
  final bool flip;
  final bool isCentred;

  @override
  void paint(Canvas canvas, Size size) {
    final by = isCentred
        ? icon.optical * (size.width / AppIconData.grid)
        : Offset.zero;
    final place = Offset(flip ? -by.dx : by.dx, by.dy) & size;
    paintAppIcon(canvas, icon, place, color, flip: flip);
  }

  @override
  bool shouldRepaint(_IconPainter old) =>
      icon != old.icon ||
      color != old.color ||
      flip != old.flip ||
      isCentred != old.isCentred;
}

/// Draws [icon] into [place], for what paints itself.
void paintAppIcon(
  Canvas canvas,
  AppIconData icon,
  Rect place,
  Color color, {
  bool flip = false,
}) {
  final cuts = icon.layers.any((l) => l.cut);
  if (cuts) canvas.saveLayer(place, Paint());
  canvas
    ..save()
    ..translate(place.left, place.top);
  if (flip) {
    canvas
      ..translate(place.width, 0)
      ..scale(-1, 1);
  }
  canvas.scale(place.width / AppIconData.grid, place.height / AppIconData.grid);
  for (final layer in icon.layers) {
    canvas.drawPath(
      layer.path,
      Paint()
        ..color = color
        ..blendMode = layer.cut ? BlendMode.dstOut : BlendMode.srcOver
        ..style = layer.fill ? PaintingStyle.fill : PaintingStyle.stroke
        ..strokeWidth = layer.strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
  }
  canvas.restore();
  if (cuts) canvas.restore();
}
