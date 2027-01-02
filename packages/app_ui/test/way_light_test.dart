// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The light at the outer edge of a message that says through what it came, and
// the switches for the ways.
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_ui/src/lanes/app_lane_field.dart';
import 'package:app_ui/src/timeline/app_bubble_shape.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color a, Color b) {
  final (x, y) = (a.computeLuminance(), b.computeLuminance());
  return x > y ? (x + 0.05) / (y + 0.05) : (y + 0.05) / (x + 0.05);
}

/// What is painted, as the colour of each pixel in a row through the middle.
Future<List<Color>> _row(
  WidgetTester tester,
  void Function(Canvas canvas) paint, {
  Size size = const Size(100, 40),
  double y = 20,
}) async {
  final recorder = ui.PictureRecorder();
  paint(Canvas(recorder));
  final data = await tester.runAsync(() async {
    final image = await recorder.endRecording().toImage(
      size.width.round(),
      size.height.round(),
    );
    final data = await image.toByteData();
    image.dispose();
    return data;
  });
  return [
    for (var x = 0; x < size.width; x++)
      () {
        final at = ((y.round() * size.width + x) * 4).round();
        return Color.fromARGB(
          data!.getUint8(at + 3),
          data.getUint8(at),
          data.getUint8(at + 1),
          data.getUint8(at + 2),
        );
      }(),
  ];
}

void main() {
  test('is seen on every ground that a message can have', () {
    for (final brightness in Brightness.values) {
      for (final bubbles in AppOwnBubbles.values) {
        for (final isStill in [false, true]) {
          final theme = AppThemeData(
            brightness: brightness,
            ownBubbles: bubbles,
            reduceMotion: isStill,
          );
          for (final service in ServiceLook.values) {
            for (final grounds in [
              theme.ownGrounds,
              [theme.colors.bubbleTheirs],
              [theme.colors.window],
            ]) {
              final light = theme.wayLight(
                service.color(theme.colors),
                on: grounds,
              );
              for (final ground in grounds) {
                expect(
                  _contrast(light, ground),
                  greaterThanOrEqualTo(2.6),
                  reason: '$service on $ground, $brightness, $bubbles',
                );
              }
            }
          }
        }
      }
    }
  });

  test('on what others write it has the colour of the service itself', () {
    for (final brightness in Brightness.values) {
      final theme = AppThemeData(brightness: brightness);
      for (final service in ServiceLook.values) {
        final color = service.color(theme.colors);
        expect(theme.wayLight(color, on: [theme.colors.bubbleTheirs]), color);
      }
    }
  });

  testWidgets('lies at the outer edge only, before the words begin', (
    tester,
  ) async {
    const color = Color(0xFF2F62E6);
    final shape = RRect.fromLTRBR(0, 0, 100, 40, const Radius.circular(18));
    for (final isAtRight in [false, true]) {
      for (final isSolid in [false, true]) {
        final light = AppWayLight(
          color,
          isAtRight: isAtRight,
          isSolid: isSolid,
        );
        var row = await _row(tester, (canvas) => light.paint(canvas, shape));
        if (isAtRight) row = row.reversed.toList();
        expect(row.first.a, greaterThan(0.7));
        // The words begin at 13.
        expect(row.skip(13).every((pixel) => pixel.a == 0), isTrue);
        for (var x = 1; x < 13; x++) {
          expect(row[x].a, lessThanOrEqualTo(row[x - 1].a + 0.01));
        }
        // It follows the round corner.
        var top = await _row(
          tester,
          (canvas) => light.paint(canvas, shape),
          y: 0,
        );
        if (isAtRight) top = top.reversed.toList();
        expect(top.first.a, 0);
      }
    }
  });

  testWidgets(
    'a message has it at the side of its writer, in both directions',
    (tester) async {
      for (final direction in TextDirection.values) {
        for (final isMine in [false, true]) {
          await tester.pumpWidget(
            MediaQuery(
              data: const MediaQueryData(size: Size(400, 300)),
              child: Directionality(
                textDirection: direction,
                child: AppTheme(
                  child: AppBubble(
                    text: 'Hello',
                    isMine: isMine,
                    way: const Color(0xFF2F62E6),
                    semanticLabel: 'Hello',
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final shaped = tester.widget<AppShaped>(find.byType(AppShaped));
          expect(
            shaped.light!.isAtRight,
            isMine == (direction == TextDirection.ltr),
          );
          expect(
            find.byType(BackdropFilter),
            findsNothing,
            reason: 'it needs no blur',
          );
        }
      }
    },
  );

  testWidgets('lanes that are away draw nothing and take no press', (
    tester,
  ) async {
    LaneId? pressed;
    Future<void> show({required bool isAway}) => tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(size: Size(400, 600)),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: AppTheme(
            child: Overlay.wrap(
              child: AppTimelineView(
                ids: const ['b', 'a'],
                toNewestLabel: (_) => '',
                lanes: AppLaneLines(
                  isAway: isAway,
                  columns: const [0],
                  rowAt: (_) => AppLaneRow(
                    RowGraph(const [
                      RowLane(
                        lane: LaneId(LaneKind.service, 'x'),
                        column: 0,
                        above: true,
                        below: true,
                        isNode: true,
                      ),
                    ], own: const LaneId(LaneKind.service, 'x')),
                  ),
                  start: 26,
                  gap: 24,
                  inset: 40,
                  symbolOf: (_) => AppLaneSymbol(AppIcons.signal),
                  isSelected: (_) => false,
                  onLine: (lane, _) => pressed = lane,
                  tabOf: {const LaneId(LaneKind.service, 'x'): 'x'},
                ),
                itemBuilder: (context, i) => AppBubble(
                  text: 'Message $i',
                  isMine: false,
                  semanticLabel: 'Message $i',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await show(isAway: true);
    await tester.pumpAndSettle();
    final away = tester.getTopLeft(find.byType(AppBubble).first).dx;
    final field = tester.renderObject<RenderLaneField>(
      find.byType(AppLaneField).first,
    );
    expect(field, paintsNothing);
    final at = tester.getCenter(find.byType(AppBubble).first).dy;
    await tester.tapAt(Offset(26, at));
    expect(pressed, isNull);
    final row = tester.element(find.byType(AppBubble).first);
    await show(isAway: false);
    await tester.pumpAndSettle();
    expect(field, paints..rect());
    expect(tester.getTopLeft(find.byType(AppBubble).first).dx, away + 40);
    // The same row, not a new one.
    expect(row.mounted, isTrue);
    await tester.tapAt(Offset(26, at));
    expect(pressed, isNotNull);
  });

  testWidgets('switches stay within a small screen with large letters', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(360, 420)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final toggled = <int>[];
    await tester.pumpWidget(
      MediaQuery(
        data: const MediaQueryData(
          size: Size(360, 420),
          textScaler: TextScaler.linear(2),
        ),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: AppTheme(
            child: AppWayFold(
              isOpen: true,
              label: 'Ways',
              onClose: () {},
              switches: [
                for (var i = 0; i < 8; i++)
                  AppWaySwitch(
                    icon: AppIcons.signal,
                    name: 'Service with a long name $i',
                    isOn: i.isEven,
                    label: 'Service $i',
                    onPressed: () => toggled.add(i),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final last = find.textContaining('name 7');
    await tester.ensureVisible(last);
    await tester.pumpAndSettle();
    await tester.tap(last);
    expect(toggled, [7]);
    for (final one in find.byType(AppPressable).evaluate()) {
      final box = one.renderObject! as RenderBox;
      expect(box.size.height, greaterThanOrEqualTo(44));
      expect(box.localToGlobal(Offset.zero).dx, greaterThanOrEqualTo(0));
    }
  });
}
