// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// Towards the start a row uncovers buttons, and all the way it does one.
void main() {
  late List<String> done;
  late _Marks marks;
  setUp(() {
    done = [];
    marks = _Marks();
  });

  Future<void> show(
    WidgetTester tester, {
    int? full = 1,
    int rows = 1,
    Set<int> away = const {},
    bool takesAway = true,
    TextDirection direction = TextDirection.ltr,
    bool reduceMotion = false,
    EdgeInsets system = EdgeInsets.zero,
    double width = 400,
  }) => tester.pumpWidget(
    WidgetsApp(
      color: const Color(0xFFFFFFFF),
      builder: (context, _) => MediaQuery(
        data: MediaQueryData(
          size: const Size(400, 800),
          disableAnimations: reduceMotion,
          systemGestureInsets: system,
        ),
        child: Directionality(
          textDirection: direction,
          child: ActionScope(
            registry: ActionRegistry(),
            keymap: Keymap.defaults,
            child: AppTheme(
              child: AppHapticsScope(
                haptics: marks,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: SizedBox(
                    width: width,
                    child: ListView(
                      children: [
                        for (var i = 0; i < rows; i++)
                          AppSwipeActions(
                            key: ValueKey(i),
                            towardsEnd: AppSwipeAction(
                              'Read',
                              AppIcons.check,
                              () => done.add('read $i'),
                            ),
                            towardsStart: [
                              AppSwipeAction(
                                'Mute',
                                AppIcons.bellOff,
                                () => done.add('mute $i'),
                              ),
                              AppSwipeAction(
                                'Delete',
                                AppIcons.trash,
                                () => done.add('delete $i'),
                                takesAway: takesAway,
                              ),
                            ],
                            full: full,
                            isAway: away.contains(i),
                            child: GestureDetector(
                              onTap: () => done.add('open $i'),
                              child: SizedBox(
                                width: 400,
                                height: 60,
                                child: ColoredBox(
                                  color: const Color(0xFFFFFFFF),
                                  child: Text('Row $i'),
                                ),
                              ),
                            ),
                          ),
                        const SizedBox(height: 2000),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );

  Future<TestGesture> pull(
    WidgetTester tester,
    double by, {
    double from = 380,
    double y = 30,
  }) async {
    final finger = await tester.startGesture(Offset(from, y));
    for (var i = 0; i < 20; i++) {
      await finger.moveBy(Offset(by / 20, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    // It rests before it is let go, so its speed does not count.
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(Offset.zero);
      await tester.pump(const Duration(milliseconds: 16));
    }
    return finger;
  }

  double leftOf(WidgetTester tester, [int i = 0]) =>
      tester.getRect(find.text('Row $i')).left;

  testWidgets('it stays open, and a button or a press closes it', (
    tester,
  ) async {
    await show(tester);
    await (await pull(tester, -120)).up();
    await tester.pumpAndSettle();
    expect(done, isEmpty);
    final rest = leftOf(tester);
    expect(rest, lessThan(-150));
    for (final label in ['Mute', 'Delete']) {
      final button = tester.getRect(find.widgetWithText(AppPressable, label));
      expect(button.width, greaterThanOrEqualTo(44));
      expect(button.height, greaterThanOrEqualTo(44));
      expect(button.left, greaterThan(400 + rest));
      expect(button.right, lessThanOrEqualTo(400));
    }
    // A press on the row does not open the chat now.
    await tester.tapAt(const Offset(100, 30));
    await tester.pumpAndSettle();
    expect(done, isEmpty);
    expect(leftOf(tester), 0);
    expect(find.text('Mute'), findsNothing);

    await (await pull(tester, -120)).up();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Mute'));
    await tester.pumpAndSettle();
    expect(done, ['mute 0']);
    expect(leftOf(tester), 0);
  });

  testWidgets('all the way does the one at the edge, marked twice', (
    tester,
  ) async {
    await show(tester);
    final finger = await pull(tester, -260);
    expect(marks.count, 2);
    expect(done, isEmpty);
    // It has all of the room.
    final button = tester.getSize(
      find
          .ancestor(
            of: find.text('Delete'),
            matching: find.byWidgetPredicate((w) => w is SizedBox),
          )
          .first,
    );
    expect(button.width, greaterThan(200));
    await finger.up();
    expect(done, ['delete 0']);
    await show(tester, away: {0});
    await tester.pumpAndSettle();
    expect(leftOf(tester), lessThanOrEqualTo(-400));
    // Taken back before the gap has closed.
    await show(tester);
    await tester.pumpAndSettle();
    expect(leftOf(tester), 0);
    expect(find.text('Delete'), findsNothing);
  });

  for (final width in [304.0, 344.0, 374.0]) {
    testWidgets('a finger that slips on an open row of $width does nothing', (
      tester,
    ) async {
      await show(tester, width: width);
      await (await pull(tester, -120, from: width - 20)).up();
      await tester.pumpAndSettle();
      final rest = leftOf(tester);
      final delete = tester.getCenter(find.text('Delete'));
      await (await pull(tester, -70, from: delete.dx)).up();
      await tester.pumpAndSettle();
      expect(done, isEmpty);
      expect(leftOf(tester), rest);
      // Nor does pulling only as far as both can be read.
      await tester.tapAt(const Offset(60, 30));
      await tester.pumpAndSettle();
      await (await pull(tester, -205, from: width - 20)).up();
      await tester.pumpAndSettle();
      expect(done, isEmpty);
      expect(leftOf(tester), rest);
      // On purpose it still goes.
      await (await pull(tester, -100, from: width - 40)).up();
      expect(done, ['delete 0']);
      await tester.pumpAndSettle();
    });
  }

  testWidgets('it comes back if nobody takes it away', (tester) async {
    await show(tester);
    await (await pull(tester, -260)).up();
    await tester.pumpAndSettle();
    expect(done, ['delete 0']);
    expect(leftOf(tester), 0);
  });

  testWidgets('back a little is not all the way any more', (tester) async {
    await show(tester);
    final finger = await pull(tester, -260);
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(10, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(Offset.zero);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(done, isEmpty);
    expect(leftOf(tester), lessThan(-150));
  });

  testWidgets('the other one, or nothing, if that is chosen', (tester) async {
    await show(tester, full: 0);
    await (await pull(tester, -260)).up();
    await tester.pumpAndSettle();
    expect(done, ['mute 0']);
    expect(leftOf(tester), 0);
    await show(tester, full: null);
    await (await pull(tester, -340)).up();
    await tester.pumpAndSettle();
    expect(done, ['mute 0']);
    expect(leftOf(tester), lessThan(-150));
  });

  testWidgets('a quick flick opens and never deletes', (tester) async {
    await show(tester);
    await tester.flingFrom(const Offset(380, 30), const Offset(-120, 0), 4000);
    await tester.pumpAndSettle();
    expect(done, isEmpty);
    expect(leftOf(tester), lessThan(-150));
  });

  testWidgets('an open row is closed by the way back, and does nothing', (
    tester,
  ) async {
    await show(tester);
    await (await pull(tester, -120)).up();
    await tester.pumpAndSettle();
    await (await pull(tester, 300, from: 60)).up();
    await tester.pumpAndSettle();
    expect(done, isEmpty);
    expect(leftOf(tester), 0);
  });

  testWidgets('a swipe that begins on a button moves the row', (tester) async {
    await show(tester);
    await (await pull(tester, -120)).up();
    await tester.pumpAndSettle();
    final at = tester.getCenter(find.text('Delete'));
    await (await pull(tester, 160, from: at.dx - 40)).up();
    await tester.pumpAndSettle();
    expect(done, isEmpty);
    expect(leftOf(tester), 0);
  });

  testWidgets('a touch elsewhere and scrolling close it', (tester) async {
    await show(tester, rows: 3);
    await (await pull(tester, -120)).up();
    await tester.pumpAndSettle();
    // Another row opens, and there is only one at a time.
    await (await pull(tester, -120, y: 90)).up();
    await tester.pumpAndSettle();
    expect(leftOf(tester), 0);
    expect(leftOf(tester, 1), lessThan(-150));
    await tester.drag(find.byType(ListView), const Offset(0, -300));
    await tester.drag(find.byType(ListView), const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(leftOf(tester, 1), 0);
    expect(done, isEmpty);
  });

  testWidgets('scrolling wins over a doubtful swipe', (tester) async {
    await show(tester);
    final finger = await tester.startGesture(const Offset(300, 40));
    for (var i = 0; i < 20; i++) {
      await finger.moveBy(const Offset(-8, -9));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pumpAndSettle();
    expect(find.text('Delete'), findsNothing);
    expect(done, isEmpty);
  });

  testWidgets('leaves both edges to a system that goes back from there', (
    tester,
  ) async {
    await show(tester, system: const EdgeInsets.symmetric(horizontal: 30));
    await (await pull(tester, -260)).up();
    await tester.pumpAndSettle();
    expect(done, isEmpty);
    expect(leftOf(tester), 0);
    await (await pull(tester, -260, from: 360)).up();
    expect(done, ['delete 0']);
    await tester.pumpAndSettle();
  });

  testWidgets('is mirrored from right to left', (tester) async {
    await show(tester, direction: TextDirection.rtl);
    await (await pull(tester, 260, from: 20)).up();
    expect(done, ['delete 0']);
    await tester.pumpAndSettle();
  });

  testWidgets('without motion everything is there at once', (tester) async {
    await show(tester, reduceMotion: true);
    await (await pull(tester, -120)).up();
    await tester.pump();
    expect(leftOf(tester), lessThan(-150));
    await tester.tap(find.text('Mute'));
    await tester.pump();
    expect(leftOf(tester), 0);
    expect(tester.hasRunningAnimations, isFalse);
  });

  test('words on both buttons can be read', () {
    double light(Color c) => c.computeLuminance();
    for (final colors in [
      AppColors.light,
      AppColors.dark,
      AppColors.lightOver,
      AppColors.darkOver,
    ]) {
      for (final ground in [colors.swipeMute, colors.swipeAway]) {
        final (a, b) = (light(colors.onColor), light(ground));
        expect((a + 0.05) / (b + 0.05), greaterThanOrEqualTo(4.5));
      }
    }
  });
}

final class _Marks implements AppHaptics {
  int count = 0;

  @override
  void mark() => count++;
}
