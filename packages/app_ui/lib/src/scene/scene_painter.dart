// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/animation.dart' show Cubic, Curves;

import '../tokens.g.dart';
import 'scene_shape.dart';
import 'scenes.g.dart';

/// Which part of a scene is seen: [x] and [y] of the drawing are in the upper
/// left corner, and one unit of it is [scale] pixels.
typedef SceneCamera = ({double x, double y, double scale});

/// Everything about the landscape that can change, at one moment.
final class ScenePose {
  const ScenePose({
    required this.awake,
    required this.asleep,
    this.lanes = const [0, 0, 0, 0],
    this.glow = 0,
    this.morning = 0,
    this.sleep = 0,
    this.lids = 0,
    this.turn = 0,
    this.nod = 0,
    this.look = Offset.zero,
    this.ear = 0,
  });

  final SceneCamera awake, asleep;

  /// How far each lane of the tail has its colour, from 0 to 1.
  final List<double> lanes;

  /// The northern lights, only at night.
  final double glow;

  /// The sun behind the hills, only by day.
  final double morning;

  /// From the fox that is awake to the one that sleeps.
  final double sleep;

  /// 1 has the eyes closed.
  final double lids;

  /// Of the head, in degrees.
  final double turn;

  /// How far the head comes down, and where the eyes look, in its own units.
  final double nod;
  final Offset look;

  /// Of the near ear, in degrees.
  final double ear;
}

/// Draws the scenes of `brand/scenes` in the colours of the day or the night.
///
/// What stands still is recorded once. So a frame costs the same few calls
/// wherever the camera is, and every edge is sharp at every size.
final class ScenePainter {
  ScenePainter._({required this.isDark})
    : _colors = isDark ? AppSceneColors.dark : AppSceneColors.light,
      _sky = isDark ? AppSkyColors.dark : AppSkyColors.light;

  static final _day = ScenePainter._(isDark: false);
  static final _night = ScenePainter._(isDark: true);

  static ScenePainter of({required bool isDark}) => isDark ? _night : _day;

  final bool isDark;
  final AppSceneColors _colors;
  final AppSkyColors _sky;

  late final Map<String, Color> _tones = _colors.byVariable;
  late final Picture _hills = _record(welcomeHills);
  late final Picture _shade = _record(welcomeShade);
  late final Picture _body = _record(welcomeBody);
  late final Picture _ear = _record(welcomeEar);
  late final Picture _head = _record(welcomeHead);
  late final Picture _eyes = _record(welcomeEyes);
  late final Picture _lids = _record(closedEyes);
  late final Picture _lockedSky = _record(lockedSky);
  late final Picture _locked = _record([...lockedHills, ...lockedFox]);

  static final List<PathMetric> _lanes = [
    for (final lane in welcomeLanes) lane.path.computeMetrics().single,
  ];

  /// The first lane goes on beyond the edge of the drawing. What is seen of it
  /// takes the time that the others take.
  static final double _seen =
      _lanes.first.length -
      (_lanes.first.getTangentForOffset(_lanes.first.length)!.position.dx -
          seenLaneEnd);
  static const _draw = Cubic(0.45, 0, 0.1, 1);

  /// The near ear turns around its foot.
  static const _earFoot = Offset(-160, -130);

  Picture _record(List<SceneShape> shapes) {
    final recorder = PictureRecorder();
    final canvas = Canvas(recorder);
    for (final shape in shapes) {
      if (shape.clips.isNotEmpty) {
        canvas.save();
        shape.clips.forEach(canvas.clipPath);
      }
      canvas.drawPath(shape.path, shape.paint(_tones));
      if (shape.clips.isNotEmpty) canvas.restore();
    }
    return recorder.endRecording();
  }

  void paint(Canvas canvas, Size size, ScenePose pose) {
    canvas
      ..save()
      ..clipRect(Offset.zero & size);
    if (pose.sleep < 1) _paintAwake(canvas, size, pose);
    if (pose.sleep > 0) {
      final isFading = pose.sleep < 1;
      if (isFading) canvas.saveLayer(null, _fade(pose.sleep));
      _paintAsleep(canvas, size, pose);
      if (isFading) canvas.restore();
    }
    canvas.restore();
  }

  /// For a layer that is laid over what is there.
  static Paint _fade(double alpha) =>
      Paint()..color = const Color(0xFF000000).withValues(alpha: alpha);

  void _place(Canvas canvas, SceneCamera at) => canvas
    ..save()
    ..scale(at.scale)
    ..translate(-at.x, -at.y);

  void _paintAwake(Canvas canvas, Size size, ScenePose pose) {
    final view = Offset(pose.awake.x, pose.awake.y) & (size / pose.awake.scale);
    canvas.drawColor(_colors.sky, BlendMode.srcOver);
    _place(canvas, pose.awake);
    if (isDark) {
      _paintStars(canvas, view);
      if (pose.glow > 0) {
        canvas.drawVertices(
          _curtain,
          BlendMode.modulate,
          Paint()..color = _white.withValues(alpha: pose.glow),
        );
      }
    } else if (pose.morning > 0) {
      _paintMorning(canvas, view, pose.morning);
    }
    canvas.drawPicture(_hills);
    for (var i = 3; i >= 0; i--) {
      canvas.drawPath(
        welcomeLanes[i].path,
        welcomeLanes[i].paint(_tones)
          ..strokeCap = StrokeCap.butt
          ..color = _sky.laneRest,
      );
    }
    for (var i = 3; i >= 0; i--) {
      _paintLane(canvas, i, pose.lanes[i]);
    }
    canvas
      ..drawPicture(_shade)
      ..drawPicture(_body)
      ..translate(headFrame.x, headFrame.y)
      ..rotate(headFrame.turn)
      ..scale(headFrame.scale)
      ..rotate(pose.turn * math.pi / 180)
      ..translate(0, pose.nod);
    canvas
      ..save()
      ..translate(_earFoot.dx, _earFoot.dy)
      ..rotate(pose.ear * math.pi / 180)
      ..translate(-_earFoot.dx, -_earFoot.dy)
      ..drawPicture(_ear)
      ..restore()
      ..drawPicture(_head);
    final open = 1 - pose.lids;
    if (open > 0) {
      canvas
        ..save()
        ..translate(pose.look.dx, pose.look.dy);
      _paintAt(canvas, _eyes, open, _eyeRoom);
      canvas.restore();
    }
    if (pose.lids > 0) _paintAt(canvas, _lids, pose.lids, _eyeRoom);
    canvas.restore();
  }

  /// To the right of the moon in the drawing, with some air.
  static final double _moonEnd = lockedSky.first.path.getBounds().right + 24;

  /// Around both eyes, with everywhere they can look.
  static const _eyeRoom = Rect.fromLTRB(-200, -40, 200, 100);
  static const _white = Color(0xFFFFFFFF);

  void _paintAt(Canvas canvas, Picture picture, double alpha, Rect room) {
    if (alpha < 1) canvas.saveLayer(room, _fade(alpha));
    canvas.drawPicture(picture);
    if (alpha < 1) canvas.restore();
  }

  void _paintLane(Canvas canvas, int i, double drawn) {
    if (drawn <= 0) return;
    final lane = welcomeLanes[i];
    final metric = _lanes[i];
    final paint = lane.paint(_tones)..strokeCap = StrokeCap.butt;
    if (drawn >= 1) return canvas.drawPath(lane.path, paint);
    final way = _draw.transform(drawn);
    var end = metric.length * way;
    if (i == 0) {
      final beyond = metric.length - _seen;
      end = _seen * way + beyond * math.pow(way, 12);
    }
    canvas.drawPath(metric.extractPath(0, end), paint);
  }

  void _paintAsleep(Canvas canvas, Size size, ScenePose pose) {
    canvas.drawColor(_colors.sky, BlendMode.srcOver);
    _place(canvas, pose.asleep);
    if (isDark) {
      _paintStars(
        canvas,
        Offset(pose.asleep.x, pose.asleep.y) & (size / pose.asleep.scale),
      );
    }
    // On a narrow screen the moon moves in, so that no edge cuts it.
    final right = pose.asleep.x + size.width / pose.asleep.scale;
    canvas
      ..save()
      ..translate(math.min(0, right - _moonEnd), 0)
      ..drawPicture(_lockedSky)
      ..restore()
      ..drawPicture(_locked)
      ..restore();
  }

  // The sky.

  static final List<(Offset, double, double)> _stars = [
    for (var i = 0; i < 1066; i++)
      (
        Offset((i * 197.3) % 6000 - 2400, (i * 83.7) % 1420 - 980),
        1 + (i * 7 % 5) * 0.35,
        (0.3 + (i * 3 % 7) * 0.1) * 0.85,
      ),
  ];

  void _paintStars(Canvas canvas, Rect view) {
    final paint = Paint();
    for (final (at, radius, alpha) in _stars) {
      if (!view.contains(at)) continue;
      paint.color = _sky.star.withValues(alpha: alpha);
      canvas.drawCircle(at, radius, paint);
    }
  }

  /// The northern lights as a mesh of narrow strips whose colours run into each
  /// other. That is one call for the whole curtain and needs no blur.
  late final Vertices _curtain = () {
    const step = 10.4;
    const from = -216;
    const to = 361;
    final colors = [
      _sky.auroraHigh.withValues(alpha: 0),
      _sky.auroraMid.withValues(alpha: 0.55),
      _sky.auroraLow.withValues(alpha: 0.7),
      _sky.auroraFoot,
      _sky.auroraFoot.withValues(alpha: 0),
    ];
    const stops = [0.0, 0.35, 0.72, 0.93, 1.0];
    const columns = to - from + 1;
    final points = Float32List(columns * stops.length * 2);
    final tones = Int32List(columns * stops.length);
    final corners = Uint16List((columns - 1) * (stops.length - 1) * 6);
    var p = 0;
    var c = 0;
    for (var column = 0; column < columns; column++) {
      final i = column + from;
      final foot =
          330 + math.sin(i * 0.062) * 70 + math.sin(i * 0.021 + 1) * 60;
      final height = 230 + math.sin(i * 0.33) * 46 + math.sin(i * 0.9) * 34;
      final light =
          (0.42 + 0.4 * math.sin(i * 0.19).abs() + 0.12 * math.sin(i * 1.3))
              .clamp(0.0, 1.0);
      for (final (row, stop) in stops.indexed) {
        points[p * 2] = -150 + i * step;
        points[p * 2 + 1] = foot - height * (1 - stop);
        final color = colors[row];
        tones[p] = color.withValues(alpha: color.a * light).toARGB32();
        if (column > 0 && row > 0) {
          final before = p - stops.length;
          for (final corner in [before - 1, before, p - 1, before, p - 1, p]) {
            corners[c++] = corner;
          }
        }
        p++;
      }
    }
    return Vertices.raw(
      VertexMode.triangles,
      points,
      colors: tones,
      indices: corners,
    );
  }();

  late final Shader _dawn = Gradient.linear(
    const Offset(0, -300),
    const Offset(0, 800),
    [_colors.sun.withValues(alpha: 0), _colors.sun],
    const [0.1, 0.8],
  );

  void _paintMorning(Canvas canvas, Rect view, double morning) {
    final rise = 150 * (1 - Curves.easeOutCubic.transform(morning));
    canvas
      ..save()
      ..translate(0, rise)
      ..drawRect(
        Rect.fromLTRB(view.left, -300, view.right, 900),
        Paint()
          ..shader = _dawn
          ..color = _white.withValues(alpha: morning),
      )
      ..drawCircle(
        const Offset(830, 430),
        62,
        Paint()..color = _sky.sunDisc.withValues(alpha: morning),
      )
      ..restore();
  }
}
