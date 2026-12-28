// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:qr/qr.dart';

import '../theme/app_theme.dart';
import '../tokens.g.dart';

/// The squares of a code to scan. Whoever has them can read the code, so they
/// are as secret as its content, and neither prints itself.
final class ScanSquares {
  const ScanSquares._(this._image);

  /// Null if [content] is empty or so long that a phone could hardly read the
  /// code from a screen.
  static ScanSquares? of(String content) {
    if (content.isEmpty) return null;
    final payload = QrPayload.fromString(content);
    for (final (level, most) in const [
      // A long one gets by with less correction, for larger squares.
      (QrErrorCorrectLevel.medium, 15),
      (QrErrorCorrectLevel.low, 25),
    ]) {
      try {
        final code = QrCode(payload: payload, errorCorrectLevel: level);
        if (code.typeNumber <= most) return ScanSquares._(QrImage(code));
      } on InputTooLongException {
        // Not with this one.
      }
    }
    return null;
  }

  final QrImage _image;

  /// How many there are on each side, without the quiet zone.
  int get count => _image.moduleCount;

  bool isDark(int row, int column) => _image.isDark(row, column);

  @override
  String toString() => 'ScanSquares';
}

/// A code to scan with another device, as large as there is room. Dark on light
/// in both modes, because many cameras read nothing else. Every square is a
/// whole number of pixels, so its edges are sharp. A code that is renewed takes
/// the same room.
class AppScanCode extends StatelessWidget {
  const AppScanCode({super.key, required this.squares, required this.label});

  final ScanSquares squares;

  /// What the code is for. Its content is never read aloud.
  final String label;

  /// The light edge that the standard asks for, in squares.
  static const quietZone = 4;

  /// Larger than this helps no camera.
  static const largest = 320.0;

  @override
  Widget build(BuildContext context) {
    final colors = AppTheme.of(context).colors;
    return Semantics(
      image: true,
      label: label,
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: largest),
          child: AspectRatio(
            aspectRatio: 1,
            child: CustomPaint(
              painter: _ScanPainter(
                squares,
                dark: colors.mixDark,
                light: colors.mixLight,
                pixelRatio: MediaQuery.devicePixelRatioOf(context),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ScanPainter extends CustomPainter {
  const _ScanPainter(
    this.squares, {
    required this.dark,
    required this.light,
    required this.pixelRatio,
  });

  final ScanSquares squares;
  final Color dark;
  final Color light;
  final double pixelRatio;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Offset.zero & size,
        const Radius.circular(AppRadii.m),
      ),
      Paint()..color = light,
    );
    final count = squares.count;
    final room = (size.shortestSide * pixelRatio).floor();
    final whole = count + 2 * AppScanCode.quietZone;
    // In pixels of the screen.
    final square = max(1, room ~/ whole);
    final start = (room - square * count) ~/ 2;
    final path = Path();
    for (var row = 0; row < count; row++) {
      for (var from = 0; from < count; from++) {
        if (!squares.isDark(row, from)) continue;
        var to = from + 1;
        while (to < count && squares.isDark(row, to)) {
          to++;
        }
        path.addRect(
          Rect.fromLTRB(
            (start + from * square) / pixelRatio,
            (start + row * square) / pixelRatio,
            (start + to * square) / pixelRatio,
            (start + (row + 1) * square) / pixelRatio,
          ),
        );
        from = to;
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = dark
        ..isAntiAlias = false,
    );
  }

  @override
  bool shouldRepaint(_ScanPainter old) =>
      old.squares != squares ||
      old.dark != dark ||
      old.light != light ||
      old.pixelRatio != pixelRatio;
}
