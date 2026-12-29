// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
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

/// The thing itself that somebody went to: it lifts a little, and northern
/// lights run around it once in its own shape, drift on and fade. Without
/// motion they are there at once and only fade.
class AppLit extends StatelessWidget {
  const AppLit({super.key, required this.corners, required this.child});

  /// The shape of [child] when it is painted. Null follows what is drawn in it,
  /// as with a sticker.
  final ValueListenable<BorderRadius>? corners;
  final Widget child;

  /// The highest it lifts, as a share and in pixels at its longer side.
  static const _lift = 0.035;
  static const _mostLift = 10.0;

  // The parts of the whole time: until then it lifts, until then it is back, and
  // from then on the ring fades.
  static const _up = 0.18;
  static const _down = 0.45;
  static const _fades = 0.62;

  /// Until then the light has run around it.
  static const _round = 0.5;

  static double _liftAt(double t) => t <= _up
      ? Curves.easeOutCubic.transform(t / _up)
      : t < _down
      ? 1 - Curves.easeInOutCubic.transform((t - _up) / (_down - _up))
      : 0;

  static double _ringAt(double t) => t > _fades
      ? 1 - Curves.easeOut.transform((t - _fades) / (1 - _fades))
      : 1;

  /// How much of the way around it the light has gone.
  static double _wayAt(double t) =>
      t < _round ? Curves.easeInOutSine.transform(t / _round) : 1;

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
      corners: corners,
      colors: theme.isDark
          ? AppAuroraColors.darkRing
          : AppAuroraColors.lightRing,
      isStill: theme.reduceMotion,
      child: child,
    );
  }
}

class _Lit extends SingleChildRenderObjectWidget {
  const _Lit({
    required this.light,
    required this.corners,
    required this.colors,
    required this.isStill,
    required super.child,
  });

  final Animation<double>? light;
  final ValueListenable<BorderRadius>? corners;
  final List<Color> colors;
  final bool isStill;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderLit(light, corners, colors, isStill: isStill);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderLit)
        ..light = light
        ..corners = corners
        ..colors = colors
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
  _RenderLit(
    this._light,
    this._corners,
    this._colors, {
    required this._isStill,
  });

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

  /// Asked at each step of the light, so nobody has to listen.
  ValueListenable<BorderRadius>? _corners;
  set corners(ValueListenable<BorderRadius>? value) {
    if (value == _corners) return;
    _corners = value;
    markNeedsPaint();
  }

  List<Color> _colors;
  set colors(List<Color> value) {
    if (value == _colors) return;
    _colors = value;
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

  /// The line around it, from here to there, and how far it is soft.
  static const _line = 2.0, _lineEnd = 3.6, _soft = 1.0;

  /// The same around what has no edge of its own.
  static const _outlineWidth = 3.0, _outlineGlow = 11.0;

  /// The curtains outside the line: how much of their light is left on their way
  /// to the end, in place of a blur, which costs a phone far more.
  static const _falls = [(0.0, 1.0), (0.22, 0.6), (0.5, 0.25), (1.0, 0.0)];

  /// Points across the light, and at each corner.
  static const _across = 6, _bends = 8;

  /// The way around it as it was last painted. It stays while the light runs.
  RRect? _shape;
  late _Way _way;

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
    final glow = _Glow(
      _colors,
      strength: AppLit._ringAt(t),
      way: _isStill ? 1 : AppLit._wayAt(t),
      drift: _isStill ? 0 : t,
    );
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
        if (corners == null) _outline(context, offset, glow);
        super.paint(context, offset);
        if (corners != null) {
          final shape = corners.value.toRRect(Offset.zero & size).scaleRadii();
          if (shape != _shape) _way = _Way(_shape = shape);
          _ring(context.canvas, offset, glow);
        }
      },
      oldLayer: layer as TransformLayer?,
    );
  }

  /// Around the shape and never on it: the words stay as they are. All of it is
  /// one mesh with a colour at each point.
  void _ring(Canvas canvas, Offset offset, _Glow glow) {
    final _Way(:points, :length, :edges) = _way;
    final places = Float32List(points.length * _across * 2);
    final colors = Int32List(points.length * _across);
    var i = 0;
    for (final point in points) {
      final share = point.at / length;
      final (:light, :head, :height, :strength) = glow.at(share, length);
      final color = glow.colorAt(share, head);
      void put(double distance, double alpha) {
        places[2 * i] = offset.dx + point.place.dx + point.out.dx * distance;
        places[2 * i + 1] =
            offset.dy + point.place.dy + point.out.dy * distance;
        colors[i++] = color | (alpha * light * 255).round() << 24;
      }

      final end = _lineEnd + 1.5 * head;
      put(_line - _soft, 0);
      put(_line, 1);
      put(end, 1);
      for (final (way, left) in _falls.skip(1)) {
        put(end + _soft + height * way, strength * left);
      }
    }
    final mesh = ui.Vertices.raw(
      VertexMode.triangles,
      places,
      colors: colors,
      indices: edges,
    );
    canvas.drawVertices(mesh, BlendMode.dst, Paint());
    mesh.dispose();
  }

  /// The child itself, wider and in the lights, below the child. It can move, so
  /// this is a picture of now.
  void _outline(PaintingContext context, Offset offset, _Glow glow) {
    final place = Offset.zero & size;
    final layer = OffsetLayer();
    final inner = PaintingContext(layer, place);
    super.paint(inner, Offset.zero);
    // ignore: invalid_use_of_protected_member, as RenderSnapshot does it
    inner.stopRecordingIfNeeded();
    final image = layer.toImageSync(place, pixelRatio: _sharp);
    layer.dispose();
    final canvas = context.canvas;
    final area = offset & size;
    const steps = 32;
    final length = 2 * (size.width + size.height);
    final lights = ui.Gradient.sweep(
      area.center,
      [
        for (var i = 0; i <= steps; i++)
          switch (glow.at(i / steps, length)) {
            final at => Color(
              glow.colorAt(i / steps, at.head) | (at.light * 255).round() << 24,
            ),
          },
      ],
      [for (var i = 0; i <= steps; i++) i / steps],
      TileMode.clamp,
      0,
      2 * math.pi,
      // It begins at the top.
      (Matrix4.identity()
            ..translateByDouble(area.center.dx, area.center.dy, 0, 1)
            ..rotateZ(-math.pi / 2)
            ..translateByDouble(-area.center.dx, -area.center.dy, 0, 1))
          .storage,
    );
    for (final (filter, alpha) in [
      (ui.ImageFilter.blur(sigmaX: _outlineGlow, sigmaY: _outlineGlow), 0.6),
      (
        ui.ImageFilter.dilate(radiusX: _outlineWidth, radiusY: _outlineWidth),
        1.0,
      ),
    ]) {
      canvas
        ..saveLayer(
          area.inflate(3 * _outlineGlow),
          Paint()
            ..imageFilter = filter
            ..color = Color.fromRGBO(0, 0, 0, alpha),
        )
        ..drawImageRect(
          image,
          Offset.zero & Size(image.width + 0.0, image.height + 0.0),
          area,
          Paint(),
        )
        ..drawRect(
          // Lifted, its edge can lie within a pixel, which must not keep any of
          // the colours of the child.
          area.inflate(1),
          Paint()
            ..shader = lights
            ..blendMode = BlendMode.srcIn,
        )
        ..restore();
    }
    image.dispose();
  }

  /// Pixels of that picture for each of the screen's points.
  static const _sharp = 2.0;
}

typedef _Point = ({Offset place, Offset out, double at});

/// The way around a shape, clockwise from the middle of its top and back there.
class _Way {
  _Way(RRect shape) {
    final straight = math.max(
      8.0,
      (shape.width + shape.height) * 2 / _mostPoints,
    );
    var at = 0.0;
    Offset? last;
    void go(Offset to, Offset out) {
      if (last case final from?) at += (to - from).distance;
      last = to;
      points.add((place: to, out: out, at: at));
    }

    void line(Offset from, Offset to, Offset out) {
      final steps = ((to - from).distance / straight).ceil();
      for (var i = 1; i < steps; i++) {
        go(Offset.lerp(from, to, i / steps)!, out);
      }
    }

    void corner(Offset middle, double radius, double start) {
      for (var i = 0; i <= _RenderLit._bends; i++) {
        final out = Offset.fromDirection(
          start + math.pi / 2 * i / _RenderLit._bends,
        );
        // Counted at the light, so that a sharp corner has a length as well.
        at += i == 0 ? 0 : math.pi / 2 * _RenderLit._line / _RenderLit._bends;
        go(middle + out * radius, out);
      }
    }

    final RRect(:left, :top, :right, :bottom) = shape;
    final topLeft = shape.tlRadiusX, topRight = shape.trRadiusX;
    final bottomLeft = shape.blRadiusX, bottomRight = shape.brRadiusX;
    const up = Offset(0, -1), down = Offset(0, 1);
    final begin = Offset((left + topLeft + right - topRight) / 2, top);
    go(begin, up);
    line(begin, Offset(right - topRight, top), up);
    corner(Offset(right - topRight, top + topRight), topRight, -math.pi / 2);
    line(
      Offset(right, top + topRight),
      Offset(right, bottom - bottomRight),
      const Offset(1, 0),
    );
    corner(Offset(right - bottomRight, bottom - bottomRight), bottomRight, 0);
    line(
      Offset(right - bottomRight, bottom),
      Offset(left + bottomLeft, bottom),
      down,
    );
    corner(
      Offset(left + bottomLeft, bottom - bottomLeft),
      bottomLeft,
      math.pi / 2,
    );
    line(
      Offset(left, bottom - bottomLeft),
      Offset(left, top + topLeft),
      const Offset(-1, 0),
    );
    corner(Offset(left + topLeft, top + topLeft), topLeft, math.pi);
    line(Offset(left + topLeft, top), begin, up);
    go(begin, up);
    length = at;

    const across = _RenderLit._across;
    edges = Uint16List((points.length - 1) * (across - 1) * 6);
    var n = 0;
    for (var i = 0; i < points.length - 1; i++) {
      for (var j = 0; j < across - 1; j++) {
        final a = i * across + j, b = a + across;
        for (final corner in [a, b, a + 1, b, b + 1, a + 1]) {
          edges[n++] = corner;
        }
      }
    }
  }

  /// A message can be higher than the screen.
  static const _mostPoints = 600;

  final points = <_Point>[];
  late final double length;

  /// The triangles between them.
  late final Uint16List edges;
}

/// The northern lights at one moment. Shares are those of the way around, and
/// everything is the same at 0 and at 1, so nobody sees where it closes.
class _Glow {
  _Glow(
    this._colors, {
    required this._strength,
    required this._way,
    required this._drift,
  });

  final List<Color> _colors;
  final double _strength;

  /// How far the light has run, and how much of the whole time is over.
  final double _way, _drift;

  /// How far the head of the light reaches back, and how soft its front and
  /// the place where it began are.
  static const _head = 90.0, _front = 22.0, _began = 70.0;

  /// The lowest curtain, and how much higher the highest is.
  static const _low = 9.0, _more = 17.0;

  static double _step(double x) {
    final at = x.clamp(0.0, 1.0);
    return at * at * (3 - 2 * at);
  }

  static double _wave(double at) => 0.5 + 0.5 * math.sin(at);

  /// The colours go there and back, so that each one meets one like itself.
  int colorAt(double share, double head) {
    final at = (share + _drift * 0.18) % 1;
    final place = (1 - (2 * at - 1).abs()) * (_colors.length - 1);
    final i = math.min(place.floor(), _colors.length - 2);
    final color = Color.lerp(_colors[i], _colors[i + 1], place - i)!;
    int part(double value) =>
        ((value + (1 - value) * head * _bright) * 255).round();
    return part(color.r) << 16 | part(color.g) << 8 | part(color.b);
  }

  /// How far the head goes towards white.
  static const _bright = 0.4;

  ({double light, double head, double height, double strength}) at(
    double share,
    double length,
  ) {
    final x = share * 2 * math.pi;
    final turn = _drift * math.pi;
    // Whole waves only. A longer way has more of them.
    final wide = _wave(math.max(2, (length / 260).round()) * x + 0.6 + turn);
    final other = _wave(math.max(3, (length / 150).round()) * x + 4 - turn);
    final rays = _wave(math.max(7, (length / 38).round()) * x + 2 * turn);
    final curtain = wide * (0.45 + 0.55 * other);

    var light = _strength;
    var head = 0.0, curtains = 1.0;
    if (_way < 1) {
      // It runs on a little past the place where it began, which was soft until
      // then.
      final behind = _way * (length + _front + _began) - share * length;
      double lit(double soft) => math.max(
        _step(behind / soft) * _step(share * length / _began),
        _step((behind - length) / soft),
      );
      light *= lit(_front);
      // The curtains rise behind the front.
      curtains = lit(_began);
      head =
          math.exp(-math.pow(math.max(0, behind - _front) / _head, 2)) *
          _step(_way / 0.08) *
          (1 - _step((_way - 0.8) / 0.2));
    }
    return (
      light: light,
      head: head,
      height:
          curtains *
          (_low + _more * curtain * (0.75 + 0.25 * rays) + 13 * head),
      strength:
          curtains * (0.34 + 0.34 * curtain * (0.6 + 0.4 * rays) + 0.25 * head),
    );
  }
}
