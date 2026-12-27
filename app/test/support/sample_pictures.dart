// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/pictures.dart';
import 'package:flutter/painting.dart' show HSLColor;

/// Invented landscapes, painted here. Nobody has to be asked for them.
enum Scene implements Painted { lake, dunes, forest, evening, snow }

/// What the story of the gallery needs besides.
enum StoryScene implements Painted { hut, hutByDay, bed }

/// Something that is painted here.
abstract interface class Painted {}

Future<Uint8List> paintedPng(Painted scene, int width, int height) async {
  final recorder = PictureRecorder();
  _paint(Canvas(recorder), Size(width.toDouble(), height.toDouble()), scene);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  final data = await image.toByteData(format: ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  return data!.buffer.asUint8List();
}

/// A picture as it is sent, with its preview and its colours.
typedef Sample = ({
  int width,
  int height,
  String? blurhash,
  Uint8List full,
  Uint8List? preview,
});

final _made = <(Painted, int, int), Sample>{};

/// Only with real time, see `WidgetTester.runAsync`.
Future<Sample> sample(Painted scene, int width, int height) async {
  final known = _made[(scene, width, height)];
  if (known != null) return known;
  final ready = await preparedPicture(
    await paintedPng(scene, width, height),
    name: 'sample.png',
  );
  final full = BytesBuilder();
  await ready.bytes.forEach(full.add);
  return _made[(scene, width, height)] = (
    width: ready.width!,
    height: ready.height!,
    blurhash: ready.blurhash,
    full: full.takeBytes(),
    preview: ready.preview?.bytes,
  );
}

/// How a message with [picture] describes it.
AttachmentContent described(
  Sample picture, {
  String name = 'picture.jpg',
  String caption = '',
  AttachmentKind kind = AttachmentKind.picture,
  Duration? duration,
  bool cameUnencrypted = false,
  int? size,
  bool? hasPreview,
}) => AttachmentContent(
  kind: kind,
  name: name,
  caption: caption,
  type: kind == AttachmentKind.picture ? 'image/jpeg' : 'video/mp4',
  size: size ?? picture.full.length,
  width: picture.width,
  height: picture.height,
  duration: duration,
  blurhash: picture.blurhash,
  hasPreview: hasPreview ?? picture.preview != null,
  cameUnencrypted: cameUnencrypted,
);

/// Two frames, black and white, each for 0.1 seconds.
Uint8List movingGif({int side = 16}) {
  final bytes = BytesBuilder()
    ..add('GIF89a'.codeUnits)
    ..add([side, 0, side, 0, 0x80, 0, 0])
    ..add([0x2F, 0x5D, 0x62, 0xF4, 0xC9, 0x8B]);
  for (final colour in [0, 1]) {
    bytes
      ..add([0x21, 0xF9, 4, 0, 10, 0, 0, 0])
      ..add([0x2C, 0, 0, 0, 0, side, 0, side, 0, 0, 2]);
    // Codes of three bits, begun anew after every second pixel so that they
    // never grow: clear, pixel, pixel.
    final codes = [
      for (var i = 0; i < side * side; i++) ...[if (i.isEven) 4, colour],
      5,
    ];
    final data = <int>[];
    var held = 0;
    var bits = 0;
    for (final code in codes) {
      held |= code << bits;
      bits += 3;
      while (bits >= 8) {
        data.add(held & 0xFF);
        held >>= 8;
        bits -= 8;
      }
    }
    if (bits > 0) data.add(held);
    for (var at = 0; at < data.length; at += 255) {
      final part = data.sublist(at, math.min(at + 255, data.length));
      bytes
        ..addByte(part.length)
        ..add(part);
    }
    bytes.addByte(0);
  }
  bytes.addByte(0x3B);
  return bytes.takeBytes();
}

Color _hsl(double hue, double saturation, double lightness) =>
    HSLColor.fromAHSL(1, hue, saturation, lightness).toColor();

void _paint(Canvas canvas, Size size, Painted scene) => switch (scene) {
  StoryScene.hut => _paintHut(canvas, size, isDay: false),
  StoryScene.hutByDay => _paintHut(canvas, size, isDay: true),
  StoryScene.bed => _paintBed(canvas, size),
  _ => _paintHills(canvas, size, scene as Scene),
};

Paint _plain(Color color) => Paint()..color = color;

Path _shape(List<Offset> corners) => Path()..addPolygon(corners, true);

/// A hut in the snow, after sunset with light in its windows.
void _paintHut(Canvas canvas, Size size, {required bool isDay}) {
  // Drawn 120 wide and 80 high, in the middle of what is there.
  final scale = math.max(size.width / 120, size.height / 80);
  canvas
    ..translate(size.width / 2, size.height / 2)
    ..scale(scale)
    ..translate(-60, -40)
    ..drawRect(
      const Rect.fromLTWH(0, 0, 120, 80),
      Paint()
        ..shader = Gradient.linear(
          Offset.zero,
          const Offset(0, 56),
          isDay
              ? [
                  _hsl(208, 0.62, 0.62),
                  _hsl(204, 0.62, 0.78),
                  _hsl(196, 0.5, 0.92),
                ]
              : [
                  _hsl(230, 0.45, 0.17),
                  _hsl(262, 0.32, 0.38),
                  _hsl(18, 0.68, 0.68),
                ],
          [0, 0.55, 1],
        ),
    );
  final chance = math.Random(7);
  for (var i = 0; i < (isDay ? 0 : 46); i++) {
    canvas.drawCircle(
      Offset(chance.nextDouble() * 120, chance.nextDouble() * 32),
      0.12 + chance.nextDouble() * 0.22,
      _plain(_hsl(45, 0.8, 0.94)),
    );
  }
  canvas
    ..drawPath(
      _shape(const [
        Offset(0, 48),
        Offset(20, 27),
        Offset(33, 41),
        Offset(52, 19),
        Offset(74, 42),
        Offset(92, 25),
        Offset(120, 47),
        Offset(120, 80),
        Offset(0, 80),
      ]),
      _plain(isDay ? _hsl(212, 0.32, 0.66) : _hsl(248, 0.24, 0.42)),
    )
    ..drawPath(
      _shape(const [
        Offset(52, 19),
        Offset(60, 27.4),
        Offset(55, 26),
        Offset(51, 29),
        Offset(47, 25),
      ]),
      _plain(_hsl(240, 0.38, 0.82)),
    )
    ..drawPath(
      _shape(const [
        Offset(92, 25),
        Offset(102, 32.8),
        Offset(96, 31),
        Offset(92, 34),
        Offset(86, 30.8),
      ]),
      _plain(_hsl(240, 0.38, 0.82)),
    );
  void ground(double left, double middle, double right, Color color) =>
      canvas.drawPath(
        Path()
          ..moveTo(0, left)
          ..quadraticBezierTo(60, middle, 120, right)
          ..lineTo(120, 80)
          ..lineTo(0, 80)
          ..close(),
        _plain(color),
      );
  void fir(double x, double foot, double height) {
    final wide = height * 0.3;
    canvas.drawRect(
      Rect.fromLTWH(x - height * 0.03, foot - 1, height * 0.06, height * 0.1),
      _plain(_hsl(250, 0.25, 0.14)),
    );
    for (var i = 0; i < 3; i++) {
      final top = foot - height + i * height * 0.24;
      final half = wide * (0.55 + i * 0.225);
      final low = top + height * 0.46;
      canvas
        ..drawPath(
          _shape([
            Offset(x, top),
            Offset(x + half, low),
            Offset(x - half, low),
          ]),
          _plain(_hsl(222, 0.32, 0.2 + i * 0.015)),
        )
        ..drawPath(
          _shape([
            Offset(x, top),
            Offset(x + half * 0.42, top + height * 0.19),
            Offset(x, top + height * 0.14),
            Offset(x - half * 0.42, top + height * 0.19),
          ]),
          _plain(_hsl(226, 0.5, 0.86)),
        );
    }
  }

  ground(52, 44, 50, isDay ? _hsl(210, 0.5, 0.88) : _hsl(232, 0.34, 0.66));
  for (final (x, foot, height) in const [
    (7.0, 54.0, 17.0),
    (17.0, 53.0, 22.0),
    (27.0, 53.0, 15.0),
    (94.0, 52.0, 18.0),
    (104.0, 53.0, 25.0),
    (115.0, 54.0, 19.0),
  ]) {
    fir(x, foot, height);
  }
  ground(61, 50, 58, isDay ? _hsl(210, 0.6, 0.96) : _hsl(228, 0.42, 0.8));
  // Smoke, the chimney, the walls, the snow on the roof.
  for (final (x, y, r) in const [
    (74.6, 28.0, 1.5),
    (76.4, 24.6, 2.1),
    (79.4, 20.8, 2.8),
  ]) {
    canvas.drawCircle(
      Offset(x, y),
      r,
      _plain(_hsl(250, 0.24, 0.8).withValues(alpha: 0.5)),
    );
  }
  canvas
    ..drawRect(const Rect.fromLTWH(72, 31, 4, 9), _plain(_hsl(12, 0.24, 0.3)))
    ..drawRect(
      const Rect.fromLTWH(45, 43, 34, 16),
      _plain(_hsl(20, 0.42, 0.26)),
    );
  for (var y = 46.0; y < 59; y += 3) {
    canvas.drawRect(
      Rect.fromLTWH(45, y, 34, 0.5),
      _plain(_hsl(18, 0.42, 0.19)),
    );
  }
  canvas
    ..drawPath(
      _shape(const [
        Offset(39, 45),
        Offset(49, 32.5),
        Offset(75, 32.5),
        Offset(85, 45),
      ]),
      _plain(_hsl(226, 0.55, 0.92)),
    )
    ..drawRect(
      const Rect.fromLTWH(41, 45, 42, 1.4),
      _plain(_hsl(20, 0.42, 0.18)),
    );
  final light = _plain(isDay ? _hsl(204, 0.4, 0.78) : _hsl(42, 0.98, 0.7));
  final frame = _plain(_hsl(18, 0.42, 0.18));
  for (final x in const [49.0, 69.0]) {
    canvas
      ..drawRect(Rect.fromLTWH(x - 0.6, 48.4, 7.2, 6.2), frame)
      ..drawRect(Rect.fromLTWH(x, 49, 6, 5), light)
      ..drawRect(Rect.fromLTWH(x + 2.75, 49, 0.5, 5), frame)
      ..drawRect(Rect.fromLTWH(x, 51.2, 6, 0.5), frame);
  }
  canvas
    ..drawRect(const Rect.fromLTWH(59, 48.5, 6, 10.5), frame)
    ..drawRect(const Rect.fromLTWH(60.4, 50, 3.2, 3), light)
    // The light that falls out, and the way to the door.
    ..drawPath(
      _shape(const [
        Offset(47, 59),
        Offset(77, 59),
        Offset(87, 67),
        Offset(37, 67),
      ]),
      Paint()
        ..shader = Gradient.linear(const Offset(0, 59), const Offset(0, 67), [
          _hsl(40, 0.95, 0.76).withValues(alpha: isDay ? 0 : 0.8),
          _hsl(40, 0.95, 0.76).withValues(alpha: 0),
        ]),
    )
    ..drawPath(
      Path()
        ..moveTo(59.5, 59)
        ..quadraticBezierTo(58, 68, 40, 80)
        ..lineTo(56, 80)
        ..quadraticBezierTo(66, 68, 64.5, 59)
        ..close(),
      _plain(_hsl(226, 0.36, 0.72)),
    );
  fir(23, 72, 27);
  fir(103, 74, 32);
}

/// A raised bed made of boards, with what grows in it.
void _paintBed(Canvas canvas, Size size) {
  final scale = math.max(size.width / 120, size.height / 63);
  canvas
    ..translate(size.width / 2, size.height / 2)
    ..scale(scale)
    ..translate(-60, -31.5)
    ..drawRect(const Rect.fromLTWH(0, 0, 120, 63), _plain(_hsl(88, 0.36, 0.87)))
    ..drawCircle(const Offset(98, 13), 6, _plain(_hsl(46, 0.95, 0.76)))
    ..drawOval(
      const Rect.fromLTWH(-22, 26, 90, 50),
      _plain(_hsl(104, 0.3, 0.74)),
    )
    ..drawOval(
      const Rect.fromLTWH(46, 30, 100, 50),
      _plain(_hsl(112, 0.28, 0.68)),
    )
    ..drawRect(
      const Rect.fromLTWH(0, 51, 120, 12),
      _plain(_hsl(108, 0.3, 0.54)),
    );
  void leaf(double x, double y, double length, double turn, Color color) {
    canvas
      ..save()
      ..translate(x, y)
      ..rotate(turn)
      ..drawPath(
        Path()
          ..quadraticBezierTo(length * 0.34, -length * 0.5, 0, -length)
          ..quadraticBezierTo(-length * 0.34, -length * 0.5, 0, 0),
        _plain(color),
      )
      ..restore();
  }

  for (final (i, x) in const [27.0, 40.0, 53.0, 66.0, 79.0, 92.0].indexed) {
    final green = _hsl(i.isEven ? 128 : 96, 0.36, i.isEven ? 0.34 : 0.42);
    final height = i.isEven ? 15.0 : 11.0;
    for (final turn in const [-0.95, 0.95, -0.5, 0.5, 0.0]) {
      leaf(x, 35, height * (1 - turn.abs() * 0.22), turn, green);
    }
    if (i.isEven) {
      canvas.drawCircle(
        Offset(x, 18),
        3.1,
        _plain(_hsl(const [12.0, 44.0, 336.0][i ~/ 2], 0.78, 0.64)),
      );
      canvas.drawCircle(Offset(x, 18), 1.1, _plain(_hsl(42, 0.9, 0.88)));
    }
  }
  canvas.drawRect(
    const Rect.fromLTWH(18, 33, 84, 5),
    _plain(_hsl(22, 0.4, 0.24)),
  );
  for (var i = 0; i < 3; i++) {
    canvas.drawRect(
      Rect.fromLTWH(16, 36.0 + i * 6.4, 88, 5.9),
      _plain(_hsl(30, 0.46, 0.6 - i * 0.045)),
    );
  }
  for (final x in const [16.0, 58.0, 99.0]) {
    canvas.drawRect(Rect.fromLTWH(x, 34.6, 5, 21), _plain(_hsl(27, 0.42, 0.4)));
  }
}

void _paintHills(Canvas canvas, Size size, Scene scene) {
  final (sky, sun, hills) = switch (scene) {
    Scene.lake => (
      [_hsl(202, 0.56, 0.75), _hsl(174, 0.29, 0.93)],
      _hsl(45, 1.0, 0.93),
      [_hsl(194, 0.22, 0.59), _hsl(188, 0.26, 0.42), _hsl(190, 0.38, 0.28)],
    ),
    Scene.dunes => (
      [_hsl(38, 0.81, 0.81), _hsl(38, 0.84, 0.9)],
      _hsl(45, 1.0, 0.97),
      [_hsl(33, 0.65, 0.68), _hsl(31, 0.56, 0.58), _hsl(26, 0.48, 0.45)],
    ),
    Scene.forest => (
      [_hsl(136, 0.25, 0.85), _hsl(74, 0.42, 0.94)],
      _hsl(60, 1.0, 0.97),
      [_hsl(130, 0.17, 0.59), _hsl(137, 0.22, 0.4), _hsl(150, 0.32, 0.22)],
    ),
    Scene.evening => (
      [_hsl(244, 0.26, 0.34), _hsl(20, 0.81, 0.71)],
      _hsl(37, 1.0, 0.85),
      [_hsl(307, 0.17, 0.41), _hsl(268, 0.24, 0.3), _hsl(252, 0.32, 0.18)],
    ),
    Scene.snow => (
      [_hsl(211, 0.53, 0.83), _hsl(210, 0.57, 0.97)],
      _hsl(0, 0.0, 1.0),
      [_hsl(209, 0.43, 0.9), _hsl(210, 0.35, 0.8), _hsl(211, 0.28, 0.64)],
    ),
  };
  final all = Offset.zero & size;
  canvas
    ..drawRect(
      all,
      Paint()
        ..shader = Gradient.linear(
          all.topCenter,
          Offset(size.width / 2, size.height * 0.7),
          sky,
        ),
    )
    ..drawCircle(
      Offset(size.width * 0.68, size.height * 0.3),
      size.shortestSide * 0.09,
      Paint()..color = sun,
    );
  for (final (i, color) in hills.indexed) {
    final base = size.height * (0.5 + i * 0.16);
    final path = Path()..moveTo(0, size.height);
    for (var x = 0.0; x <= size.width * 1.02; x += size.width / 60) {
      final wave =
          math.sin(x / size.width * (3 + i * 2) + scene.index * 1.3 + i * 2) *
              size.height *
              0.07 +
          math.sin(x / size.width * 11 + i) * size.height * 0.015;
      path.lineTo(x, base + wave);
    }
    path
      ..lineTo(size.width, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }
}
