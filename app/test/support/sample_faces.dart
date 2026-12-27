// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/painting.dart' show HSLColor;

/// Invented people, drawn here from a few shapes: a ground, shoulders, a head
/// and hair. They look like nobody.
enum Face {
  ben(200, skin: 0.72, hair: (24, 0.45, 0.26), shirt: 14),
  mira(338, skin: 0.62, hair: (12, 0.5, 0.13), shirt: 48, hasLongHair: true),
  lena(152, skin: 0.8, hair: (42, 0.72, 0.62), shirt: 262, hasLongHair: true),
  mum(38, skin: 0.76, hair: (220, 0.06, 0.74), shirt: 176, hasBun: true),
  omar(262, skin: 0.45, hair: (20, 0.3, 0.1), shirt: 96, hasBeard: true),
  anna(12, skin: 0.7, hair: (16, 0.62, 0.36), shirt: 206, hasBun: true);

  const Face(
    this.ground, {
    required this.skin,
    required this.hair,
    required this.shirt,
    this.hasLongHair = false,
    this.hasBun = false,
    this.hasBeard = false,
  });

  /// The hue behind them.
  final double ground;

  /// How light it is.
  final double skin;
  final (double, double, double) hair;
  final double shirt;
  final bool hasLongHair;
  final bool hasBun;
  final bool hasBeard;
}

Color _hsl(double hue, double saturation, double lightness) =>
    HSLColor.fromAHSL(1, hue, saturation, lightness).toColor();

Future<Uint8List> facePng(Face face, {int side = 256}) async {
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder)..scale(side / 100);
  void oval(double x, double y, double width, double height, Color color) =>
      canvas.drawOval(
        Rect.fromCenter(center: Offset(x, y), width: width, height: height),
        Paint()..color = color,
      );
  final skin = _hsl(24, 0.5, face.skin);
  final shade = _hsl(20, 0.46, face.skin - 0.1);
  final (hue, saturation, lightness) = face.hair;
  final hair = _hsl(hue, saturation, lightness);
  final dark = _hsl(20, 0.3, 0.16);
  canvas.drawRect(
    const Rect.fromLTWH(0, 0, 100, 100),
    Paint()..color = _hsl(face.ground, 0.48, 0.78),
  );
  oval(76, 20, 58, 58, _hsl(face.ground, 0.5, 0.84));
  if (face.hasBun) oval(50, 17, 22, 20, hair);
  if (face.hasLongHair) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTRB(26, 24, 74, 84),
        const Radius.circular(24),
      ),
      Paint()..color = hair,
    );
  }
  oval(50, 104, 78, 52, _hsl(face.shirt, 0.42, 0.46));
  canvas.drawRRect(
    RRect.fromRectAndRadius(
      const Rect.fromLTRB(42, 60, 58, 84),
      const Radius.circular(8),
    ),
    Paint()..color = shade,
  );
  oval(50, 40, 46, 42, hair);
  oval(50, 48, 38, 46, skin);
  if (face.hasBeard) {
    canvas
      ..save()
      ..clipRect(const Rect.fromLTRB(20, 54, 80, 90));
    oval(50, 49, 39, 48, hair);
    canvas.restore();
    oval(50, 57, 16, 8, skin);
  }
  // The fringe.
  canvas
    ..save()
    ..clipRect(const Rect.fromLTRB(20, 10, 80, 36));
  oval(face.hasLongHair ? 44 : 53, 32, 46, 26, hair);
  canvas.restore();
  oval(42, 48, 3.6, 4.6, dark);
  oval(58, 48, 3.6, 4.6, dark);
  canvas.drawArc(
    const Rect.fromLTRB(43, 50, 57, 61),
    0.4,
    2.3,
    false,
    Paint()
      ..color = dark
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..strokeCap = StrokeCap.round,
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(side, side);
  picture.dispose();
  final data = await image.toByteData(format: ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}
