// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> show(
    WidgetTester tester,
    Widget child, {
    double width = 300,
    double scale = 1,
    bool reduceMotion = false,
    TextDirection direction = TextDirection.ltr,
  }) => tester.pumpWidget(
    Directionality(
      textDirection: direction,
      child: MediaQuery(
        data: MediaQueryData(
          textScaler: TextScaler.linear(scale),
          disableAnimations: reduceMotion,
        ),
        child: AppTheme(
          child: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, child: child),
          ),
        ),
      ),
    ),
  );

  late List<String> moves;
  setUp(() => moves = []);

  Widget grid(String ids, {bool touch = false}) => AppPinnedGrid(
    touch: touch,
    onMove: (id, {required after}) => moves.add('$id behind $after'),
    items: [
      for (final id in ids.split(''))
        AppPinnedItem(
          id,
          onMenu: (_) => moves.add('menu $id'),
          child: SizedBox(height: 80, child: Text(id)),
        ),
    ],
  );

  Offset at(WidgetTester tester, String id) =>
      tester.getTopLeft(find.byKey(ValueKey(id)));

  group('columns', () {
    int columns(WidgetTester tester, String ids) => ids
        .split('')
        .where((id) => at(tester, id).dy == at(tester, 'a').dy)
        .length;

    testWidgets('are as many as there is room for names', (tester) async {
      for (final (width, scale, touch, wanted) in [
        (292.0, 1.0, false, 3), // beside a chat
        (292.0, 1.3, false, 3),
        (292.0, 2.0, false, 2),
        (344.0, 1.0, true, 3), // the smallest phone
        (344.0, 1.3, true, 3),
        (344.0, 2.0, true, 2),
        (160.0, 2.0, true, 2),
        (744.0, 1.0, true, 6), // a tablet
      ]) {
        await show(
          tester,
          grid('abcdefgh', touch: touch),
          width: width,
          scale: scale,
        );
        await tester.pumpAndSettle();
        expect(columns(tester, 'abcdefgh'), wanted, reason: '$width $scale');
      }
    });

    testWidgets('begin where reading begins', (tester) async {
      await show(tester, grid('ab'), direction: TextDirection.rtl);
      expect(at(tester, 'a').dx, greaterThan(at(tester, 'b').dx));
      expect(tester.getTopRight(find.byKey(const ValueKey('a'))).dx, 300);
    });
  });

  testWidgets('a tile slides to its place, out of a move as well', (
    tester,
  ) async {
    await show(tester, grid('abc'));
    final (first, last) = (at(tester, 'a'), at(tester, 'c'));
    await show(tester, grid('bca'));
    expect(at(tester, 'a'), first, reason: 'nothing jumps');
    await tester.pump(const Duration(milliseconds: 100));
    final between = at(tester, 'a');
    expect(between.dx, inExclusiveRange(first.dx, last.dx));
    await show(tester, grid('abc'));
    expect(at(tester, 'a'), between, reason: 'it turns around where it is');
    await tester.pumpAndSettle();
    expect(at(tester, 'a'), first);
  });

  testWidgets('with reduced motion it is there at once', (tester) async {
    await show(tester, grid('abc'), reduceMotion: true);
    final last = at(tester, 'c');
    await show(tester, grid('bca'), reduceMotion: true);
    expect(at(tester, 'a'), last);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('another width moves nothing slowly', (tester) async {
    await show(tester, grid('abcd'));
    await show(tester, grid('abcd'), width: 620);
    expect(at(tester, 'd').dy, at(tester, 'a').dy);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('a cancelled drag changes nothing', (tester) async {
    await show(tester, grid('abc'));
    final start = tester.getCenter(find.byKey(const ValueKey('a')));
    for (final kind in [PointerDeviceKind.mouse, PointerDeviceKind.touch]) {
      final pointer = await tester.startGesture(start, kind: kind);
      await tester.pump(const Duration(milliseconds: 600));
      for (var i = 0; i < 10; i++) {
        await pointer.moveBy(const Offset(20, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(at(tester, 'a').dx, greaterThan(100));
      await pointer.cancel();
      await tester.pumpAndSettle();
      expect(at(tester, 'a'), Offset.zero);
      expect(moves, isEmpty);
    }
  });

  testWidgets('a click that slips a little is a click', (tester) async {
    await show(
      tester,
      AppPinnedGrid(
        touch: false,
        onMove: (id, {required after}) => moves.add('$id behind $after'),
        items: [
          for (final id in ['a', 'b'])
            AppPinnedItem(
              id,
              onMenu: (_) => moves.add('menu $id'),
              child: AppPressable(
                onPressed: () => moves.add('open $id'),
                builder: (_, _) => const SizedBox(height: 80, width: 80),
              ),
            ),
        ],
      ),
    );
    final mouse = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('a'))),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(4, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await mouse.moveBy(const Offset(3, 2));
    await tester.pump(const Duration(milliseconds: 16));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(moves, ['open a']);
    await tester.tapAt(
      tester.getCenter(find.byKey(const ValueKey('a'))),
      buttons: kMiddleMouseButton,
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(moves, ['open a'], reason: 'the middle one does nothing');
  });

  testWidgets('a second finger does not disturb the first', (tester) async {
    await show(tester, grid('abc'));
    Offset centre(String id) => tester.getCenter(find.byKey(ValueKey(id)));
    final (second, third) = (centre('b'), centre('c'));
    final finger = await tester.startGesture(centre('a'));
    await tester.pump(const Duration(milliseconds: 600));
    await finger.moveTo(second);
    await tester.pumpAndSettle();
    expect(at(tester, 'b').dx, 0, reason: 'it made room');
    // One that only touches another tile, and one that stays there.
    final short = await tester.startGesture(third, pointer: 8);
    await tester.pump(const Duration(milliseconds: 50));
    await short.moveBy(const Offset(0, 40));
    await short.up();
    final long = await tester.startGesture(third, pointer: 9);
    await tester.pump(const Duration(milliseconds: 600));
    await finger.moveTo(third);
    await tester.pumpAndSettle();
    expect(at(tester, 'c').dx, inExclusiveRange(50, 150));
    await long.up();
    await tester.pumpAndSettle();
    expect(moves, isEmpty);
    await finger.up();
    await tester.pumpAndSettle();
    expect(moves, ['a behind c']);
  });

  testWidgets('a list follows a tile that is dragged to its edge', (
    tester,
  ) async {
    await show(
      tester,
      SizedBox(
        height: 200,
        child: ListView(children: [grid('abcdefghijklmno')]),
      ),
    );
    final mouse = await tester.startGesture(
      tester.getCenter(find.byKey(const ValueKey('a'))),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(0, 60));
    await tester.pump(const Duration(milliseconds: 16));
    await mouse.moveBy(const Offset(0, 100));
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;
    expect(position.pixels, position.maxScrollExtent);
    await mouse.up();
    await tester.pumpAndSettle();
    expect(moves, ['a behind m']);
  });

  testWidgets('its signs do not depend on colour alone, and have words', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await show(
      tester,
      AppPinnedTile(
        avatar: const AppAvatar(id: 'a', name: 'Lena', size: 52),
        avatarSize: 52,
        name: 'Lena',
        address: '@lena:example.org',
        unread: 1200,
        muted: true,
        hasDraft: true,
        spoken: const ['Muted', '1200 unread', 'Draft: hello', ''],
        onPressed: () {},
        onMenu: (_) => moves.add('menu'),
        menuHint: 'Menu',
      ),
      width: 88,
    );
    expect(find.text('999+'), findsOneWidget);
    expect(find.byType(AppIcon), findsNWidgets(2));
    final node = tester.getSemantics(find.byType(AppPinnedTile));
    expect(
      node.getSemanticsData().label,
      'Lena, @lena:example.org, Muted, 1200 unread, Draft: hello',
    );
    semantics.dispose();
  });

  testWidgets('pulling a row further is another action, marked twice', (
    tester,
  ) async {
    final marks = _Marks();
    final done = <String>[];
    await show(
      tester,
      AppHapticsScope(
        haptics: marks,
        child: AppSwipeActions(
          towardsEnd: AppSwipeAction(
            'Read',
            AppIcons.check,
            () => done.add('read'),
          ),
          furtherTowardsEnd: AppSwipeAction(
            'Top',
            AppIcons.top,
            () => done.add('top'),
          ),
          towardsStart: [
            AppSwipeAction('Mute', AppIcons.bellOff, () => done.add('mute')),
          ],
          child: const SizedBox(
            width: 400,
            height: 60,
            child: ColoredBox(color: Color(0xFFFFFFFF)),
          ),
        ),
      ),
      width: 400,
    );
    Future<TestGesture> pull(double by, {double from = 60}) async {
      final finger = await tester.startGesture(Offset(from, 30));
      for (var i = 0; i < 20; i++) {
        await finger.moveBy(Offset(by / 20, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await tester.pump(const Duration(milliseconds: 200));
      return finger;
    }

    var finger = await pull(220);
    expect(tester.widgetList<Text>(find.byType(Text)).map((t) => t.data), [
      'Top',
    ]);
    expect(marks.count, 2);
    // Back a little: the nearer one is meant again.
    for (var i = 0; i < 6; i++) {
      await finger.moveBy(const Offset(-10, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('Read'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await finger.up();
    await tester.pumpAndSettle();
    expect(done, ['read']);
    finger = await pull(220);
    await finger.up();
    await tester.pumpAndSettle();
    expect(done, ['read', 'top']);
    finger = await pull(-300, from: 350);
    await finger.up();
    await tester.pumpAndSettle();
    expect(done, ['read', 'top'], reason: 'a button has to be pressed there');
    await tester.tap(find.text('Mute'));
    await tester.pumpAndSettle();
    expect(done, ['read', 'top', 'mute']);
  });
}

final class _Marks implements AppHaptics {
  int count = 0;

  @override
  void mark() => count++;
}
