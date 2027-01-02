// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../tokens.g.dart';
import 'app_curled_fox.dart';

/// One moment of the strip of polar sky above the list of chats.
final class PolarPose {
  const PolarPose({
    required this.ceiling,
    required this.horizon,
    required this.rest,
    required this.open,
    required this.light,
    this.flare = 0,
    this.awake = 0,
    this.drift = 0,
    this.wave = 0,
    this.isStill = false,
    this.isPlain = false,
  });

  /// From the head of the screen down to the snow, and where the snow is once
  /// the strip is open.
  final double ceiling;
  final double horizon;
  final double rest;

  /// From 0 to 1, where letting go counts.
  final double open;

  /// How much of the sky is there, from 0 to 1.
  final double light;

  /// How much brighter the lights are than they would be.
  final double flare;

  /// Of the fox.
  final double awake;

  /// For how many seconds the lights have wandered by themselves.
  final double drift;

  /// How far the last light has run down over the snow, from 0 to 1.
  final double wave;

  /// The picture is finished from the beginning and only fades in.
  final bool isStill;

  /// Without a sky: a line and the fox.
  final bool isPlain;
}

/// Draws a strip of polar sky that ends on the snow: northern lights, and the
/// fox of the app behind the edge of the snow.
///
/// The snow is not drawn. It is the ground of the list, whatever that is, and
/// the sky ends there along the line of a hill. Above, it runs out into the
/// same ground. So there is no edge of a picture anywhere.
abstract final class PolarStrip {
  /// The fox, and how far it sits in the snow.
  static const fox = 68.0;
  static const _sunk = 3.0;

  /// The hill is so much higher in the middle than at its ends.
  static const _crest = 13.0;

  /// Over so much the sky runs out at its top.
  static const _run = 30.0;

  static void paint(
    Canvas canvas,
    Size size,
    PolarPose pose, {
    required bool isDark,
    required Color line,
  }) {
    final PolarPose(:ceiling, :horizon, :light) = pose;
    final high = horizon - ceiling;
    if (high > 0 && light > 0) {
      final crest = _crest * (high / 60).clamp(0.0, 1.0);
      final snow = _hill(size.width, horizon, crest);
      canvas
        ..save()
        ..clipPath(
          Path.from(snow)
            ..lineTo(size.width, ceiling)
            ..lineTo(0, ceiling)
            ..close(),
        );
      if (!pose.isPlain) {
        // A finished picture keeps its size, and the snow uncovers it.
        final foot = pose.isStill ? math.max(pose.rest, horizon) : horizon;
        final sky = Rect.fromLTRB(0, ceiling, size.width, foot);
        _paintSky(canvas, sky, pose, isDark: isDark);
        for (var i = 0; i < _curtains.length; i++) {
          _paintCurtain(canvas, sky, i, pose, isDark: isDark);
        }
      }
      // It stands where it is while the snow goes down in front of it, and goes
      // along with the snow beyond that.
      final ground = math.max(pose.rest, horizon) - _crest + _sunk;
      paintSign(
        canvas,
        Rect.fromLTWH(size.width / 2 - fox / 2, ground - fox, fox, fox),
        isDark: isDark,
        opacity: pose.isPlain
            ? 1
            : pose.isStill
            ? light * pose.open
            : light,
        awake: pose.awake,
        look: Offset(-4 + 5 * math.sin(pose.drift * 0.9), -7) * pose.awake,
      );
      canvas.restore();
      if (pose.isPlain) {
        canvas.drawPath(
          snow,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1
            ..color = line.withValues(alpha: line.a * pose.open * light),
        );
      }
    }
    if (pose.wave > 0 && pose.wave < 1 && !pose.isStill && !pose.isPlain) {
      _paintWave(canvas, size, pose, isDark: isDark);
    }
  }

  /// The line of the snow from the left to the right.
  static Path _hill(double width, double foot, double crest) => Path()
    ..moveTo(0, foot - crest * 0.25)
    ..cubicTo(
      width * 0.16,
      foot + crest * 0.1,
      width * 0.3,
      foot - crest,
      width * 0.5,
      foot - crest,
    )
    ..cubicTo(
      width * 0.7,
      foot - crest,
      width * 0.82,
      foot + crest * 0.05,
      width,
      foot - crest * 0.45,
    );

  // The sky.

  static double _soft(double from, double to, double at) {
    final x = ((at - from) / (to - from)).clamp(0.0, 1.0);
    return x * x * (3 - 2 * x);
  }

  static void _paintSky(
    Canvas canvas,
    Rect sky,
    PolarPose pose, {
    required bool isDark,
  }) {
    final colors = isDark ? AppSceneColors.dark : AppSceneColors.light;
    final there = pose.light * _soft(0, 0.5, pose.open);
    // Towards the snow it gets lighter at night, and deeper by day, so that the
    // white of the snow stands out.
    final high = colors.sky;
    final low = isDark ? colors.hillFar : colors.hillNear;
    final run = (_run / sky.height).clamp(0.05, 0.6);
    canvas.drawRect(
      sky,
      Paint()
        ..shader = Gradient.linear(
          sky.topCenter,
          sky.bottomCenter,
          [
            high.withValues(alpha: 0),
            high.withValues(alpha: 0.5 * there),
            high.withValues(alpha: there),
            Color.lerp(high, low, 0.25)!.withValues(alpha: there),
            Color.lerp(
              high,
              low,
              isDark ? 0.8 : 0.75,
            )!.withValues(alpha: there),
          ],
          [0, run * 0.5, run, math.max(run, 0.66), 1],
        ),
    );
    if (!isDark) return;
    final star = Paint();
    for (final (x, y, size, glow) in _stars) {
      final at = sky.top + y * (pose.rest - sky.top);
      if (at > sky.bottom) continue;
      star.color = AppSkyColors.dark.star.withValues(
        alpha: glow * there * _soft(0, 26, at - sky.top),
      );
      canvas.drawCircle(Offset(x * sky.width, at), size, star);
    }
  }

  static final _stars = [
    for (var i = 0; i < 46; i++)
      (
        (i * 0.6180339887) % 1,
        0.08 + 0.72 * ((i * 0.7548776662) % 1),
        0.5 + (i * 7 % 5) * 0.14,
        0.25 + (i * 3 % 7) * 0.08,
      ),
  ];

  // The lights.

  /// From where of the pull on each curtain comes, where it is whole, where its
  /// foot hangs and how high it is as parts of the sky, how it is folded, how
  /// fast it wanders and how bright it is.
  static const _curtains = [
    (
      from: 0.04,
      to: 0.55,
      foot: 0.80,
      high: 0.62,
      folds: 1.15,
      wide: 0.07,
      start: 0.4,
      pace: 0.55,
      bright: 1.0,
    ),
    (
      from: 0.32,
      to: 0.82,
      foot: 0.60,
      high: 0.56,
      folds: 1.7,
      wide: 0.048,
      start: 2.6,
      pace: -0.42,
      bright: 0.85,
    ),
    (
      from: 0.58,
      to: 1.0,
      foot: 0.46,
      high: 0.46,
      folds: 2.3,
      wide: 0.036,
      start: 4.4,
      pace: 0.34,
      bright: 0.75,
    ),
  ];

  /// At which ways from the head of a curtain to its foot it is drawn, in which
  /// of its colours, and how much of it is there.
  static const _rows = [
    (0.0, 0, 0.0),
    (0.22, 0, 0.16),
    (0.45, 1, 0.34),
    (0.66, 1, 0.56),
    (0.82, 2, 0.8),
    (0.92, 2, 1.0),
    (0.97, 2, 0.62),
    (1.0, 2, 0.0),
  ];

  static const _columns = 120;

  static final _corners = () {
    final rows = _rows.length;
    return Uint16List.fromList([
      for (var x = 0; x < _columns; x++)
        for (var y = 0; y < rows - 1; y++) ...[
          x * rows + y,
          x * rows + y + 1,
          (x + 1) * rows + y,
          x * rows + y + 1,
          (x + 1) * rows + y,
          (x + 1) * rows + y + 1,
        ],
    ]);
  }();

  /// Used again for every frame: what is drawn has been copied by then.
  static final _places = Float32List((_columns + 1) * _rows.length * 2);
  static final _tones = Int32List((_columns + 1) * _rows.length);

  /// The colours of each curtain: its head, its middle and its foot.
  static final _night = [
    for (final (head, middle, foot) in [
      (
        AppSkyColors.dark.auroraMid,
        AppSkyColors.dark.auroraLow,
        AppSkyColors.dark.auroraFoot,
      ),
      (
        AppSkyColors.dark.auroraHigh,
        AppSkyColors.dark.auroraMid,
        AppSkyColors.dark.auroraLow,
      ),
      (
        AppSkyColors.dark.auroraHigh,
        AppSkyColors.dark.auroraHigh,
        AppSkyColors.dark.auroraMid,
      ),
    ])
      [
        for (final color in [head, middle, foot]) color.toARGB32() & 0xFFFFFF,
      ],
  ];
  static final _day = _night;

  static void _paintCurtain(
    Canvas canvas,
    Rect sky,
    int number,
    PolarPose pose, {
    required bool isDark,
  }) {
    final one = _curtains[number];
    final grown = _soft(one.from, one.to, pose.open);
    final strength =
        grown *
        pose.light *
        one.bright *
        (isDark ? 0.62 : 0.5) *
        (1 + 0.75 * pose.flare);
    if (strength <= 0.004) return;
    final colors = (isDark ? _night : _day)[number];
    // The finger moves them as long as it pulls, and the time after that.
    final t = one.start + one.pace * (pose.open * 1.6 + pose.drift);
    final rise = one.high * (0.55 + 0.45 * grown) * (1 + 0.14 * pose.flare);
    var place = 0;
    var tone = 0;
    for (var column = 0; column <= _columns; column++) {
      final s = column / _columns;
      final a = s * 2 * math.pi * one.folds;
      final x =
          -0.12 +
          1.24 * s +
          one.wide * math.sin(a * 1.35 + t) +
          0.01 * math.sin(a * 2.9 - t * 1.3);
      final foot =
          one.foot +
          0.085 * math.sin(a * 0.9 + t * 0.8 + 1) +
          0.05 * math.cos(a * 1.35 + t);
      final rays =
          0.5 + 0.5 * math.sin(s * 83 + t * 1.9) * math.sin(s * 29 - t * 1.1);
      final fold = 0.5 + 0.5 * math.sin(a * 1.1 - t * 0.7 + number);
      final height = rise * (0.62 + 0.28 * fold + 0.2 * rays);
      // Where the ribbon is gathered more of it is seen at once. It never turns
      // back on itself: that would end in a hard line.
      final gathered =
          1 +
          one.wide /
              1.24 *
              (1.35 * 2 * math.pi * one.folds) *
              math.cos(a * 1.35 + t);
      final bright =
          strength *
          (0.28 + 0.3 * fold + 0.42 * rays * rays) *
          (0.55 + 0.5 / gathered);
      // Its head leans a little, each part its own way, as seen from below.
      final lean = 0.028 * math.sin(a * 0.8 - t * 0.6 + number);
      for (final (way, color, part) in _rows) {
        final y = foot - height * (1 - way);
        _places[place++] = sky.left + (x + lean * (1 - way)) * sky.width;
        _places[place++] = sky.top + y * sky.height;
        // Nothing of them is cut at the top.
        final alpha = bright * part * _soft(0, 0.2, y);
        _tones[tone++] =
            (alpha.clamp(0.0, 1.0) * 255).round() << 24 | colors[color];
      }
    }
    final vertices = Vertices.raw(
      VertexMode.triangles,
      _places,
      colors: _tones,
      indices: _corners,
    );
    canvas.drawVertices(vertices, BlendMode.dst, Paint());
    vertices.dispose();
  }

  /// So far the last light runs down over the snow.
  static const reach = 260.0;

  /// What is left of the lights goes down over the snow, as a soft band that
  /// gets wider and fainter.
  static void _paintWave(
    Canvas canvas,
    Size size,
    PolarPose pose, {
    required bool isDark,
  }) {
    final way = 1 - math.pow(1 - pose.wave, 2).toDouble();
    final strength =
        (isDark ? 0.24 : 0.26) *
        _soft(0, 0.18, pose.wave) *
        (1 - _soft(0.35, 1, pose.wave));
    if (strength <= 0.004) return;
    final middle = pose.rest + reach * way;
    final half = 46 + 60 * way;
    const parts = [0.0, 0.35, 0.8, 1.0, 0.8, 0.35, 0.0];
    final colors = [_night[0][2], _night[0][1], _night[1][1]];
    const columns = 24;
    final places = Float32List((columns + 1) * parts.length * 2);
    final tones = Int32List((columns + 1) * parts.length);
    final corners = Uint16List(columns * (parts.length - 1) * 6);
    var place = 0;
    var tone = 0;
    var corner = 0;
    for (var column = 0; column <= columns; column++) {
      final s = column / columns;
      final bend = 16 * math.sin(s * 5 + pose.drift + 1);
      final side = 0.55 + 0.45 * math.sin(s * math.pi);
      for (final (row, part) in parts.indexed) {
        places[place++] = s * size.width;
        places[place++] =
            middle + bend + half * (2 * row / (parts.length - 1) - 1);
        final color = colors[row < 2 ? 2 : (row < 4 ? 1 : 0)];
        tones[tone++] = (strength * side * part * 255).round() << 24 | color;
        if (column == 0 || row == 0) continue;
        final here = column * parts.length + row;
        final before = here - parts.length;
        for (final at in [
          before - 1,
          before,
          here - 1,
          before,
          here - 1,
          here,
        ]) {
          corners[corner++] = at;
        }
      }
    }
    final vertices = Vertices.raw(
      VertexMode.triangles,
      places,
      colors: tones,
      indices: corners,
    );
    canvas
      ..save()
      ..clipRect(Rect.fromLTRB(0, pose.horizon, size.width, size.height))
      ..drawVertices(vertices, BlendMode.dst, Paint())
      ..restore();
    vertices.dispose();
  }
}
