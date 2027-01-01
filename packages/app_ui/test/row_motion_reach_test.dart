// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Rows on their way, of which some reach over the next one or are lit: what is
// painted on top, and that a press meets what is seen.
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_ui/src/lanes/app_lane_field.dart';
import 'package:app_ui/src/timeline/app_reach.dart';
import 'package:app_ui/src/timeline/row_motion.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/lane_talk.dart';

const _size = Size(360, 640);

/// Rows in blocks of three, in two lanes that take turns. Only within a block
/// something lies on the next one.
int _laneOf(int i) => i ~/ 3 % 2;
bool _reaches(int i) => i % 3 != 2;

/// Each one has colours that nothing else has, and so has what reaches beyond
/// it.
Color _row(int i) => Color.fromARGB(255, 10 + i * 5, 0, 200);
Color _reach(int i) => Color.fromARGB(255, 10 + i * 5, 250, 0);

class _View extends StatelessWidget {
  const _View({
    required this.ids,
    required this.controller,
    this.direction = TextDirection.ltr,
    this.isStill = false,
  });

  final List<int> ids;
  final AppTimelineController controller;
  final TextDirection direction;
  final bool isStill;

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: direction,
    child: MediaQuery(
      data: const MediaQueryData(size: _size),
      child: AppTheme(
        settings: AppearanceSettings(reduceMotion: isStill),
        child: Builder(
          builder: (context) => DefaultTextStyle(
            style: AppTheme.of(context).text(AppTextSizes.body),
            child: Overlay.wrap(
              child: AppTimelineView(
                ids: [for (final i in ids) '$i'],
                controller: controller,
                toNewestLabel: (_) => 'Newest',
                lanes: AppLaneLines(
                  columns: const [0],
                  rowAt: (i) => AppLaneRow(
                    RowGraph(const [
                      RowLane(
                        lane: mainLane,
                        column: 0,
                        above: true,
                        below: true,
                      ),
                    ], own: mainLane),
                    hasNode: false,
                  ),
                  start: 10,
                  gap: 18,
                  inset: 20,
                  symbolOf: (_) => AppLaneSymbol(AppIcons.chat),
                  isSelected: (_) => true,
                ),
                itemBuilder: (_, at) => _Row(ids[at]),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

final _square = ValueNotifier(BorderRadius.zero);

class _Row extends StatelessWidget {
  const _Row(this.i);

  final int i;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 34.0 + i * 13 % 50,
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          child: AppLit(
            corners: _square,
            child: MetaData(
              metaData: _row(i),
              behavior: HitTestBehavior.opaque,
              child: ColoredBox(color: _row(i)),
            ),
          ),
        ),
        if (_reaches(i))
          PositionedDirectional(
            start: 60,
            bottom: -11,
            width: 50,
            height: 22,
            child: AppReach(
              child: MetaData(
                metaData: _reach(i),
                behavior: HitTestBehavior.opaque,
                child: ColoredBox(color: _reach(i)),
              ),
            ),
          ),
      ],
    ),
  );
}

void main() {
  void screen(WidgetTester tester) {
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = _size;
    addTearDown(tester.view.reset);
  }

  Future<ByteData> shoot(WidgetTester tester) async {
    final layer = tester.binding.renderViews.single.debugLayer! as OffsetLayer;
    return (await tester.runAsync(() async {
      final image = await layer.toImage(Offset.zero & _size);
      final data = (await image.toByteData())!;
      image.dispose();
      return data;
    }))!;
  }

  Color at(ByteData data, int x, int y) {
    final rgba = data.getUint32((y * _size.width.toInt() + x) * 4);
    return Color((rgba >> 8) | ((rgba & 0xFF) << 24));
  }

  RowMotion motionOf(WidgetTester tester) => tester
      .renderObject<RenderLaneField>(find.byType(AppLaneField).first)
      .rowMotion;

  final all = [for (var i = 47; i >= 0; i--) i];
  final some = [
    for (final i in all)
      if (_laneOf(i) == 0) i,
  ];

  for (final direction in TextDirection.values) {
    for (final away in [0.0, 400.0]) {
      testWidgets(
        'what reaches over the next row lies on it, and a press meets '
        'what is seen, ${direction.name}, $away away',
        (tester) async {
          screen(tester);
          final controller = AppTimelineController();
          final shapes = [
            for (final i in all) ...[_row(i), _reach(i)],
          ];
          Future<void> look(String when, List<int> ids) async {
            final data = await shoot(tester);
            final motion = motionOf(tester);
            for (var y = 2; y < _size.height; y += 3) {
              for (final from in [85, 250]) {
                final x = direction == TextDirection.ltr ? from : 359 - from;
                final seen = at(data, x, y);
                // What is half there is not asked.
                if (!shapes.contains(seen)) continue;
                final i = shapes.indexOf(seen) ~/ 2;
                // Nor is a picture of one that is gone or glides far away.
                if (find
                    .byWidgetPredicate((w) => w is _Row && w.i == all[i])
                    .evaluate()
                    .isEmpty) {
                  continue;
                }
                final hit = tester
                    .hitTestOnBinding(Offset(x + 0.5, y + 0.5))
                    .path
                    .map((entry) => entry.target)
                    .whereType<RenderMetaData>()
                    .firstOrNull;
                expect(hit?.metaData, seen, reason: '$when at $x, $y');
              }
            }
            for (final i in ids.where(_reaches)) {
              final found = find.byWidgetPredicate(
                (w) => w is _Row && w.i == i,
              );
              if (found.evaluate().isEmpty || motion.opacityOf('$i') < 1) {
                continue;
              }
              final place = tester.getRect(found).shift(motion.shiftOf('$i'));
              final y = place.bottom.floor() + 8;
              if (y < 2 || y > _size.height - 2) continue;
              final x = direction == TextDirection.ltr ? 85 : 359 - 85;
              expect(at(data, x, y), _reach(i), reason: '$when, below row $i');
            }
          }

          Future<void> show(List<int> ids) => tester.pumpWidget(
            _View(ids: ids, controller: controller, direction: direction),
          );
          await show(all);
          if (away > 0) {
            await tester.drag(find.byType(AppTimelineView), Offset(0, away));
            await tester.pumpAndSettle();
          }
          await look('at first', all);
          for (final ids in [some, all]) {
            controller.hold(moves: true);
            await show(ids);
            expect(motionOf(tester).isRunning, isTrue);
            for (var ms = 0; motionOf(tester).isRunning; ms += 35) {
              await look('${ids.length} rows after $ms', ids);
              await tester.pump(const Duration(milliseconds: 35));
            }
            await tester.pumpAndSettle();
            await look('${ids.length} rows at rest', ids);
          }
        },
      );
    }
  }

  /// The share of points that look different by more than what rounding does.
  double differs(ByteData a, ByteData b) {
    var count = 0;
    for (var i = 0; i < a.lengthInBytes; i++) {
      if ((a.getUint8(i) - b.getUint8(i)).abs() > 6) count++;
    }
    return count / a.lengthInBytes;
  }

  for (final away in [0.0, 400.0]) {
    testWidgets(
      'the first frame of a change shows what was there, $away away',
      (tester) async {
        screen(tester);
        final controller = AppTimelineController();
        Future<void> show(List<int> ids) =>
            tester.pumpWidget(_View(ids: ids, controller: controller));
        await show(all);
        if (away > 0) {
          await tester.drag(find.byType(AppTimelineView), Offset(0, away));
          await tester.pumpAndSettle();
        }
        // At rest, while rows fade, while they move, and while others come.
        for (final wait in [1000, 60, 1000, 130, 1000, 230, 1000, 200, 250]) {
          await tester.pump(Duration(milliseconds: wait));
          final before = await shoot(tester);
          final isAll = find
              .byWidgetPredicate((w) => w is _Row && _laneOf(w.i) == 1)
              .evaluate()
              .isNotEmpty;
          controller.hold(moves: true);
          await show(isAll ? some : all);
          expect(
            differs(before, await shoot(tester)),
            lessThan(0.001),
            reason: 'after $wait ms, ${isAll ? 'hiding' : 'showing'}',
          );
        }
        await tester.pumpAndSettle();
      },
    );
  }

  for (final away in [0.0, 400.0]) {
    testWidgets(
      'one that is lit lies above all others on the way, $away away',
      (tester) async {
        screen(tester);
        final controller = AppTimelineController();
        Future<void> show(List<int> ids) =>
            tester.pumpWidget(_View(ids: ids, controller: controller));
        await show(all);
        if (away > 0) {
          await tester.drag(find.byType(AppTimelineView), Offset(0, away));
          await tester.pumpAndSettle();
        }
        Finder row(int i) =>
            find.byWidgetPredicate((w) => w is _Row && w.i == i);
        // In the middle of a block.
        final lit = [
          for (final i in some)
            if (i % 3 == 1 &&
                row(i).evaluate().isNotEmpty &&
                tester.getRect(row(i)).top > 60 &&
                tester.getRect(row(i)).bottom < 580)
              i,
        ].first;
        // On both sides of the fixed point.
        for (final held in [lit, lit - 1, lit + 1]) {
          for (final ids in [some, all]) {
            controller.show('$lit');
            await tester.pump();
            controller.hold(first: '$held', moves: true);
            await show(ids);
            final motion = motionOf(tester);
            expect(motion.isRunning, isTrue);
            while (motion.isRunning) {
              final top =
                  tester.getRect(row(lit)).top + motion.shiftOf('$lit').dy;
              expect(
                at(await shoot(tester), 85, top.ceil() + 4),
                _row(lit),
                reason: '$held is held, ${ids.length} rows',
              );
              await tester.pump(const Duration(milliseconds: 40));
            }
            await tester.pumpAndSettle();
          }
        }
      },
    );
  }

  testWidgets('what comes while rows move keeps its distance to the others', (
    tester,
  ) async {
    screen(tester);
    final controller = AppTimelineController();
    Future<void> show(List<int> ids) =>
        tester.pumpWidget(_View(ids: ids, controller: controller));
    await show(all);
    for (final ids in [some, all]) {
      controller.holdNewest(moves: true);
      await show(ids);
      await tester.pump(const Duration(milliseconds: 200));
      // Written in this moment.
      await show([48, ...ids]);
      final motion = motionOf(tester);
      expect(motion.isRunning, isTrue);
      while (motion.isRunning) {
        Rect place(int i) => tester
            .getRect(find.byWidgetPredicate((w) => w is _Row && w.i == i))
            .shift(motion.shiftOf('$i'));
        expect(place(48).top, closeTo(place(ids.first).bottom, 0.01));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await show(ids);
      await tester.pumpAndSettle();
    }
  });

  testWidgets('reduced motion ends it at once, also on the way', (
    tester,
  ) async {
    screen(tester);
    final controller = AppTimelineController();
    Future<void> show(List<int> ids, {bool isStill = false}) => tester
        .pumpWidget(_View(ids: ids, controller: controller, isStill: isStill));
    await show(all);
    controller.hold(moves: true);
    await show(some);
    await tester.pump(const Duration(milliseconds: 200));
    expect(motionOf(tester).isRunning, isTrue);
    await show(some, isStill: true);
    expect(motionOf(tester).isRunning, isFalse);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('another size or a list out of sight on the way is no fault', (
    tester,
  ) async {
    screen(tester);
    final controller = AppTimelineController();
    Future<void> show(List<int> ids) =>
        tester.pumpWidget(_View(ids: ids, controller: controller));
    await show(all);
    for (final size in const [Size(700, 300), Size(200, 900), _size]) {
      for (final ids in [some, all]) {
        controller.hold(moves: true);
        await show(ids);
        await tester.pump(const Duration(milliseconds: 90));
        tester.view.physicalSize = size;
        await tester.pump(const Duration(milliseconds: 90));
        await tester.fling(
          find.byType(AppTimelineView),
          const Offset(0, 250),
          4000,
        );
        await tester.pumpAndSettle();
        expect(motionOf(tester).isRunning, isFalse);
        expect(motionOf(tester).hasLeaving, isFalse);
        expect(tester.binding.hasScheduledFrame, isFalse);
      }
    }
  });
}
