// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';
import 'dart:ui';

/// An invented icon as a website has it: a lantern in [ink], without a ground or
/// on one of [ground].
Future<Uint8List> sampleIcon(
  Color ink, {
  Color? ground,
  int side = 180,
  int? height,
  bool hasRoundCorners = false,
}) async {
  final (width, tall) = (side * 1.0, (height ?? side) * 1.0);
  final recorder = PictureRecorder();
  final canvas = Canvas(recorder);
  if (ground != null) {
    canvas.drawRRect(
      RRect.fromLTRBR(
        0,
        0,
        width,
        tall,
        Radius.circular(hasRoundCorners ? width * 0.22 : 0),
      ),
      Paint()..color = ground,
    );
  }
  Rect part(double left, double top, double right, double bottom) =>
      Rect.fromLTRB(left * width, top * tall, right * width, bottom * tall);
  final paint = Paint()..color = ink;
  canvas
    ..drawRect(part(0.44, 0.16, 0.56, 0.26), paint)
    ..drawRect(part(0.32, 0.26, 0.68, 0.34), paint)
    ..drawRect(part(0.36, 0.38, 0.64, 0.72), paint)
    ..drawRect(part(0.28, 0.76, 0.72, 0.84), paint);
  final picture = recorder.endRecording();
  final image = await picture.toImage(side, height ?? side);
  picture.dispose();
  final data = await image.toByteData(format: ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}
