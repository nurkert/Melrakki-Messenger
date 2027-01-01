// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui' as ui;

import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const side = 100;

  Future<List<int>> drawn(
    WidgetTester tester, {
    Brightness brightness = Brightness.light,
    TextDirection direction = TextDirection.ltr,
    double textScale = 1,
  }) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Directionality(
          textDirection: direction,
          child: AppTheme(
            settings: AppearanceSettings(brightness: brightness),
            child: Center(
              child: RepaintBoundary(
                key: key,
                child: AppCurledFox(size: side.toDouble()),
              ),
            ),
          ),
        ),
      ),
    );
    return (await tester.runAsync(() async {
      final image =
          await (key.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary)
              .toImage();
      expect((image.width, image.height), (side, side));
      final bytes = await image.toByteData(
        format: ui.ImageByteFormat.rawStraightRgba,
      );
      return bytes!.buffer.asUint8List();
    }))!;
  }

  /// Red, green, blue and alpha at a point of the drawing.
  List<int> at(List<int> pixels, double x, double y) {
    // 838 is the height of the bubble, which has one point of room around it.
    int of(double value, double middle) =>
        (side / 2 + (value - middle) * (side - 2) / 838).round();
    final i = 4 * (of(y, 519) * side + of(x, 508));
    return pixels.sublist(i, i + 4);
  }

  for (final brightness in Brightness.values) {
    testWidgets('the parts are where the drawing has them, '
        '${brightness.name}', (tester) async {
      final pixels = await drawn(tester, brightness: brightness);
      // Nothing around the bubble: it has no ground.
      expect(pixels[3], 0);
      expect(pixels.last, 0);
      final [r, g, b, a] = at(pixels, 215, 665);
      expect(a, 255);
      expect([r, g, b].every((v) => v < 60), isTrue, reason: 'the nose');
      expect(at(pixels, 500, 690), [255, 255, 255, 255], reason: 'the mask');
      final violet = at(pixels, 330, 180);
      expect(violet[2], greaterThan(violet[1] + 60), reason: 'the lights');
      final green = at(pixels, 800, 560);
      expect(green[1], greaterThan(green[0] + 60), reason: 'the lights');
    });
  }

  testWidgets('only a light ground needs an edge, and only at the tail', (
    tester,
  ) async {
    final light = await drawn(tester);
    final dark = await drawn(tester, brightness: Brightness.dark);
    var above = 0, below = 0;
    for (var i = 0; i < light.length; i++) {
      if (light[i] == dark[i]) continue;
      i ~/ 4 ~/ side < 38 ? above++ : below++;
    }
    expect(above, 0);
    expect(below, greaterThan(50));
  });

  testWidgets('it is the same from right to left and in large text', (
    tester,
  ) async {
    final normal = await drawn(tester);
    expect(await drawn(tester, direction: TextDirection.rtl), normal);
    expect(await drawn(tester, textScale: 2), normal);
  });

  testWidgets('the place without a sheet shows exactly the cover', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      final pictures = <List<int>>[];
      for (final child in const [
        AppPlace(child: AppPlaceAlone()),
        AppCover(),
      ]) {
        final key = GlobalKey();
        await tester.pumpWidget(
          MediaQuery(
            data: const MediaQueryData(size: Size(800, 600)),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: AppTheme(
                settings: AppearanceSettings(brightness: brightness),
                child: RepaintBoundary(key: key, child: child),
              ),
            ),
          ),
        );
        await tester.runAsync(() async {
          final image =
              await (key.currentContext!.findRenderObject()!
                      as RenderRepaintBoundary)
                  .toImage();
          final bytes = await image.toByteData();
          pictures.add(bytes!.buffer.asUint8List());
        });
      }
      expect(pictures.first, pictures.last, reason: brightness.name);
    }
  });
}
