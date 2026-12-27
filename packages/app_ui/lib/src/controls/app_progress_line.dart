// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Says quietly that something is on its way, along an edge. Nobody knows how
/// long it takes, so a piece of the line runs through. With reduced motion the
/// whole line stands there. It always keeps its room, so that nothing jumps.
class AppProgressLine extends StatefulWidget {
  const AppProgressLine({super.key, required this.isRunning});

  final bool isRunning;

  static const height = 2.0;

  @override
  State<AppProgressLine> createState() => _AppProgressLineState();
}

class _AppProgressLineState extends State<AppProgressLine>
    with SingleTickerProviderStateMixin {
  late final _way = AnimationController(
    vsync: this,
    duration: AppDurations.glow,
  );

  void _follow() {
    if (!widget.isRunning || AppTheme.of(context).reduceMotion) {
      _way.stop();
    } else if (!_way.isAnimating) {
      _way.repeat();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _follow();
  }

  @override
  void didUpdateWidget(AppProgressLine old) {
    super.didUpdateWidget(old);
    _follow();
  }

  @override
  void dispose() {
    _way.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return ExcludeSemantics(
      child: RepaintBoundary(
        child: SizedBox(
          height: AppProgressLine.height,
          child: AnimatedOpacity(
            opacity: widget.isRunning ? 1 : 0,
            duration: theme.duration(AppDurations.fast),
            child: CustomPaint(
              painter: _Line(
                theme.reduceMotion ? null : _way,
                theme.colors.textMuted,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Line extends CustomPainter {
  _Line(this.way, this.color) : super(repaint: way);

  final Animation<double>? way;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const part = 0.3;
    final begin = way == null
        ? 0.0
        : Curves.easeInOut.transform(way!.value) * (1 + part) - part;
    final end = way == null ? 1.0 : begin + part;
    canvas.drawRect(
      Rect.fromLTRB(
        begin.clamp(0, 1) * size.width,
        0,
        end.clamp(0, 1) * size.width,
        size.height,
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_Line old) => color != old.color || way != old.way;
}
