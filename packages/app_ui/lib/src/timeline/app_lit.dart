// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// Lights up what is below for a moment, whenever [shows] becomes another
/// number. It has no look of its own: an [AppLit] below it has.
class AppLightUp extends StatefulWidget {
  const AppLightUp({
    super.key,
    required this.shows,
    this.onDone,
    required this.child,
  });

  /// Null while nobody has asked for it.
  final int? shows;

  /// The light is out, or the place has gone.
  final VoidCallback? onDone;
  final Widget child;

  @override
  State<AppLightUp> createState() => _AppLightUpState();
}

class _AppLightUpState extends State<AppLightUp>
    with SingleTickerProviderStateMixin {
  /// Most messages are never looked for, and have none.
  AnimationController? _light;

  @override
  void initState() {
    super.initState();
    if (widget.shows != null) _begin();
  }

  @override
  void didUpdateWidget(AppLightUp old) {
    super.didUpdateWidget(old);
    if (old.shows == widget.shows) return;
    // Somebody went on to another one.
    widget.shows == null ? _light?.value = 1 : _begin();
  }

  void _begin() {
    _light ??= AnimationController(vsync: this, duration: AppDurations.lit)
      ..addStatusListener((status) {
        if (status.isCompleted) widget.onDone?.call();
      });
    unawaited(_light!.forward(from: 0));
  }

  @override
  void dispose() {
    if (_light?.isAnimating ?? false) widget.onDone?.call();
    _light?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _Light(light: _light, child: widget.child);
}

class _Light extends InheritedWidget {
  const _Light({required this.light, required super.child});

  final Animation<double>? light;

  @override
  bool updateShouldNotify(_Light old) => light != old.light;
}

/// The thing itself that somebody went to: it lifts a little and gets a ring of
/// light in its own shape, which fades. Without motion only the ring.
class AppLit extends StatelessWidget {
  const AppLit({super.key, required this.corners, required this.child});

  /// The shape of [child]. Null follows what is drawn in it, as with a sticker.
  final BorderRadiusGeometry? corners;
  final Widget child;

  /// The highest it lifts, as a share and in pixels at its longer side.
  static const _lift = 0.035;
  static const _mostLift = 10.0;

  // The parts of the whole time: until then it lifts, until then it is back, and
  // from then on the ring fades.
  static const _up = 0.18;
  static const _down = 0.45;
  static const _fades = 0.6;

  static double _liftAt(double t) => t <= _up
      ? Curves.easeOutCubic.transform(t / _up)
      : t < _down
      ? 1 - Curves.easeInOutCubic.transform((t - _up) / (_down - _up))
      : 0;

  static double _ringAt(double t, {required bool isStill}) => t > _fades
      ? 1 - Curves.easeOut.transform((t - _fades) / (1 - _fades))
      : t < _up && !isStill
      ? Curves.easeOut.transform(t / _up)
      : 1;

  /// Whether it is lit now. The one who asks is built again when that changes.
  static Listenable? lightOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Light>()?.light;

  static bool isLit(Listenable? light) => switch (light) {
    final Animation<double> light => light.value < 1,
    _ => false,
  };

  @override
  Widget build(BuildContext context) {
    final theme = AppTheme.of(context);
    return _Lit(
      light: context.dependOnInheritedWidgetOfExactType<_Light>()?.light,
      corners: corners?.resolve(Directionality.of(context)),
      color: theme.colors.news,
      isStill: theme.reduceMotion,
      child: child,
    );
  }
}

class _Lit extends SingleChildRenderObjectWidget {
  const _Lit({
    required this.light,
    required this.corners,
    required this.color,
    required this.isStill,
    required super.child,
  });

  final Animation<double>? light;
  final BorderRadius? corners;
  final Color color;
  final bool isStill;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderLit(light, corners, color, isStill: isStill);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderLit)
        ..light = light
        ..corners = corners
        ..color = color
        ..isStill = isStill;
}

/// What holds the things that can light up, such as the messages of a chat. It
/// paints those that are lit after all others, so that no neighbour covers the
/// light or what it lifts.
abstract interface class LitPlane implements RenderObject {
  /// [thing] is somewhere below. It can go without a word, and is not attached
  /// any more then.
  void setLit(RenderObject thing, {required bool isLit});
}

/// Only paints: neither the place nor the size of anything changes, and nothing
/// is built while it runs.
class _RenderLit extends RenderProxyBox {
  _RenderLit(this._light, this._corners, this._color, {required this._isStill});

  Animation<double>? _light;
  set light(Animation<double>? value) {
    if (value == _light) return;
    if (attached) _light?.removeListener(_onLight);
    _light = value;
    if (attached) _light?.addListener(_onLight);
    _onLight();
  }

  /// What the plane was told last.
  var _isLit = false;

  void _onLight() {
    markNeedsPaint();
    _tell();
  }

  void _tell() {
    final isLit = attached && AppLit.isLit(_light);
    if (isLit == _isLit) return;
    _isLit = isLit;
    for (var node = parent; node != null; node = node.parent) {
      if (node is LitPlane) node.setLit(this, isLit: isLit);
    }
  }

  BorderRadius? _corners;
  set corners(BorderRadius? value) {
    if (value == _corners) return;
    _corners = value;
    markNeedsPaint();
  }

  Color _color;
  set color(Color value) {
    if (value == _color) return;
    _color = value;
    markNeedsPaint();
  }

  bool _isStill;
  set isStill(bool value) {
    if (value == _isStill) return;
    _isStill = value;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _light?.addListener(_onLight);
    _tell();
  }

  @override
  void detach() {
    _light?.removeListener(_onLight);
    super.detach();
    _isLit = false;
  }

  static const _gap = 2.0;
  static const _width = 2.0;

  /// Around what has no edge of its own. There is no gap to it.
  static const _outlineWidth = 3.0;
  static const _glow = 13.0;
  static const _glowStrength = 0.48;

  @override
  void paint(PaintingContext context, Offset offset) {
    final t = _light?.value ?? 1;
    if (t >= 1 || child == null || size.isEmpty) {
      layer = null;
      return super.paint(context, offset);
    }
    final lift = _isStill
        ? 0.0
        : AppLit._liftAt(t) *
              math.min(AppLit._lift, AppLit._mostLift / size.longestSide);
    final strength = AppLit._ringAt(t, isStill: _isStill);
    final middle = size.center(Offset.zero);
    layer = context.pushTransform(
      needsCompositing,
      offset,
      Matrix4.identity()
        ..translateByDouble(middle.dx, middle.dy, 0, 1)
        ..scaleByDouble(1 + lift, 1 + lift, 1, 1)
        ..translateByDouble(-middle.dx, -middle.dy, 0, 1),
      (context, offset) {
        final corners = _corners;
        if (corners == null) _outline(context, offset, strength);
        super.paint(context, offset);
        if (corners != null) {
          _ring(
            context.canvas,
            corners.toRRect(offset & size).scaleRadii(),
            strength,
          );
        }
      },
      oldLayer: layer as TransformLayer?,
    );
  }

  /// Around [shape], and never on it: the words stay as they are.
  void _ring(Canvas canvas, RRect shape, double strength) {
    canvas
      ..save()
      ..clipPath(
        Path()
          ..fillType = PathFillType.evenOdd
          ..addRect(shape.outerRect.inflate(4 * _glow))
          ..addRRect(shape),
      )
      ..drawRRect(
        shape.inflate(_gap + _width),
        Paint()
          ..color = _color.withValues(alpha: _glowStrength * strength)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, _glow),
      )
      ..drawRRect(
        shape.inflate(_gap + _width / 2),
        Paint()
          ..color = _color.withValues(alpha: strength)
          ..style = PaintingStyle.stroke
          ..strokeWidth = _width,
      )
      ..restore();
  }

  /// The child itself, wider and in one colour, below the child. It can move, so
  /// this is a picture of now.
  void _outline(PaintingContext context, Offset offset, double strength) {
    final place = Offset.zero & size;
    final layer = OffsetLayer();
    final inner = PaintingContext(layer, place);
    super.paint(inner, Offset.zero);
    // ignore: invalid_use_of_protected_member, as RenderSnapshot does it
    inner.stopRecordingIfNeeded();
    final image = layer.toImageSync(place, pixelRatio: _sharp);
    layer.dispose();
    final canvas = context.canvas;
    for (final (filter, alpha) in [
      (ui.ImageFilter.blur(sigmaX: _glow, sigmaY: _glow), _glowStrength),
      (
        ui.ImageFilter.dilate(radiusX: _outlineWidth, radiusY: _outlineWidth),
        1.0,
      ),
    ]) {
      canvas
        ..saveLayer(
          (offset & size).inflate(4 * _glow),
          Paint()
            ..imageFilter = filter
            ..colorFilter = ColorFilter.mode(
              _color.withValues(alpha: alpha * strength),
              BlendMode.srcIn,
            ),
        )
        ..drawImageRect(
          image,
          Offset.zero & Size(image.width + 0.0, image.height + 0.0),
          offset & size,
          Paint(),
        )
        ..restore();
    }
    image.dispose();
  }

  /// Pixels of that picture for each of the screen's points.
  static const _sharp = 2.0;
}
