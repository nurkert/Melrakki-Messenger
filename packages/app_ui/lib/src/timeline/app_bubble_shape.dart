// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui' show lerpDouble;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';
import 'app_way_light.dart';

/// The bubbles that a list shows now, by the item that each one stands in.
final class AppBubbleShapes {
  final _all = <String, AppBubbleShape>{};
}

/// Where a bubble stands: its item, and the ones above and below it.
class AppBubblePlace extends InheritedWidget {
  const AppBubblePlace({
    super.key,
    required this.shapes,
    required this.id,
    required this.above,
    required this.below,
    required super.child,
  });

  final AppBubbleShapes shapes;
  final String id;
  final String? above, below;

  static AppBubblePlace? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType();

  @override
  bool updateShouldNotify(AppBubblePlace old) =>
      shapes != old.shapes ||
      id != old.id ||
      above != old.above ||
      below != old.below;
}

/// The corners of one bubble. Within a block they depend on how wide its
/// neighbours are, which is known when all of them are laid out. So nobody may
/// ask while it is built: everything that has this shape asks when it is
/// painted, and listens, because a neighbour can change alone.
final class AppBubbleShape extends ChangeNotifier implements AppLitShape {
  AppBubblePlace? _place;
  double? _width;
  _Joints _joints = const _Joints(0, 0, 0);
  double _round = 0, _small = 0;
  bool _isAtRight = false;

  @override
  AppWayLight? get light => _joints.light;

  /// The bubble is in this list now, or in none.
  void standIn(AppBubblePlace? place) {
    leave();
    _place = place;
    if (place != null) place.shapes._all[place.id] = this;
    _tell();
  }

  /// It goes, and its neighbours stay.
  void leave() {
    final place = _place;
    // Built anew at another place, it may be there already.
    if (place == null || place.shapes._all[place.id] != this) return;
    place.shapes._all.remove(place.id);
    _above?.notifyListeners();
    _below?.notifyListeners();
  }

  AppBubbleShape? get _above => _place?.shapes._all[_place!.above];
  AppBubbleShape? get _below => _place?.shapes._all[_place!.below];

  void _tell() {
    notifyListeners();
    _above?.notifyListeners();
    _below?.notifyListeners();
  }

  /// At the side where all of a block begin, the corners between two bubbles
  /// are small. At the other one a bubble that reaches further than its
  /// neighbour is the outside of the block, and as round as that step has room.
  double _free(AppBubbleShape? neighbour) {
    final (width, other) = (_width, neighbour?._width);
    if (width == null || other == null) return _small;
    return clampDouble(width - other, _small, _round);
  }

  @override
  BorderRadius get value {
    Radius corner(double joint, double joined) =>
        Radius.circular(lerpDouble(_round, joined, joint)!);
    final top = corner(_joints.point, _small);
    final freeTop = corner(_joints.top, _free(_above));
    final bottom = corner(_joints.bottom, _small);
    final freeBottom = corner(_joints.bottom, _free(_below));
    return _isAtRight
        ? BorderRadius.only(
            topLeft: freeTop,
            topRight: top,
            bottomLeft: freeBottom,
            bottomRight: bottom,
          )
        : BorderRadius.only(
            topLeft: top,
            topRight: freeTop,
            bottomLeft: bottom,
            bottomRight: freeBottom,
          );
  }
}

/// How far a bubble belongs together with the ones above and below it, and how
/// far it points to its writer, each from 0 to 1. With the light of its service,
/// if it has one, because that comes and goes in the same way.
@immutable
final class _Joints {
  const _Joints(this.top, this.bottom, this.point, [this.light]);

  final double top, bottom, point;
  final AppWayLight? light;

  @override
  bool operator ==(Object other) =>
      other is _Joints &&
      top == other.top &&
      bottom == other.bottom &&
      point == other.point &&
      light == other.light;

  @override
  int get hashCode => Object.hash(top, bottom, point, light);
}

class _JointsTween extends Tween<_Joints> {
  _JointsTween({super.end});

  @override
  _Joints lerp(double t) => _Joints(
    lerpDouble(begin!.top, end!.top, t)!,
    lerpDouble(begin!.bottom, end!.bottom, t)!,
    lerpDouble(begin!.point, end!.point, t)!,
    AppWayLight.lerp(begin!.light, end!.light, t),
  );
}

/// Tells [shape] what it depends on: what is known when [child] is built, and
/// how wide it becomes. A neighbour that comes or goes changes the corners
/// little by little, and nothing else.
class AppShaped extends StatelessWidget {
  const AppShaped({
    super.key,
    required this.shape,
    required this.isMine,
    required this.joinsAbove,
    required this.joinsBelow,
    required this.isFirst,
    this.light,
    required this.child,
  });

  final AppBubbleShape shape;
  final bool isMine, joinsAbove, joinsBelow, isFirst;
  final AppWayLight? light;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return TweenAnimationBuilder(
      tween: _JointsTween(
        end: _Joints(
          joinsAbove ? 1 : 0,
          joinsBelow ? 1 : 0,
          joinsAbove || isFirst ? 1 : 0,
          light,
        ),
      ),
      duration: theme.duration(AppDurations.fast),
      child: child,
      builder: (context, joints, child) => _Shaped(
        shape: shape,
        joints: joints,
        round: theme.radius(AppRadii.xl).topLeft.x,
        small: theme.radius(AppRadii.xs).topLeft.x,
        isAtRight: isMine == (Directionality.of(context) == TextDirection.ltr),
        child: child,
      ),
    );
  }
}

class _Shaped extends SingleChildRenderObjectWidget {
  const _Shaped({
    required this.shape,
    required this.joints,
    required this.round,
    required this.small,
    required this.isAtRight,
    required super.child,
  });

  final AppBubbleShape shape;
  final _Joints joints;
  final double round, small;
  final bool isAtRight;

  void _set() {
    if (joints == shape._joints &&
        round == shape._round &&
        small == shape._small &&
        isAtRight == shape._isAtRight) {
      return;
    }
    shape
      .._joints = joints
      .._round = round
      .._small = small
      .._isAtRight = isAtRight
      ..notifyListeners();
  }

  @override
  RenderObject createRenderObject(BuildContext context) {
    _set();
    return _RenderShaped(shape);
  }

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      _set();
}

class _RenderShaped extends RenderProxyBox {
  _RenderShaped(this._shape);

  final AppBubbleShape _shape;

  /// All of a list is laid out before any of it is painted, so nobody ever sees
  /// corners that fit to another width.
  @override
  void performLayout() {
    super.performLayout();
    if (size.width == _shape._width) return;
    _shape
      .._width = size.width
      .._tell();
  }
}

/// The ground of a bubble in its shape, or the edge on it.
class AppShapePainter extends CustomPainter {
  AppShapePainter(
    this.corners, {
    this.color,
    this.border,
    this.light,
    this.lightWidth = AppWayLight.width,
  }) : super(repaint: corners);

  final ValueListenable<BorderRadius> corners;
  final Color? color;
  final BoxBorder? border;

  /// See [lightIn].
  final AppWayLight? light;
  final double lightWidth;

  /// The light of a message that has one now. One that comes or goes is only
  /// known to its shape; [light] says that it has one, and counts where the
  /// shape knows nothing of it.
  static AppWayLight? lightIn(
    ValueListenable<BorderRadius> corners,
    AppWayLight? light,
  ) => corners is AppLitShape ? corners.light : light;

  @override
  void paint(Canvas canvas, Size size) {
    final place = Offset.zero & size;
    final shape = corners.value;
    if (color case final color?) {
      canvas.drawRRect(shape.toRRect(place), Paint()..color = color);
    }
    if (lightWidth > 0) {
      lightIn(
        corners,
        light,
      )?.paint(canvas, shape.toRRect(place), width: lightWidth);
    }
    border?.paint(canvas, place, borderRadius: shape);
  }

  @override
  bool shouldRepaint(AppShapePainter old) =>
      corners != old.corners ||
      color != old.color ||
      border != old.border ||
      light != old.light ||
      lightWidth != old.lightWidth;
}

/// The light of a message without a bubble, behind what is drawn.
class AppFreeLightPainter extends CustomPainter {
  AppFreeLightPainter(this.corners, this.light) : super(repaint: corners);

  final ValueListenable<BorderRadius> corners;
  final AppWayLight? light;

  @override
  void paint(Canvas canvas, Size size) => AppShapePainter.lightIn(
    corners,
    light,
  )?.paintFree(canvas, Offset.zero & size);

  @override
  bool shouldRepaint(AppFreeLightPainter old) =>
      corners != old.corners || light != old.light;
}

/// Cuts what stands in a bubble, such as a picture, to its shape. Outside of it
/// nothing of that can be pressed either.
class AppShapeClipper extends CustomClipper<RRect> {
  AppShapeClipper(this.corners) : super(reclip: corners);

  final ValueListenable<BorderRadius> corners;

  @override
  RRect getClip(Size size) => corners.value.toRRect(Offset.zero & size);

  @override
  bool shouldReclip(AppShapeClipper old) => corners != old.corners;
}
