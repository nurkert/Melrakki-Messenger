// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late List<String> ids;
  late StateSetter update;
  late AppTimelineController controller;
  final atNewest = <bool>[];
  final seen = <String>[];
  final activated = <String>[];
  String? focused;
  var leaves = 0;
  var nearTop = 0;
  var bottom = 60.0;
  Widget? notice;

  /// Items of different heights, as messages are.
  var more = 0.0;
  double heightOf(String id) =>
      40.0 + (int.parse(id) % 5) * 13 + (int.parse(id) <= 60 ? more : 0);

  Future<void> pump(
    WidgetTester tester,
    List<String> first, {
    String? startAt,
  }) async {
    ids = first;
    bottom = 60;
    nearTop = 0;
    notice = null;
    controller = AppTimelineController();
    await tester.pumpWidget(
      WidgetsApp(
        color: AppColors.light.accent,
        builder: (_, _) => AppTheme(
          child: StatefulBuilder(
            builder: (context, setState) {
              update = setState;
              return AppTimelineView(
                ids: ids,
                controller: controller,
                startAt: startAt,
                toNewestLabel: (n) => n == 0 ? 'Newest' : '$n new',
                onAtNewest: atNewest.add,
                onSeen: seen.add,
                onFocus: (id) => focused = id,
                onActivate: (id, _) => activated.add(id),
                onLeave: () => leaves++,
                topPadding: 50,
                bottomPadding: bottom,
                notice: notice,
                onNearTop: () => nearTop++,
                itemBuilder: (_, i) =>
                    SizedBox(height: heightOf(ids[i]), child: Text(ids[i])),
              );
            },
          ),
        ),
      ),
    );
  }

  List<String> newestFirst(int from, int to) => [
    for (var i = to; i >= from; i--) '$i',
  ];
  double bottomOf(WidgetTester tester, String id) =>
      tester.getTopLeft(find.text(id)).dy + heightOf(id);

  testWidgets('shows an item however far away it is', (tester) async {
    await pump(tester, newestFirst(1, 900));
    for (final id in ['3', '880', '450', '900', '1']) {
      controller.show(id, takesFocus: true);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text(id)).dy, greaterThanOrEqualTo(50));
      expect(bottomOf(tester, id), lessThanOrEqualTo(600 - 60));
      expect(focused, id);
      expect(controller.contextOf(id), isNotNull);
    }
    // What came with it is still in order.
    expect(
      bottomOf(tester, '1'),
      closeTo(tester.getTopLeft(find.text('2')).dy, 0.01),
    );
    controller.toNewest();
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '900'), 600 - 60);
  });

  testWidgets('goes far away from items that have changed their height', (
    tester,
  ) async {
    addTearDown(() => more = 0);
    await pump(tester, newestFirst(1, 60));
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    // Somebody reads further up while many others arrive.
    position.jumpTo(1500);
    await tester.pumpAndSettle();
    update(() => ids = newestFirst(1, 140));
    await tester.pumpAndSettle();
    update(() => more = 9);
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      position.jumpTo(position.minScrollExtent);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    expect(bottomOf(tester, '140'), 600 - 60);
  });

  testWidgets('the day stays at the top while its label is gone', (
    tester,
  ) async {
    // Ten items a day, each day with a label above its first one.
    final ids = newestFirst(0, 199);
    int numberAt(int i) => int.parse(ids[i]);
    await tester.pumpWidget(
      WidgetsApp(
        color: AppColors.light.accent,
        builder: (_, _) => AppTheme(
          child: AppTimelineView(
            ids: ids,
            toNewestLabel: (n) => '$n',
            topPadding: 80,
            dayAt: (i) => (
              text: 'day ${numberAt(i) ~/ 10}',
              isLabelled: numberAt(i) % 10 == 0,
            ),
            itemBuilder: (_, i) => Column(
              children: [
                if (numberAt(i) % 10 == 0)
                  AppDayLabel('day ${numberAt(i) ~/ 10}'),
                SizedBox(height: 40, child: Text(ids[i])),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    var signs = 0;
    for (final at in [
      for (var at = 0.0; at < 3000; at += 17) at,
      // And back, so that the items were built in the other order.
      for (var at = 3000.0; at > 0; at -= 41) at,
    ]) {
      position.jumpTo(at);
      await tester.pumpAndSettle();
      final sign = find.byType(AppDaySign).evaluate().isEmpty
          ? null
          : tester.getRect(find.byType(AppDaySign));
      final labels = {
        for (final label in find.byType(AppDayLabel).evaluate())
          (label.widget as AppDayLabel).text: tester.getRect(
            find.descendant(
              of: find.byWidget(label.widget),
              matching: find.byType(RichText),
            ),
          ),
      };
      if (sign == null) {
        // Then the label of the first day can be read.
        expect(
          labels.values.any((l) => l.top > 40 && l.top < 140),
          isTrue,
          reason: '$at',
        );
        continue;
      }
      signs++;
      final text = tester.widget<AppDaySign>(find.byType(AppDaySign)).text;
      final first = [
        for (var i = 0; i < 200; i++)
          if (find.text('$i').evaluate().isNotEmpty)
            if (tester.getRect(find.text('$i')) case final row
                when row.top + 40 > sign.bottom)
              (row.top, i),
      ]..sort((a, b) => a.$1.compareTo(b.$1));
      expect(text, 'day ${first.first.$2 ~/ 10}', reason: '$at');
      // Its own label goes away below it, no other one ever lies there.
      for (final MapEntry(key: day, value: label) in labels.entries) {
        if (day == text) {
          expect(label.top, lessThan(sign.top + 4));
        } else {
          expect(label.overlaps(sign), isFalse, reason: '$day at $at');
        }
      }
    }
    expect(signs, greaterThan(100));

    // It is seen while the list moves, and then no longer.
    double seen() => tester
        .widget<FadeTransition>(
          find
              .ancestor(
                of: find.byType(AppDaySign),
                matching: find.byType(FadeTransition),
              )
              .first,
        )
        .opacity
        .value;
    position.jumpTo(200);
    await tester.pumpAndSettle();
    position.jumpTo(230);
    await tester.pumpAndSettle();
    expect(seen(), 1);
    await tester.pump(AppDurations.moment);
    await tester.pumpAndSettle();
    expect(seen(), 0);
  });

  testWidgets('ends at the oldest item, also where that was looked for', (
    tester,
  ) async {
    for (final id in ['1', '2', '4']) {
      await pump(tester, newestFirst(1, 200));
      controller.show(id, takesFocus: false);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('1')).dy, 50, reason: id);
      for (var i = 0; i < 3; i++) {
        await tester.drag(find.byType(AppTimelineView), const Offset(0, 300));
        await tester.pumpAndSettle();
      }
      expect(tester.getTopLeft(find.text('1')).dy, 50, reason: id);
      await tester.sendEventToBinding(
        const PointerScrollEvent(
          position: Offset(400, 300),
          scrollDelta: Offset(0, -900),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('1')).dy, 50, reason: id);
    }
    // And more of them can load above, without a jump.
    update(() => ids = [...ids, '0']);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('1')).dy, 50);
    await tester.drag(find.byType(AppTimelineView), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('0')).dy, 50);
  });

  for (final count in [1, 3, 8, 12, 60]) {
    testWidgets('no empty space at either end of $count items, whatever '
        'happens', (tester) async {
      addTearDown(tester.view.reset);
      tester.view.devicePixelRatio = 1;
      for (var seed = 0; seed < 12; seed++) {
        final random = math.Random(seed);
        var (oldest, newest) = (100, 99 + count);
        var height = 600.0;
        tester.view.physicalSize = Size(800, height);
        await pump(tester, newestFirst(oldest, newest));
        for (var step = 0; step < 14; step++) {
          final what = random.nextInt(8);
          switch (what) {
            case 0:
              controller.show(
                '${oldest + random.nextInt(newest - oldest + 1)}',
                takesFocus: false,
              );
            case 1:
              controller.show('$oldest', takesFocus: false);
            case 2:
              update(
                () => ids = newestFirst(oldest -= random.nextInt(4), newest),
              );
            case 3:
              update(() => ids = newestFirst(oldest, ++newest));
            case 4:
              // A window that changes its size.
              height = 320.0 + random.nextInt(500);
              tester.view.physicalSize = Size(800, height);
            case 5:
              // The keyboard of a phone comes or goes.
              update(() => bottom = bottom > 60 ? 60 : 200);
            case 6 || 7:
              await tester.fling(
                find.byType(AppTimelineView),
                Offset(0, what == 6 ? 200 : -200),
                2500,
              );
          }
          await tester.pumpAndSettle();
          final reason = '$count, seed $seed, step $step: $what';
          expect(tester.takeException(), isNull, reason: reason);
          var all = 0.0;
          for (final id in ids) {
            all += heightOf(id);
          }
          if (all <= height - 50 - bottom) continue;
          final (first, last) = (find.text('$oldest'), find.text('$newest'));
          if (first.evaluate().isNotEmpty) {
            expect(
              tester.getTopLeft(first).dy,
              lessThan(50.01),
              reason: reason,
            );
          }
          if (last.evaluate().isNotEmpty) {
            expect(
              bottomOf(tester, '$newest'),
              greaterThan(height - bottom - 0.01),
              reason: reason,
            );
          }
        }
      }
    });
  }

  testWidgets('a notice lies below the newest message, not on it', (
    tester,
  ) async {
    await pump(tester, newestFirst(1, 100));
    const high = SizedBox(key: ValueKey('a'), height: 44, child: Text('note'));
    update(() => notice = high);
    await tester.pumpAndSettle();
    expect(
      bottomOf(tester, '100'),
      lessThanOrEqualTo(tester.getTopLeft(find.text('note')).dy),
    );
    update(() => notice = null);
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '100'), 600 - 60);
    // Whoever reads further up is not moved.
    controller.show('50', takesFocus: false);
    await tester.pumpAndSettle();
    final before = bottomOf(tester, '50');
    update(() => notice = high);
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '50'), before);
  });

  double topOf(WidgetTester tester, String id) =>
      tester.getTopLeft(find.text(id)).dy;

  /// The one that covers the middle between the floating edges, or is nearest.
  String nearest(WidgetTester tester, bool Function(String id) stays) {
    const middle = (50 + 600 - 60) / 2;
    double away(String id) => [
      topOf(tester, id) - middle,
      middle - bottomOf(tester, id),
      0.0,
    ].reduce((a, b) => a > b ? a : b);
    final shown = [
      for (final id in ids)
        if (stays(id) && find.text(id).evaluate().isNotEmpty) id,
    ];
    return shown.reduce((a, b) => away(b) < away(a) ? b : a);
  }

  testWidgets('holds a message while others go and come', (tester) async {
    final all = newestFirst(1, 400);
    await pump(tester, all);
    for (final from in ['200', '3', '398']) {
      controller.show(from);
      await tester.pumpAndSettle();
      // Every way to show some of four lanes, and all of them again.
      for (final lanes in [for (var i = 1; i < 16; i++) i, 15]) {
        bool stays(String id) => lanes & (1 << (int.parse(id) * 7 % 4)) != 0;
        final before = {
          for (final id in ids)
            if (find.text(id).evaluate().isNotEmpty) id: topOf(tester, id),
        };
        final anyLeft = before.keys.any(stays);
        final held = anyLeft ? nearest(tester, stays) : null;
        controller.hold();
        update(() => ids = all.where(stays).toList());
        for (var frame = 0; frame < 5 && held != null; frame++) {
          await tester.pump(const Duration(milliseconds: 16));
          expect(topOf(tester, held), closeTo(before[held]!, 0.001));
        }
        await tester.pumpAndSettle();
        if (held != null) {
          expect(topOf(tester, held), closeTo(before[held]!, 0.001));
        }
      }
    }
  });

  testWidgets('goes back to exactly where it was, whatever was shown since', (
    tester,
  ) async {
    final all = newestFirst(1, 400);
    await pump(tester, all);
    Map<String, double> places() => {
      for (final id in ids)
        if (find.text(id).evaluate().isNotEmpty) id: topOf(tester, id),
    };
    bool lane(String id, int lanes) =>
        lanes & (1 << (int.parse(id) * 7 % 4)) != 0;
    for (final from in ['200', '40', '397']) {
      controller.show(from);
      await tester.pumpAndSettle();
      final before = places();
      final place = controller.placeNow()!;
      // One after the other, so the held one is often another.
      for (var lanes = 1; lanes < 15; lanes++) {
        controller.hold();
        update(() => ids = [...all.where((id) => lane(id, lanes))]);
        await tester.pumpAndSettle();
        expect(controller.isStillAt(place), isTrue);
      }
      controller.hold(backTo: place);
      update(() => ids = all);
      await tester.pump();
      final after = places();
      for (final MapEntry(:key, :value) in before.entries) {
        expect(after[key], closeTo(value, 0.001), reason: '$from: $key');
      }
      await tester.pumpAndSettle();
      expect(places(), after);
    }
    final place = controller.placeNow()!;
    await tester.drag(find.byType(AppTimelineView), const Offset(0, 80));
    await tester.pumpAndSettle();
    expect(controller.isStillAt(place), isFalse);
  });

  testWidgets('goes on to a message that comes on the way to the newest', (
    tester,
  ) async {
    await pump(tester, newestFirst(1, 60));
    await tester.drag(find.byType(AppTimelineView), const Offset(0, 400));
    await tester.pumpAndSettle();
    for (final wait in [0, 60, 250]) {
      controller.toNewest();
      await tester.pump();
      await tester.pump(Duration(milliseconds: wait));
      final next = '${ids.length + 1}';
      update(() => ids = [next, ...ids]);
      await tester.pumpAndSettle();
      expect(bottomOf(tester, next), closeTo(600 - 60, 0.01), reason: '$wait');
      await tester.drag(find.byType(AppTimelineView), const Offset(0, 400));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('reaches the newest whatever happens on the way', (tester) async {
    addTearDown(tester.view.reset);
    tester.view.devicePixelRatio = 1;
    for (var seed = 0; seed < 150; seed++) {
      final random = math.Random(seed);
      var height = 600.0;
      tester.view.physicalSize = Size(800, height);
      await pump(tester, newestFirst(1, 60));
      final by = [30.0, 200.0, 900.0, 2500.0][random.nextInt(4)];
      await tester.drag(find.byType(AppTimelineView), Offset(0, by));
      await tester.pumpAndSettle();
      controller.toNewest();
      final steps = <String>[];
      for (var i = random.nextInt(6); i >= 0; i--) {
        final wait = random.nextInt(130);
        await tester.pump(Duration(milliseconds: wait));
        final what = random.nextInt(5);
        steps.add('$wait ms: $what');
        switch (what) {
          case 0 || 1:
            update(() => ids = ['${ids.length + 1}', ...ids]);
          case 2:
            update(() => bottom = 60.0 + random.nextInt(80));
          case 3:
            update(
              () => notice = notice == null
                  ? const SizedBox(key: ValueKey('n'), height: 40)
                  : null,
            );
          case 4:
            height = 400.0 + random.nextInt(300);
            tester.view.physicalSize = Size(800, height);
        }
      }
      await tester.pumpAndSettle();
      expect(
        find.text(ids.first),
        findsOneWidget,
        reason: 'seed $seed, $by: $steps',
      );
      final covered = height - bottom - bottomOf(tester, ids.first);
      // What is said on the way lies in front of the newest one for a moment.
      expect(
        covered,
        notice != null && covered > 1 ? closeTo(48, 0.01) : closeTo(0, 0.01),
        reason: 'seed $seed, $by: $steps',
      );
    }
  });

  testWidgets('shows the newest of other items, and says so again', (
    tester,
  ) async {
    final all = newestFirst(1, 100);
    await pump(tester, all);
    atNewest.clear();
    final place = controller.placeNow()!;
    expect(place.isAtEnd, isTrue);
    controller.holdNewest();
    update(() => ids = [...all.skip(40)]);
    await tester.pump();
    expect(bottomOf(tester, '60'), 600 - 60);
    await tester.pump();
    expect(atNewest, [true]);
    // What was hidden has not arrived when it is there again.
    controller.hold(hasHidden: true);
    update(() => ids = all);
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '60'), 600 - 60);
    expect(atNewest, [true, false]);
    expect(find.textContaining(' new'), findsNothing);
  });

  testWidgets('shows all of a few items, wherever the held one was', (
    tester,
  ) async {
    final all = newestFirst(1, 100);
    for (final few in [
      ['50', '49', '48'],
      ['52', '51', '50'],
      ['80', '50', '20'],
      ['80'],
    ]) {
      await pump(tester, all);
      controller.show('50');
      await tester.pumpAndSettle();
      // Close to the upper edge, where the others have no room above it.
      await tester.drag(find.byType(AppTimelineView), const Offset(0, -190));
      await tester.pumpAndSettle();
      controller.hold(showsAll: true);
      update(() => ids = few);
      await tester.pump();
      for (final id in few) {
        expect(topOf(tester, id), greaterThanOrEqualTo(50 - 0.001));
        expect(bottomOf(tester, id), lessThanOrEqualTo(600 - 60 + 0.001));
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('holds a message in a fling', (tester) async {
    final all = newestFirst(1, 400);
    Future<List<double>> fling({required bool changes}) async {
      await pump(tester, all);
      controller.show('200');
      await tester.pumpAndSettle();
      await tester.fling(
        find.byType(AppTimelineView),
        const Offset(0, 200),
        1000,
      );
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 16));
      final held = nearest(tester, (id) => int.parse(id).isEven);
      if (changes) {
        controller.hold();
        update(() => ids = all.where((id) => int.parse(id).isEven).toList());
      }
      final places = <double>[];
      for (var frame = 0; frame < 6; frame++) {
        await tester.pump(const Duration(milliseconds: 16));
        places.add(topOf(tester, held));
      }
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      return places;
    }

    final alone = await fling(changes: false);
    expect(alone.last - alone.first, greaterThan(20));
    final held = await fling(changes: true);
    for (final (i, place) in held.indexed) {
      expect(place, closeTo(alone[i], 0.001));
    }
  }, variant: TargetPlatformVariant.all());

  testWidgets('holds a message with too few others, until somebody scrolls', (
    tester,
  ) async {
    await pump(tester, newestFirst(1, 100));
    controller.show('50');
    await tester.pumpAndSettle();
    final before = topOf(tester, '50');
    controller.hold();
    update(() => ids = ['50', '49']);
    await tester.pumpAndSettle();
    expect(topOf(tester, '50'), before);
    await tester.drag(find.text('50'), const Offset(0, 30));
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '50'), 600 - 60);
  }, variant: TargetPlatformVariant.mobile());

  testWidgets('brings too few others down when the wheel turns', (
    tester,
  ) async {
    await pump(tester, newestFirst(1, 100));
    controller.show('50');
    await tester.pumpAndSettle();
    final before = topOf(tester, '50');
    controller.hold();
    update(() => ids = ['50', '49']);
    await tester.pumpAndSettle();
    expect(topOf(tester, '50'), before);
    const end = 600.0 - 60;
    var last = bottomOf(tester, '50');
    // Several notches, one after the other, as a wheel does.
    for (var i = 0; i < 40; i++) {
      if (i < 4) {
        await tester.sendEventToBinding(
          PointerScrollEvent(
            position: tester.getCenter(find.byType(AppTimelineView)),
            scrollDelta: const Offset(0, -20),
          ),
        );
      }
      await tester.pump(const Duration(milliseconds: 8));
      final now = bottomOf(tester, '50');
      expect(now - last, inInclusiveRange(0, (end - before) / 4));
      last = now;
    }
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '50'), end);
  }, variant: TargetPlatformVariant.desktop());

  /// Runs [move] with and without a change after 100 ms and gives the places of
  /// the held message from then on.
  Future<(List<double>, List<double>)> besideStill(
    WidgetTester tester,
    void Function() move, {
    String from = '200',
  }) async {
    final all = newestFirst(1, 400);
    bool stays(String id) => int.parse(id).isEven;
    Future<List<double>> run({required bool changes}) async {
      await pump(tester, all);
      controller.show(from);
      await tester.pumpAndSettle();
      move();
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final held = nearest(tester, stays);
      if (changes) {
        controller.hold();
        update(() => ids = all.where(stays).toList());
      }
      final places = <double>[];
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        places.add(topOf(tester, held));
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      return places;
    }

    final still = await run(changes: false);
    await tester.pumpWidget(const SizedBox());
    return (still, await run(changes: true));
  }

  testWidgets('holds a message while a page key moves the view', (
    tester,
  ) async {
    for (final move in [
      () => controller.pageUp(),
      () => controller.pageDown(),
    ]) {
      final (still, held) = await besideStill(tester, move);
      expect((still.last - still.first).abs(), greaterThan(20));
      for (final (i, place) in held.indexed) {
        expect(place, closeTo(still[i], 0.001));
      }
      await tester.pumpWidget(const SizedBox());
    }
  }, variant: TargetPlatformVariant.all());

  testWidgets('goes on to the end after a hold on the way there', (
    tester,
  ) async {
    final all = newestFirst(1, 400);
    for (final toNewest in [true, false]) {
      await pump(tester, all);
      if (!toNewest) controller.show('40');
      await tester.pumpAndSettle();
      if (toNewest) {
        // Only from here, with the newest as the fixed point, it is animated.
        controller.pageUp();
        await tester.pumpAndSettle();
      }
      toNewest ? controller.toNewest() : controller.toOldest();
      await tester.pump();
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      final held = nearest(tester, (id) => int.parse(id).isEven);
      final before = topOf(tester, held);
      controller.hold();
      update(() => ids = all.where((id) => int.parse(id).isEven).toList());
      await tester.pump();
      expect(topOf(tester, held), closeTo(before, 0.001));
      await tester.pumpAndSettle();
      if (toNewest) {
        expect(bottomOf(tester, '400'), closeTo(600 - 60, 0.001));
      } else {
        expect(topOf(tester, '2'), closeTo(50, 0.001));
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('a hold leaves the keyboard where it is', (tester) async {
    final all = newestFirst(1, 100);
    await pump(tester, all);
    controller.show('50', takesFocus: true);
    await tester.pumpAndSettle();
    expect(focused, '50');
    controller.hold();
    update(() => ids = all.where((id) => int.parse(id).isEven).toList());
    await tester.pumpAndSettle();
    expect(focused, '50');
    controller.focusOlder();
    await tester.pumpAndSettle();
    expect(focused, '48');
    activated.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(activated, ['48']);
    // It is gone, so the one that is held gets it.
    controller.hold();
    update(() => ids = all.where((id) => int.parse(id) % 4 == 2).toList());
    await tester.pumpAndSettle();
    expect(focused, isNotNull);
    expect(ids, contains(focused));
    // Nothing that was there stays.
    controller.hold();
    update(() => ids = ['7', '5', '3']);
    await tester.pumpAndSettle();
    expect(focused, '7');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(activated, ['48', focused]);
    activated.clear();
    // Without the keyboard in the list a hold does not take it there.
    FocusManager.instance.primaryFocus!.unfocus();
    await tester.pumpAndSettle();
    expect(focused, isNull);
    controller.hold();
    update(() => ids = all);
    await tester.pumpAndSettle();
    expect(focused, isNull);
  });

  testWidgets('holds a part of a message whose height changes', (tester) async {
    controller = AppTimelineController();
    final all = newestFirst(1, 60);
    ids = all;
    var isWide = false;
    late StateSetter change;
    await tester.pumpWidget(
      WidgetsApp(
        color: AppColors.light.accent,
        builder: (_, _) => AppTheme(
          child: StatefulBuilder(
            builder: (context, setState) {
              change = setState;
              return AppTimelineView(
                ids: ids,
                controller: controller,
                toNewestLabel: (n) => '$n',
                // Alone, a message has something above and below it.
                itemBuilder: (_, i) => Column(
                  children: [
                    if (ids.length < 60 || isWide) const SizedBox(height: 31),
                    SizedBox(height: 50, child: Text(ids[i])),
                    if (ids.length < 60 || isWide) const SizedBox(height: 17),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
    controller.show('30');
    await tester.pumpAndSettle();
    final before = topOf(tester, '30');
    RenderBox? part(BuildContext item) {
      RenderBox? found;
      void visit(Element element) {
        if (element.widget is Text) {
          found = element.findRenderObject() as RenderBox?;
        } else {
          element.visitChildElements(visit);
        }
      }

      item.visitChildElements(visit);
      return found;
    }

    for (final shown in [
      all.where((id) => int.parse(id) % 3 == 0).toList(),
      all,
    ]) {
      controller.hold(part: part);
      change(() => ids = shown);
      await tester.pump();
      expect(topOf(tester, '30'), closeTo(before, 0.001));
      await tester.pumpAndSettle();
      expect(topOf(tester, '30'), closeTo(before, 0.001));
    }
    // Only the heights change, and the list of items is the same one.
    for (final wide in [true, false]) {
      controller.hold(part: part);
      change(() => isWide = wide);
      await tester.pumpAndSettle();
      expect(topOf(tester, '30'), closeTo(before, 0.001));
    }
  });

  testWidgets('starts at an item, with it near the top', (tester) async {
    atNewest.clear();
    await pump(tester, newestFirst(1, 100), startAt: '60');
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('60')).dy, closeTo(50, 1));
    expect(atNewest, isNot(contains(true)));
  });

  testWidgets('counts down what somebody has come to', (tester) async {
    seen.clear();
    await pump(tester, newestFirst(1, 100), startAt: '60');
    await tester.pumpAndSettle();
    int left() {
      final all = [
        for (var n = 1; n < 100; n++)
          if (find.bySemanticsLabel('$n new').evaluate().isNotEmpty) n,
      ];
      return all.isEmpty ? 0 : all.single;
    }

    // What stands below the first new one was seen at once.
    var before = left();
    expect(before, inInclusiveRange(25, 39));
    expect(seen.last, '${100 - before}');
    for (var i = 0; i < 4; i++) {
      await tester.drag(find.byType(AppTimelineView), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(left(), lessThan(before));
      before = left();
      expect(seen.last, '${100 - before}');
      // The newest that can be seen is the one that is counted from.
      final edge = tester.getRect(find.byType(AppTimelineView)).bottom - bottom;
      expect(topOf(tester, seen.last), lessThan(edge));
    }
    // The way back up brings none of them back.
    await tester.drag(find.byType(AppTimelineView), const Offset(0, 400));
    await tester.pumpAndSettle();
    expect(left(), before);
    // Nor does what goes by quickly stay uncounted.
    await tester.fling(
      find.byType(AppTimelineView),
      const Offset(0, -300),
      4000,
    );
    await tester.pumpAndSettle();
    expect(left(), lessThan(before - 8));
    controller.toNewest();
    await tester.pumpAndSettle();
    expect(left(), 0);
    expect(atNewest.last, isTrue);
  });

  testWidgets('counts down also where nothing at all was seen before', (
    tester,
  ) async {
    seen.clear();
    await pump(tester, newestFirst(1, 100), startAt: '1');
    await tester.pumpAndSettle();
    String left() => tester
        .widgetList<Text>(find.textContaining(RegExp(r'^\d+ new$')))
        .single
        .data!;
    final before = left();
    expect(before, '${100 - int.parse(seen.last)} new');
    await tester.drag(find.byType(AppTimelineView), const Offset(0, -400));
    await tester.pumpAndSettle();
    expect(left(), isNot(before));
    expect(left(), '${100 - int.parse(seen.last)} new');
    // What is loaded above is not new.
    final now = left();
    update(() => ids = newestFirst(-20, 100));
    await tester.pumpAndSettle();
    expect(left(), now);
  });

  testWidgets('starts at the newest if everything below fits', (tester) async {
    atNewest.clear();
    await pump(tester, newestFirst(1, 100), startAt: '98');
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '100'), 600 - 60);
    expect(atNewest, contains(true));
  });

  testWidgets('starts at the newest and follows it', (tester) async {
    await pump(tester, newestFirst(100, 140));
    expect(bottomOf(tester, '140'), 600 - 60);
    expect(
      tester.getTopLeft(find.text('139')).dy,
      lessThan(tester.getTopLeft(find.text('140')).dy),
    );
    update(() => ids = newestFirst(100, 142));
    await tester.pump();
    expect(bottomOf(tester, '142'), 600 - 60);
    expect(bottomOf(tester, '141'), 600 - 60 - heightOf('142'));
    // The field below grows: the newest stays above it.
    update(() => bottom = 120);
    await tester.pump();
    expect(bottomOf(tester, '142'), 600 - 120);
  });

  testWidgets('keeps the place of somebody who reads', (tester) async {
    await pump(tester, newestFirst(100, 140));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 700));
    await tester.pumpAndSettle();
    final seen = tester
        .widgetList<Text>(find.byType(Text))
        .map((t) => t.data!)
        .lastWhere((id) => tester.getTopLeft(find.text(id)).dy > 200);
    final place = tester.getTopLeft(find.text(seen));
    // New ones below, older ones above, and one that got its final ID.
    update(() => ids = newestFirst(60, 150));
    await tester.pump();
    expect(tester.getTopLeft(find.text(seen)), place);
    update(() => ids = ['151', ...newestFirst(60, 149)]);
    await tester.pump();
    expect(tester.getTopLeft(find.text(seen)), place);

    // Older ones above are not new.
    expect(find.bySemanticsLabel('Newest'), findsNothing);
    await tester.tap(find.bySemanticsLabel('10 new'));
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '151'), 600 - 60);
    expect(find.bySemanticsLabel('Newest'), findsNothing);
    controller.toNewest();
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '151'), 600 - 60);
  });

  testWidgets('asks for older ones only near the top', (tester) async {
    await pump(tester, newestFirst(100, 190));
    expect(nearTop, 0);
    for (var i = 0; i < 12 && nearTop == 0; i++) {
      await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
      await tester.pump();
    }
    expect(nearTop, greaterThan(0));
  });

  testWidgets('what floats below grows and nobody who reads is moved', (
    tester,
  ) async {
    await pump(tester, newestFirst(1, 100));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 900));
    await tester.pumpAndSettle();
    for (final next in [68.0, 90.0, 137.5, 210.0, 100.0, 60.0]) {
      final shown = {
        for (var i = 1; i <= 100; i++)
          if (find.text('$i').hitTestable().evaluate().isNotEmpty)
            '$i': bottomOf(tester, '$i'),
      };
      expect(shown.length, greaterThan(5));
      update(() => bottom = next);
      await tester.pump();
      for (final MapEntry(:key, :value) in shown.entries) {
        expect(bottomOf(tester, key), closeTo(value, 0.001), reason: key);
      }
    }
    // Close to the newest it stays in sight.
    controller.toNewest();
    await tester.pumpAndSettle();
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 20));
    await tester.pumpAndSettle();
    final gap = bottomOf(tester, '100') - (600 - 60);
    update(() => bottom = 160);
    await tester.pump();
    expect(bottomOf(tester, '100') - (600 - 160), closeTo(gap, 0.001));
  });

  testWidgets('a few messages lie at the bottom and do not scroll', (
    tester,
  ) async {
    await pump(tester, newestFirst(1, 2));
    expect(bottomOf(tester, '2'), 600 - 60);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(bottomOf(tester, '2'), 600 - 60);
    expect(nearTop, greaterThan(0));
    update(() => ids = []);
    await tester.pump();
    update(() => ids = ['7']);
    await tester.pump();
    expect(bottomOf(tester, '7'), 600 - 60);
  });

  testWidgets('says whether the newest one is on the screen', (tester) async {
    await pump(tester, newestFirst(100, 140));
    await tester.pump();
    expect(atNewest.last, isTrue);
    controller.pageUp();
    await tester.pumpAndSettle();
    expect(atNewest.last, isFalse);
    expect(find.text('140'), findsNothing);
    controller.toNewest();
    await tester.pumpAndSettle();
    expect(atNewest.last, isTrue);
  });

  testWidgets('goes from message to message with the keyboard', (tester) async {
    await pump(tester, newestFirst(100, 140));
    controller.focusOlder();
    await tester.pumpAndSettle();
    expect(focused, '140');
    for (var i = 0; i < 25; i++) {
      controller.focusOlder();
      await tester.pumpAndSettle();
    }
    expect(focused, '115');
    final place = tester.getRect(find.text('115'));
    expect(place.top, greaterThanOrEqualTo(50));
    expect(place.bottom, lessThanOrEqualTo(600 - 60));
    controller.focusNewer();
    await tester.pumpAndSettle();
    expect(focused, '116');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(activated, ['116']);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(leaves, 1);
  });
}
