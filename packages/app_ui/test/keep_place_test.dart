// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// A list below something else, whose rows are not all as high.
void main() {
  late ScrollController scroll;
  late int built;
  setUp(() {
    scroll = ScrollController();
    built = 0;
  });
  tearDown(() => scroll.dispose());

  double heightOf(String id) => int.parse(id) % 3 == 0 ? 84 : 64;

  Future<void> show(
    WidgetTester tester,
    List<String> ids, {
    double above = 200,
    ScrollPhysics physics = const ClampingScrollPhysics(),
  }) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 300,
          height: 500,
          child: CustomScrollView(
            controller: scroll,
            physics: physics,
            slivers: [
              SliverToBoxAdapter(child: SizedBox(height: above)),
              SliverPadding(
                padding: const EdgeInsets.only(bottom: 20),
                sliver: SliverKeepPlace(
                  ids: ids,
                  sliver: SliverList.builder(
                    itemCount: ids.length,
                    findChildIndexCallback: (key) {
                      final i = ids.indexOf((key as ValueKey<String>).value);
                      return i < 0 ? null : i;
                    },
                    itemBuilder: (context, i) {
                      built++;
                      return SizedBox(
                        key: ValueKey(ids[i]),
                        height: heightOf(ids[i]),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  List<String> rows(int count) => [for (var i = 0; i < count; i++) '$i'];
  List<String> toFront(List<String> ids, String id) => [
    id,
    for (final other in ids)
      if (other != id) other,
  ];

  /// Where the rows are that are seen from their beginning.
  Map<String, double> seen(WidgetTester tester, List<String> ids) => {
    for (final id in ids)
      if (find.byKey(ValueKey(id)).evaluate().isNotEmpty)
        if (tester.getTopLeft(find.byKey(ValueKey(id))).dy case final top
            when top >= 0 && top < 500)
          id: top,
  };

  testWidgets('where the list begins in view, what is new is seen', (
    tester,
  ) async {
    // Also a hair below the top, and with what is above partly out of view.
    for (final (above, offset) in [
      (0.0, 0.0),
      (0.0, 3.0),
      (0.0, 30.0),
      (200.0, 0.0),
      (200.0, 60.0),
      (200.0, 199.0),
    ]) {
      final ids = rows(60);
      await show(tester, ids, above: above);
      scroll.jumpTo(offset);
      await tester.pump();
      await show(tester, toFront(ids, '40'), above: above);
      expect(scroll.offset, offset, reason: '$above $offset');
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('40'))).dy,
        above - offset,
      );
    }
  });

  testWidgets('what comes above the list is seen at the top, or almost', (
    tester,
  ) async {
    final ids = rows(60);
    await show(tester, ids, above: 0);
    scroll.jumpTo(5);
    await tester.pump();
    await show(tester, ids, above: 100);
    expect(scroll.offset, 5);
    scroll.jumpTo(60);
    await tester.pump();
    await show(tester, ids, above: 160);
    expect(scroll.offset, 120);
  });

  testWidgets('further down nothing moves, whatever happens above', (
    tester,
  ) async {
    final random = math.Random(5);
    for (var run = 0; run < 60; run++) {
      var ids = rows(80);
      var above = 200.0;
      var next = 80;
      await show(tester, ids, above: above);
      scroll.jumpTo(700 + random.nextInt(2500).toDouble());
      await tester.pump();
      for (var step = 0; step < 12; step++) {
        final before = seen(tester, ids);
        final inView = before.keys.toList();
        switch (random.nextInt(5)) {
          case 0:
            above = [100.0, 200.0, 310.0][random.nextInt(3)];
          case 1:
            ids = ['${next++}', ...ids];
          case 2:
            // Out of view, or the others say what is still.
            ids = [...ids]..removeAt(random.nextInt(3));
          case 3:
            ids = toFront(ids, inView.last);
          default:
            ids = toFront(ids, ids[random.nextInt(ids.length)]);
        }
        // Somebody scrolls in the same frame.
        final by = random.nextBool() ? 0.0 : random.nextInt(80) - 40.0;
        if (by != 0) scroll.jumpTo(scroll.offset + by);
        await show(tester, ids, above: above);
        final after = seen(tester, ids);
        final both = before.keys.where(after.containsKey);
        final still = both.where(
          (id) => (after[id]! - before[id]! + by).abs() < 0.01,
        );
        expect(
          still.length,
          greaterThanOrEqualTo(both.length / 2),
          reason: '$run $step $by\n$before\n$after',
        );
      }
      // The way back up ends where the list begins.
      for (var i = 0; i < 100 && scroll.offset > 0; i++) {
        final before = seen(tester, ids);
        final by = math.min(150.0, scroll.offset);
        // Half of it counts.
        final first = find.byKey(ValueKey(ids.first)).evaluate().isEmpty
            ? double.negativeInfinity
            : tester.getCenter(find.byKey(ValueKey(ids.first))).dy;
        scroll.jumpTo(scroll.offset - by);
        ids = toFront(ids, ids.last);
        await show(tester, ids, above: above);
        if (first >= 0 || scroll.offset < 1) continue;
        final after = seen(tester, ids);
        final both = before.keys.where(after.containsKey);
        expect(
          both.where((id) => (after[id]! - before[id]! - by).abs() < 0.01),
          hasLength(both.length),
          reason: '$run $by\n$before\n$after',
        );
      }
      expect(scroll.offset, 0);
      expect(seen(tester, ids).keys.first, ids.first);
      expect(seen(tester, ids).values.first, above);
    }
  });

  testWidgets('a finger and a fling go on over a change', (tester) async {
    for (final physics in const [
      ClampingScrollPhysics(),
      BouncingScrollPhysics(),
    ]) {
      var ids = rows(200);
      await show(tester, ids, physics: physics);
      scroll.jumpTo(2000);
      await tester.pump();
      final finger = await tester.startGesture(const Offset(100, 300));
      await finger.moveBy(const Offset(0, -30));
      await tester.pump();
      final id = seen(tester, ids).keys.elementAt(2);
      final row = find.byKey(ValueKey(id));
      var top = tester.getTopLeft(row).dy;
      for (var i = 0; i < 6; i++) {
        await finger.moveBy(const Offset(0, -10));
        ids = toFront(ids, '${150 + i}');
        await show(tester, ids, physics: physics);
        expect(tester.getTopLeft(row).dy, moreOrLessEquals(top - 10));
        top -= 10;
      }
      await finger.up();
      await tester.pumpAndSettle();

      await tester.fling(
        find.byType(CustomScrollView),
        const Offset(0, -80),
        1500,
      );
      await tester.pump(const Duration(milliseconds: 16));
      var last = double.infinity;
      for (var i = 0; i < 12; i++) {
        final before = seen(tester, ids);
        ids = toFront(ids, '${160 + i}');
        await tester.pump(const Duration(milliseconds: 16));
        await show(tester, ids, physics: physics);
        final after = seen(tester, ids);
        final id = before.keys.firstWhere(after.containsKey);
        final gone = before[id]! - after[id]!;
        expect(gone, greaterThan(0), reason: 'it goes on');
        expect(gone, lessThan(last + 2), reason: 'and only gets slower');
        last = gone;
      }
      await tester.pumpAndSettle();
      scroll.jumpTo(0);
      await tester.pumpAndSettle();
    }
  });

  testWidgets('pulled over the top, and at the end', (tester) async {
    const physics = BouncingScrollPhysics();
    var ids = rows(40);
    await show(tester, ids, physics: physics);
    final finger = await tester.startGesture(const Offset(100, 100));
    await finger.moveBy(const Offset(0, 30));
    await finger.moveBy(const Offset(0, 100));
    await tester.pump();
    final offset = scroll.offset;
    expect(offset, isNegative);
    ids = toFront(ids, '20');
    await show(tester, ids, physics: physics);
    expect(scroll.offset, offset);
    await finger.up();
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);

    // There is nothing more below to keep the place with.
    scroll.jumpTo(scroll.position.maxScrollExtent);
    await tester.pumpAndSettle();
    ids = toFront(ids, ids.last);
    await show(tester, ids, physics: physics);
    expect(scroll.offset, lessThanOrEqualTo(scroll.position.maxScrollExtent));
    ids = ids.sublist(0, 3);
    await show(tester, ids, physics: physics);
    await tester.pumpAndSettle();
    expect(scroll.offset, scroll.position.maxScrollExtent);
    expect(tester.takeException(), isNull);
  });

  testWidgets('with 2,000 rows only those near the screen are built', (
    tester,
  ) async {
    var ids = rows(2000);
    await show(tester, ids);
    scroll.jumpTo(60000);
    await tester.pump();
    built = 0;
    for (var i = 0; i < 20; i++) {
      ids = toFront(ids, '${1900 + i}');
      await show(tester, ids);
    }
    expect(built / 20, lessThan(40));
  });
}
