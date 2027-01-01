// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:app/src/start/app_controller.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_ui/src/layers/app_place.dart' show AppPlaceState;
import 'package:app_vault/testing_vault.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';

const _assets = 'ios/Runner/Assets.xcassets';

/// What the runner of iOS shows while the app starts or is not in front has to
/// be what the app shows then. With COVER=write the pictures are drawn anew.
void main() {
  for (final brightness in Brightness.values) {
    final isDark = brightness == Brightness.dark;

    testWidgets('the runner of iOS has the same cover, ${brightness.name}', (
      tester,
    ) async {
      for (final scale in [1, 2, 3]) {
        final drawn = GlobalKey();
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: AppTheme(
              settings: AppearanceSettings(brightness: brightness),
              child: Center(
                child: RepaintBoundary(
                  key: drawn,
                  child: const AppCurledFox(size: AppCover.signSize),
                ),
              ),
            ),
          ),
        );
        final file = File(
          '$_assets/LaunchImage.imageset/LaunchImage${isDark ? 'Dark' : ''}'
          '${scale == 1 ? '' : '@${scale}x'}.png',
        );
        await tester.runAsync(() async {
          final picture = await _draw(drawn, scale);
          if (Platform.environment['COVER'] == 'write') {
            final png = await picture.toByteData(
              format: ui.ImageByteFormat.png,
            );
            await file.writeAsBytes(png!.buffer.asUint8List());
          }
          final codec = await ui.instantiateImageCodec(
            await file.readAsBytes(),
          );
          final kept = (await codec.getNextFrame()).image;
          expect((kept.width, kept.height), (picture.width, picture.height));
          final (a, b) = (await _pixels(kept), await _pixels(picture));
          var apart = 0;
          for (var i = 0; i < a.length; i++) {
            apart += (a[i] - b[i]).abs();
          }
          // Systems draw edges a little differently.
          expect(apart / a.length, lessThan(2), reason: file.path);
        });
      }
    });

    test('and the same ground, ${brightness.name}', () {
      final colors =
          (jsonDecode(
                File('$_assets/LaunchGround.colorset/Contents.json')
                    .readAsStringSync(),
              ) as Map)['colors']
              as List;
      final parts =
          ((colors[isDark ? 1 : 0] as Map)['color'] as Map)['components']
              as Map;
      int part(String name) => int.parse(parts[name] as String);
      expect(
        0xFF000000 | part('red') << 16 | part('green') << 8 | part('blue'),
        (isDark ? AppColors.dark : AppColors.light).window.toARGB32(),
      );
    });
  }

  testWidgets('the lock shows it until the system has its answer', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    const screen = Size(393, 852);
    final keys = TestDeviceKeys();
    app.deviceKeys = keys;
    await app.createVault(deviceSlot: true);
    var answer = Completer<void>();
    keys
      ..refuses = true
      ..thinking = answer.future;
    await app.start(size: screen);
    final fox = find.descendant(
      of: find.byType(AppCover),
      matching: find.byType(AppCurledFox),
    );
    await app.until(() => keys.asked == 1);
    expect(app.phase, isA<Locked>());
    expect(tester.getRect(find.byType(AppCover)), Offset.zero & screen);
    // In the middle of the whole screen, where the runner has it.
    expect(
      tester.getRect(fox),
      Rect.fromCenter(
        center: screen.center(Offset.zero),
        width: 96,
        height: 96,
      ),
    );
    answer.complete();
    final cover = tester.getRect(fox);
    await app.until(() => find.byType(AppCover).evaluate().isEmpty);
    final place = tester.state<AppPlaceState>(find.byType(AppPlace));
    expect(place.sign, cover, reason: 'the page has it where the cover was');
    expect((place.signShown, place.plain), (1, 1));
    await app.press('Use the passphrase');
    expect(find.byType(EditableText), findsOneWidget);

    // Whoever comes back is asked again only where the first page is shown.
    await app.tap(find.bySemanticsLabel('Back'));
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(fox, findsOneWidget, reason: 'before the app is in front again');
    keys
      ..refuses = false
      ..thinking = (answer = Completer<void>()).future;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await app.until(() => keys.asked == 2);
    expect(fox, findsOneWidget);
    answer.complete();
    await app.until(() => app.phase is Unlocked);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));
}

Future<ui.Image> _draw(GlobalKey key, int scale) =>
    (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(
      pixelRatio: scale.toDouble(),
    );

Future<List<int>> _pixels(ui.Image image) async =>
    (await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba))!.buffer
        .asUint8List();
