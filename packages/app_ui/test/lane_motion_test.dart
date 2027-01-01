// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What moves in the lanes, and in the rows when others are shown: only the
// painting, from where everything was, and nothing at rest.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_ui/src/lanes/app_lane_field.dart';
import 'package:app_ui/src/lanes/lane_plan.dart';
import 'package:app_ui/src/lanes/lane_swing.dart';
import 'package:app_ui/src/timeline/row_motion.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/lane_talk.dart';

const _size = Size(360, 640);

void main() {
  RowLane lane(int column, {bool isNode = false}) => RowLane(
    lane: column == 0 ? mainLane : thread(column),
    column: column,
    above: true,
    below: true,
    isNode: isNode,
  );

  /// Two lanes that take turns, the newest first.
  List<TalkRow> turns(int count, {Set<int> shown = const {0, 1}}) => [
    for (var i = count - 1; i >= 0; i--)
      if (shown.contains(i % 2))
        TalkRow(
          '$i',
          RowGraph([
            for (final column in shown.toList()..sort())
              lane(column, isNode: column == i % 2),
          ], own: i.isEven ? mainLane : thread(1)),
          'line $i ${'more ' * (i * 7 % 11)}',
          isMine: i % 3 == 0,
        ),
  ];

  void screen(WidgetTester tester) {
    tester.view
      ..devicePixelRatio = 2
      ..physicalSize = _size * 2;
    addTearDown(tester.view.reset);
  }

  RenderLaneField field(WidgetTester tester) =>
      tester.renderObject<RenderLaneField>(find.byType(AppLaneField).first);

  Future<ByteData> shoot(WidgetTester tester) async {
    final layer = tester.binding.renderViews.single.debugLayer! as OffsetLayer;
    return (await tester.runAsync(() async {
      final image = await layer.toImage(Offset.zero & (_size * 2));
      final data = (await image.toByteData())!;
      image.dispose();
      return data;
    }))!;
  }

  /// How many pixels in a line of the screen look like [color], around the first
  /// two lanes.
  int inked(ByteData data, int y, Color color) {
    final argb = color.toARGB32();
    final rgba = ((argb << 8) | (argb >> 24)) & 0xFFFFFFFF;
    var count = 0;
    for (var x = 50; x < 110; x++) {
      if (data.getUint32((y * _size.width.toInt() * 2 + x) * 4) == rgba) {
        count++;
      }
    }
    return count;
  }

  group('growing', () {
    testWidgets('leaves the words alone, and ends', (tester) async {
      screen(tester);
      final motion = AppLaneMotion(tester);
      addTearDown(motion.dispose);
      var built = 0;
      motion.grow();
      await tester.pumpWidget(
        LaneTalk(
          rows: turns(30),
          columns: const [0, 1],
          motion: motion,
          hasNode: (_) => false,
          onBuild: () => built++,
        ),
      );
      final accent = AppColors.light.accent;
      // Everything can be read in the first frame.
      expect(find.byType(AppBubble).hitTestable(), findsAtLeast(5));
      expect(inked(await shoot(tester), 700, accent), 0);
      final first = built;
      var reached = 0;
      while (motion.isActive) {
        final data = await shoot(tester);
        // One line of the same width down to where it ends, and nothing below.
        var y = 124;
        while (y < 1180 && inked(data, y, accent) == 6) {
          y++;
        }
        expect(y, greaterThanOrEqualTo(reached));
        reached = y;
        for (y += 1; y < 1180; y += 3) {
          expect(inked(data, y, accent), 0);
        }
        await tester.pump(const Duration(milliseconds: 40));
      }
      expect(inked(await shoot(tester), 1179, accent), 6);
      expect(built, first);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('does not begin with reduced motion, and stops for it', (
      tester,
    ) async {
      final motion = AppLaneMotion(tester);
      addTearDown(motion.dispose);
      motion
        ..isStill = true
        ..grow()
        ..sent('1')
        ..ended(thread(1), 'a');
      expect(motion.isActive, isFalse);
      motion
        ..isStill = false
        ..grow();
      expect(motion.growth, 0);
      motion.isStill = true;
      expect(motion.isActive, isFalse);
      expect(motion.growth, isNull);
    });
  });

  testWidgets('a drop arrives, the lane swings in this row only', (
    tester,
  ) async {
    final motion = AppLaneMotion(tester);
    addTearDown(motion.dispose);
    motion.sent('7');
    await tester.pump();
    expect(motion.flightTo('7'), 0);
    expect(motion.flightTo('6'), isNull);
    await tester.pump(const Duration(milliseconds: 150));
    // Another one on the way does not touch the first.
    final halfway = motion.flightTo('7')!;
    expect(halfway, inExclusiveRange(0.5, 1));
    motion.sent('8');
    expect((motion.flightTo('7'), motion.flightTo('8')), (halfway, 0));
    await tester.pump(const Duration(milliseconds: 150));
    expect(motion.flightTo('7'), isNull);
    expect(motion.sinceArrival('7'), 0);
    await tester.pumpAndSettle();
    expect(motion.isActive, isFalse);
  });

  test('a swing begins and ends at rest, and stays small', () {
    expect(LaneSwing.at(0), 0);
    var most = 0.0;
    for (var ms = 0; ms < 1000; ms++) {
      most = math.max(most, LaneSwing.at(ms / 1000).abs());
    }
    expect(most, closeTo(LaneSwing.reach, 0.01));
    expect(
      LaneSwing.at(LaneSwing.length.inMicroseconds / 1e6).abs(),
      lessThan(0.1),
    );
    expect(LaneSwing.shape(0), 0);
    expect(LaneSwing.shape(1), lessThan(1e-9));
    expect(LaneSwing.shape(0.5), 1);
  });

  group('a lane that ends', () {
    LanePlan plan({required bool isOver}) => LanePlan(
      [
        for (var i = 0; i < 6; i++)
          LaneRowShape(
            top: i * 100,
            bottom: i * 100 + 100,
            node: i * 100 + 50,
            graph: RowGraph([
              lane(0, isNode: i != 1),
              if (i < 2 || !isOver)
                RowLane(
                  lane: thread(1),
                  column: 1,
                  above: true,
                  below: i != 1 || !isOver,
                  isNode: i == 1,
                  isEnd: i == 1 && isOver,
                  mergeInto: i == 1 && isOver ? 0 : null,
                ),
            ], own: i == 1 ? thread(1) : mainLane),
          ),
      ],
      columns: const [0, 1],
      top: -40,
      bottom: 640,
      reach: 25,
    );
    ({LanePlan plan, LaneBend bend})? at(
      double share, {
      bool isOver = true,
      bool goesOn = false,
    }) => plan(isOver: isOver).curvingBack(
      lane(1),
      columns: const [0, 1],
      top: -40,
      bottom: 600,
      share: share,
      goesOn: goesOn,
    );

    test('is one line up to its bend, all the way', () {
      for (final goesOn in [false, true]) {
        for (var share = 0.0; share <= 1; share += 0.1) {
          final now = at(share, isOver: !goesOn, goesOn: goesOn)!;
          final node = 600 + (150 - 600) * share;
          expect(now.bend.node, closeTo(node, 0.001));
          expect(now.plan.bends, [now.bend]);
          final mine = now.plan.lines.where((l) => l.place == 1).toList()
            ..sort((a, b) => a.from.compareTo(b.from));
          expect(mine.first.from, -40);
          expect(mine.last.to, closeTo(node, 0.001));
          for (var i = 1; i < mine.length; i++) {
            expect(mine[i].from, mine[i - 1].to);
          }
        }
      }
    });

    test('and does so further down is left alone', () {
      expect(at(0.5, isOver: false), isNull);
      expect(at(0.5, goesOn: true), isNull);
    });
  });

  testWidgets('a lane that goes on after all turns round where it is', (
    tester,
  ) async {
    final motion = AppLaneMotion(tester);
    addTearDown(motion.dispose);
    motion.ended(thread(1), 'a');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    final ending = motion.endings.values.single;
    final before = motion.shareOf(ending);
    expect(before, inExclusiveRange(0.1, 0.9));
    motion.goesOn(thread(1));
    expect(motion.shareOf(ending), before);
    await tester.pump(const Duration(milliseconds: 16));
    expect(motion.shareOf(ending), lessThan(before));
    await tester.pumpAndSettle();
    expect(motion.endings, isEmpty);
  });

  group('rows', () {
    /// Rows below each other, each 40 high, by the place of their name in [ids].
    List<RowSight> rows(List<String> ids, double from, {RowMotion? shifted}) =>
        [
          for (final (i, id) in ids.indexed)
            RowSight(
              id,
              Rect.fromLTWH(
                0,
                from + i * 40,
                360,
                40,
              ).shift(shifted?.shiftOf(id) ?? Offset.zero),
              opacity: shifted?.opacityOf(id) ?? 1,
            ),
        ];

    testWidgets('go on from where they are, in order, whenever it changes', (
      tester,
    ) async {
      final random = math.Random(5);
      final all = [for (var i = 0; i < 24; i++) 'r$i'];
      var ids = all;
      var from = -200.0;
      final motion = RowMotion(tester, () => rows(ids, from));
      addTearDown(motion.dispose);
      // They may still be on their way out when they come back.
      var gone = <String>{};
      for (var step = 0; step < 200; step++) {
        if (step % 4 == 0) await tester.pumpAndSettle();
        if (!motion.isRunning) gone = {};
        final before = {
          for (final row in rows(ids, from, shifted: motion)) row.id: row,
        };
        final last = ids;
        final left = [
          for (final id in all)
            if (random.nextInt(3) > 0) id,
        ];
        motion.begin(
          before.values.toList(),
          last: last.reversed,
          next: left.reversed.toList(),
          height: 640,
        );
        ids = left;
        from = -random.nextInt(300).toDouble();
        await tester.pump();
        motion.settle();
        void isInOrder() {
          final tops = [
            for (final row in rows(ids, from, shifted: motion)) row.place.top,
          ];
          for (var i = 1; i < tops.length; i++) {
            expect(tops[i], greaterThanOrEqualTo(tops[i - 1] - 0.001));
          }
        }

        isInOrder();
        for (final row in rows(ids, from, shifted: motion)) {
          final old = before[row.id];
          if (old == null) {
            // It comes from nothing, or from beyond an edge.
            expect(
              gone.contains(row.id) ||
                  row.opacity == 0 ||
                  row.place.bottom <= 0.001 ||
                  row.place.top >= 639.999,
              isTrue,
              reason: 'step $step, ${row.id}',
            );
          } else {
            expect(row.place.top, closeTo(old.place.top, 0.001));
            expect(row.opacity, closeTo(old.opacity, 0.001));
          }
        }
        gone = {...gone, ...last}..removeAll(ids);
        for (var i = random.nextInt(5); i > 0; i--) {
          await tester.pump(Duration(milliseconds: random.nextInt(120)));
          isInOrder();
        }
      }
      await tester.pumpAndSettle();
      expect(motion.isRunning, isFalse);
      expect(motion.shiftOf('r3'), Offset.zero);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('fade first, then close up around the one that is held, and '
        'nothing is built for it', (tester) async {
      screen(tester);
      final controller = AppTimelineController();
      var built = 0;
      Widget talk(Set<int> shown, {bool isStill = false}) => LaneTalk(
        rows: turns(40, shown: shown),
        columns: [...shown]..sort(),
        controller: controller,
        hasNode: (_) => false,
        isStill: isStill,
        onBuild: () => built++,
      );
      await tester.pumpWidget(talk({0, 1}));
      await tester.drag(find.byType(AppTimelineView), const Offset(0, 500));
      await tester.pumpAndSettle();
      final accent = AppColors.light.accent;
      for (final shown in [
        {0},
        {0, 1},
      ]) {
        final bubbles = {
          for (final bubble in find.byType(AppBubble).evaluate())
            (bubble.widget as AppBubble).text: tester.getRect(
              find.byWidget(bubble.widget),
            ),
        };
        controller.hold(part: AppBubble.boxBelow, moves: true);
        await tester.pumpWidget(talk(shown));
        final motion = field(tester).rowMotion;
        expect(motion.isRunning, isTrue);
        // The button to the newest one can come or go, with or without motion.
        await tester.pump();
        final first = built;
        // The one in the middle stands still in every frame.
        final held = bubbles.entries.where((old) {
          final now = find.byWidgetPredicate(
            (w) => w is AppBubble && w.text == old.key,
          );
          return now.evaluate().isNotEmpty &&
              (tester.getRect(now).top - old.value.top).abs() < 0.001;
        });
        expect(held, isNotEmpty);
        while (motion.isRunning) {
          final data = await shoot(tester);
          // The lane that stays is one line without gaps, and never two.
          for (var y = 124; y < 1190; y++) {
            expect(inked(data, y, accent), anyOf(4, 6), reason: 'line $y');
          }
          await tester.pump(const Duration(milliseconds: 45));
        }
        expect(built, first);
        await tester.pumpAndSettle();
      }
      // At once with reduced motion.
      await tester.pumpWidget(talk({0, 1}, isStill: true));
      controller.hold(part: AppBubble.boxBelow, moves: true);
      await tester.pumpWidget(talk({0}, isStill: true));
      expect(field(tester).rowMotion.isRunning, isFalse);
    });

    for (final direction in TextDirection.values) {
      testWidgets('take their lane along to its new place, ${direction.name}', (
        tester,
      ) async {
        screen(tester);
        final controller = AppTimelineController();
        Widget talk(Set<int> shown) => LaneTalk(
          rows: turns(40, shown: shown),
          columns: [...shown]..sort(),
          controller: controller,
          direction: direction,
          hasNode: (_) => false,
        );
        final argb = AppColors.light.lane1.toARGB32();
        final rgba = ((argb << 8) | (argb >> 24)) & 0xFFFFFFFF;
        final width = _size.width.toInt() * 2;

        /// Every pixel of the lane on one line of the screen, from the edge
        /// where the lanes are.
        Future<List<int>> places() async {
          final data = await shoot(tester);
          return [
            for (var x = 40; x < 120; x++)
              if (data.getUint32(
                    (700 * width +
                            (direction == TextDirection.ltr
                                ? x
                                : width - 1 - x)) *
                        4,
                  ) ==
                  rgba)
                x,
          ];
        }

        await tester.pumpWidget(talk({0, 1}));
        await tester.pumpAndSettle();
        final before = await places();
        expect(before, hasLength(3));
        controller.holdNewest(part: AppBubble.boxBelow, moves: true);
        await tester.pumpWidget(talk({1}));
        final motion = field(tester).rowMotion;
        var last = await places();
        expect(last.first, closeTo(before.first, 1));
        while (motion.isRunning) {
          await tester.pump(const Duration(milliseconds: 16));
          final now = await places();
          // Whole pixels, once, and only ever closer.
          expect(now, hasLength(4));
          expect(now.last - now.first, 3);
          expect(now.first, lessThanOrEqualTo(last.first));
          last = now;
        }
        expect(last.first, closeTo(before.first - 36, 1));
      });
    }

    testWidgets('and their lanes never jump when it changes on the way', (
      tester,
    ) async {
      screen(tester);
      final controller = AppTimelineController();
      var shown = {0, 1};
      Widget talk() => LaneTalk(
        rows: turns(40, shown: shown),
        columns: [...shown]..sort(),
        controller: controller,
        hasNode: (_) => false,
      );
      await tester.pumpWidget(talk());
      // Most often while lines come or go, also several times in a row.
      for (final wait in [
        1000, 60, 50, 40, 1000, 80, 230, 30, 60, 1000, 1000, 250, 20, 200, //
      ]) {
        await tester.pump(Duration(milliseconds: wait));
        final before = await shoot(tester);
        shown = shown.length == 2 ? {0} : {0, 1};
        controller.holdNewest(part: AppBubble.boxBelow, moves: true);
        await tester.pumpWidget(talk());
        final after = await shoot(tester);
        // The second lane alone, far from any message.
        for (var x = 92; x < 104; x++) {
          final at = (700 * _size.width.toInt() * 2 + x) * 4;
          for (var i = 0; i < 3; i++) {
            expect(
              after.getUint8(at + i),
              closeTo(before.getUint8(at + i), 6),
              reason: 'after $wait ms, now $shown, at $x',
            );
          }
        }
      }
      await tester.pumpAndSettle();
    });

    testWidgets('of another lane alone come only when the last ones are gone', (
      tester,
    ) async {
      var ids = ['a', 'b', 'c'];
      final motion = RowMotion(tester, () => rows(ids, 100));
      addTearDown(motion.dispose);
      for (final next in [
        ['d', 'e'],
        ['a', 'b'],
      ]) {
        motion.begin(
          rows(ids, 100),
          last: ids.reversed,
          next: next.reversed.toList(),
          height: 640,
        );
        ids = next;
        await tester.pump();
        motion.settle();
        var hasSeen = false;
        while (motion.isRunning) {
          expect(math.min(motion.out, motion.opacityOf(next.first)), 0);
          hasSeen = hasSeen || motion.opacityOf(next.first) > 0;
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(hasSeen, isTrue);
      }
    });

    testWidgets('go on when something else is held on the way', (tester) async {
      final controller = AppTimelineController();
      Widget talk(Set<int> shown) => LaneTalk(
        rows: turns(40, shown: shown),
        columns: [...shown]..sort(),
        controller: controller,
      );
      await tester.pumpWidget(talk({0, 1}));
      controller.holdNewest(part: AppBubble.boxBelow, moves: true);
      await tester.pumpWidget(talk({0}));
      await tester.pump(const Duration(milliseconds: 200));
      final motion = field(tester).rowMotion;
      final ids = [
        for (final row in turns(40, shown: {0})) row.id,
      ];
      List<Offset> shifts() => [for (final id in ids) motion.shiftOf(id)];
      final before = shifts();
      expect(before.any((shift) => shift.dy.abs() > 1), isTrue);
      // A reaction, or a result.
      controller.hold(part: AppBubble.boxBelow);
      await tester.pumpWidget(talk({0}));
      expect(shifts(), before);
      await tester.pumpAndSettle();
      expect(motion.isRunning, isFalse);
    });

    testWidgets('leave nothing behind when the view closes on the way', (
      tester,
    ) async {
      final controller = AppTimelineController();
      await tester.pumpWidget(
        LaneTalk(
          rows: turns(40),
          columns: const [0, 1],
          controller: controller,
        ),
      );
      controller.holdNewest(moves: true);
      await tester.pumpWidget(
        LaneTalk(
          rows: turns(40, shown: {1}),
          columns: const [1],
          controller: controller,
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
      await tester.pump();
      expect(tester.binding.hasScheduledFrame, isFalse);
    });
  });
}
