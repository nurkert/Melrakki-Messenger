// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../lanes/lane_colors.dart';
import '../theme/app_theme.dart';

/// The ground of what the user has written, in the shape of [corners].
///
/// With [AppOwnBubbles.lights] the colour comes from where on the screen it is,
/// as if all of them were windows to the same lights. A bubble alone is almost of one colour.
class AppOwnGround extends SingleChildRenderObjectWidget {
  const AppOwnGround({
    super.key,
    required this.corners,
    this.lane,
    required super.child,
  });

  final ValueListenable<BorderRadius> corners;

  /// Of a thread, which leaves its trace.
  final Color? lane;

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderOwnGround(
    corners: corners,
    colors: _colors(context),
    screen: MediaQuery.sizeOf(context).height,
  );

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderOwnGround)
      ..corners = corners
      ..colors = _colors(context)
      ..screen = MediaQuery.sizeOf(context).height;
  }

  List<Color> _colors(BuildContext context) {
    final theme = AppTheme.of(context);
    final grounds = theme.ownGrounds;
    final lane = this.lane;
    if (lane == null) return grounds;
    return [for (final color in grounds) theme.laneTrace(lane, on: color)];
  }
}

class _RenderOwnGround extends RenderProxyBox {
  _RenderOwnGround({
    required this._corners,
    required this._colors,
    required this._screen,
  });

  ValueListenable<BorderRadius> _corners;
  set corners(ValueListenable<BorderRadius> next) {
    if (next == _corners) return;
    if (attached) {
      _corners.removeListener(markNeedsPaint);
      next.addListener(markNeedsPaint);
    }
    _corners = next;
    markNeedsPaint();
  }

  /// From the top of the screen to its bottom, or only one.
  List<Color> _colors;
  set colors(List<Color> next) {
    if (listEquals(next, _colors)) return;
    _colors = next;
    markNeedsPaint();
  }

  double _screen;
  set screen(double next) {
    if (next == _screen) return;
    _screen = next;
    markNeedsPaint();
  }

  /// Where it was when somebody last looked.
  double? _top;

  double get _topNow => localToGlobal(Offset.zero).dy;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _corners.addListener(markNeedsPaint);
    _Movement.add(this);
  }

  @override
  void detach() {
    _Movement.remove(this);
    _corners.removeListener(markNeedsPaint);
    super.detach();
  }

  @override
  bool hitTestSelf(Offset position) => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    final paint = Paint();
    if (_colors.length == 1) {
      paint.color = _colors.single;
    } else {
      final top = _top = _topNow;
      paint.shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: _colors,
      ).createShader(Rect.fromLTWH(offset.dx, offset.dy - top, 1, _screen));
    }
    context.canvas.drawRRect(_corners.value.toRRect(offset & size), paint);
    super.paint(context, offset);
  }
}

/// What scrolls is moved without being painted again. So after each frame it is
/// looked at which of them have moved, and the next frame gives them the colour
/// of their new place. Nothing asks for a frame as long as all stay.
abstract final class _Movement {
  static final _all = <_RenderOwnGround>{};
  static bool _looks = false;

  static void add(_RenderOwnGround one) {
    _all.add(one);
    if (_looks) return;
    _looks = true;
    // It cannot be taken back, and costs nothing while there are none.
    SchedulerBinding.instance.addPersistentFrameCallback((_) => _look());
  }

  static void remove(_RenderOwnGround one) => _all.remove(one);

  static void _look() {
    List<_RenderOwnGround>? moved;
    for (final one in _all) {
      if (one._colors.length == 1 || !one.hasSize) continue;
      final before = one._top;
      // Null until it is painted for the first time.
      if (before == null) continue;
      final now = one._topNow;
      if ((now - before).abs() <= 0.5) continue;
      one._top = now;
      (moved ??= []).add(one);
    }
    if (moved == null) return;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      for (final one in moved!) {
        if (one.attached) one.markNeedsPaint();
      }
    });
  }
}
