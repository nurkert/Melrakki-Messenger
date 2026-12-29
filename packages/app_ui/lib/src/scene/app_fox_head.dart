// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'scenes.g.dart';

/// The head of the fox beside the name of the app. Decoration: the name says
/// what it is.
class AppFoxHead extends StatelessWidget {
  const AppFoxHead({super.key, this.size = 36});

  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: RepaintBoundary(
      child: CustomPaint(
        size: Size.square(size),
        painter: _HeadPainter(isDark: AppTheme.of(context).isDark),
      ),
    ),
  );
}

/// Hides everything: the ground of the window with the head of the fox in the
/// middle, without a word. The runner of iOS draws the same at the same place
/// while the app is not in front, and while it starts, so nothing jumps when
/// one takes the place of the other. `app/test/cover_test.dart` compares both.
class AppCover extends StatelessWidget {
  const AppCover({super.key});

  static const headSize = 96.0;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: AppTheme.of(context).colors.window,
    child: const Center(child: AppFoxHead(size: headSize)),
  );
}

class _HeadPainter extends CustomPainter {
  const _HeadPainter({required this.isDark});

  final bool isDark;

  /// The square around the head in its own units, and how it leans.
  static const _side = 644.0;
  static const _top = -318.0;
  static const _lean = -0.05236;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..save()
      ..scale(size.width / _side)
      ..translate(_side / 2, -_top)
      ..rotate(_lean);
    if (!isDark) {
      // White fur on a white ground needs an edge. A hard one, no shadow.
      final edge = Paint()
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 2 * _side / size.width
        ..color = AppSceneColors.light.furDeep;
      for (final part in foxHead) {
        if (part.clips.isEmpty) canvas.drawPath(part.path, edge);
      }
    }
    for (final part in foxHead) {
      if (part.clips.isNotEmpty) {
        canvas.save();
        part.clips.forEach(canvas.clipPath);
      }
      canvas.drawPath(part.path, Paint()..color = part.color);
      if (part.clips.isNotEmpty) canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(_HeadPainter old) => isDark != old.isDark;
}
