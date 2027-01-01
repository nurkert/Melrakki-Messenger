// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Where the sheet and the landscape are, in every window there can be.
import 'dart:math' as math;
import 'dart:ui';

import 'package:app_ui/src/scene/moving.dart';
import 'package:app_ui/src/scene/place_room.dart';
import 'package:app_ui/src/scene/scene_painter.dart';
import 'package:flutter/widgets.dart' show TickerProvider;
import 'package:flutter_test/flutter_test.dart';

/// In the drawing: how far the hills go, and what belongs to the fox.
const hills = (left: -4800.0, right: 6000.0);
const awakeFox = Rect.fromLTRB(436, 419, 636, 826);

/// The lower edge of the open eyes, with the way they look down.
const eyes = 530.0;

const windows = <String, PlaceRoom>{
  'iPhone': PlaceRoom(size: Size(390, 844), top: 47, bottom: 34),
  'small phone': PlaceRoom(size: Size(320, 568), top: 20),
  'phone on its side': PlaceRoom(size: Size(844, 390), bottom: 21),
  'tablet': PlaceRoom(size: Size(1024, 768), top: 24, bottom: 20),
  'tablet upright': PlaceRoom(size: Size(768, 1024), top: 24, bottom: 20),
  'smallest window': PlaceRoom(size: Size(420, 520), top: 52),
  '4:3': PlaceRoom(size: Size(1600, 1200), top: 52),
  'laptop': PlaceRoom(size: Size(1180, 740), top: 52),
  'very wide': PlaceRoom(size: Size(3440, 1000), top: 52),
  'a strip': PlaceRoom(size: Size(3840, 520), top: 52),
  'very large': PlaceRoom(size: Size(3840, 2160), top: 52),
};

Rect seen(SceneCamera camera, Size size) =>
    Offset(camera.x, camera.y) & (size / camera.scale);

Rect onScreen(SceneCamera camera, Rect part) => Rect.fromLTRB(
  (part.left - camera.x) * camera.scale,
  (part.top - camera.y) * camera.scale,
  (part.right - camera.x) * camera.scale,
  (part.bottom - camera.y) * camera.scale,
);

void main() {
  for (final isLtr in [true, false]) {
    for (final MapEntry(key: name, value: base) in windows.entries) {
      PlaceRoom room({double keyboard = 0}) => PlaceRoom(
        size: base.size,
        top: base.top,
        bottom: base.bottom,
        keyboard: keyboard,
        isLtr: isLtr,
      );
      final keyboards = [0.0, if (base.bottom > 0 || base.top == 20) 260.0];

      test('$name, ${isLtr ? 'left to right' : 'right to left'}: no edge of '
          'the drawing is ever seen', () {
        for (final keyboard in keyboards) {
          final place = room(keyboard: keyboard);
          for (var height = 60.0; height < 1400; height += 40) {
            final sheet = place.sheet(height);
            for (final camera in [
              for (var step = 0; step < 5; step++)
                place.awake(sheet, step: step),
              if (!place.isWide) place.open,
              if (place.size.width > 760)
                place.beside(const Rect.fromLTWH(10, 10, 308, 500), foot: 112),
            ]) {
              final view = seen(camera, place.size);
              expect(view.left, greaterThanOrEqualTo(hills.left));
              expect(view.right, lessThanOrEqualTo(hills.right + 0.01));
              expect(view.bottom, lessThan(6000));
            }
          }
        }
      });

      test('$name, ${isLtr ? 'left to right' : 'right to left'}: the sheet '
          'fits, and beside or above it is the fox', () {
        for (final keyboard in keyboards) {
          final place = room(keyboard: keyboard);
          for (var height = 60.0; height < 1400; height += 40) {
            final sheet = place.sheet(height);
            final reason = '$height above $keyboard';
            expect(sheet.left, greaterThanOrEqualTo(0), reason: reason);
            expect(sheet.right, lessThanOrEqualTo(place.size.width));
            expect(
              sheet.bottom,
              lessThanOrEqualTo(place.size.height - keyboard + 0.01),
            );
            if (!place.isWide) {
              // Room for the way back.
              expect(sheet.top, greaterThanOrEqualTo(place.top + 59));
              final camera = place.awake(sheet);
              expect(
                onScreen(camera, awakeFox).top +
                    (eyes - awakeFox.top) * camera.scale,
                lessThan(sheet.top),
                reason: 'the eyes, $reason',
              );
              expect(onScreen(camera, awakeFox).top, greaterThan(0));
            } else {
              final fox = onScreen(place.awake(sheet), awakeFox);
              expect(fox.overlaps(sheet), isFalse, reason: reason);
              expect(fox.left, greaterThanOrEqualTo(0), reason: reason);
              expect(fox.right, lessThanOrEqualTo(place.size.width));
              expect(fox.top, greaterThanOrEqualTo(0));
              expect(fox.bottom, lessThanOrEqualTo(place.size.height));
            }
          }
        }
      });

      test('$name, ${isLtr ? 'left to right' : 'right to left'}: without a '
          'landscape the sign stays above the words, and at the place of the '
          'cover as long as there is room', () {
        for (final keyboard in keyboards) {
          final place = room(keyboard: keyboard);
          Rect? before;
          for (var height = 60.0; height < 1400; height += 4) {
            final column = place.column(height);
            final sign = place.sign(column);
            final reason = '$height above $keyboard';
            expect(column.top, greaterThanOrEqualTo(place.top), reason: reason);
            expect(column.left, greaterThanOrEqualTo(0));
            expect(
              column.bottom,
              lessThanOrEqualTo(place.size.height - keyboard + 0.01),
            );
            expect(sign.top, greaterThanOrEqualTo(place.top), reason: reason);
            expect(sign.bottom, lessThanOrEqualTo(column.top), reason: reason);
            expect(sign.center.dx, place.size.width / 2);
            expect(sign.width, lessThanOrEqualTo(PlaceRoom.signSize));
            if (column.top >= place.cover.bottom + 8) {
              expect(sign, place.cover, reason: reason);
            }
            // It never jumps while a page or a keyboard grows.
            if (before != null && sign.width > 0) {
              expect(sign.width, greaterThanOrEqualTo(40));
              expect((sign.top - before.top).abs(), lessThan(8));
              expect((sign.width - before.width).abs(), lessThan(8));
            }
            before = sign;
          }
        }
      });
    }
  }

  test('beside the list the fox stands whole above the card', () {
    for (final size in const [
      Size(761, 520),
      Size(1180, 740),
      Size(3440, 1000),
    ]) {
      final place = PlaceRoom(size: size, top: 52);
      final list = Rect.fromLTWH(10, 10, 308, size.height - 20);
      final fox = onScreen(place.beside(list, foot: 112), awakeFox);
      expect(fox.left, greaterThan(list.right));
      expect(fox.right, lessThan(size.width));
      expect(fox.top, greaterThan(0));
      expect(fox.bottom, lessThan(size.height - 112));
    }
  });

  group('MovingGroup', () {
    testWidgets('follows the spring of the tokens and keeps its speed', (
      tester,
    ) async {
      final motion = MovingGroup(tester as TickerProvider);
      final at = motion.add(SpringMoving(0, response: 0.38, near: 0.01));
      motion.send(at, 100);
      await tester.pump();
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      // The exact course of a critically damped spring.
      const w = 2 * math.pi / 0.38;
      expect(
        at.value,
        closeTo(100 * (1 - (1 + w * 0.1) * math.exp(-w * 0.1)), 0.01),
      );
      final speed = at.velocity;
      final before = at.value;
      motion.send(at, 0);
      expect((at.value, at.velocity), (before, speed));
      await tester.pump(const Duration(milliseconds: 4));
      expect(at.value, greaterThan(before), reason: 'it does not turn at once');
      await tester.pump(const Duration(milliseconds: 300));
      expect(at.value, lessThan(before));
      await tester.pumpAndSettle();
      expect(at.value, 0);
      expect(motion.isMoving, isFalse);
      expect(tester.binding.hasScheduledFrame, isFalse);
      motion.dispose();
    });

    testWidgets('waits before a steady one goes, and goes back as fast', (
      tester,
    ) async {
      final motion = MovingGroup(tester as TickerProvider);
      final at = motion.add(
        SteadyMoving(0, const Duration(milliseconds: 200))..delay = 0.1,
      );
      motion.send(at, 1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(at.value, 0);
      await tester.pump(const Duration(milliseconds: 100));
      expect(at.value, closeTo(0.5, 0.001));
      motion.send(at, 0);
      await tester.pump(const Duration(milliseconds: 50));
      expect(at.value, closeTo(0.25, 0.001));
      motion.dispose();
    });
  });
}
