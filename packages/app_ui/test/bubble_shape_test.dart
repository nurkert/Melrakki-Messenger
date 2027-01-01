// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _round = AppRadii.xl, _small = AppRadii.xs;

/// The corners of a bubble as numbers: the free side and the one where all of a
/// block begin, above and below.
typedef _Corners = ({
  double freeTop,
  double top,
  double freeBottom,
  double bottom,
});

/// Bubbles of one person below each other are one shape.
void main() {
  late ValueNotifier<List<(String, double)>> items;
  late AppTimelineController list;
  final whole = GlobalKey();

  /// Newest first, as the list has them. Each is a picture as wide as said.
  Future<void> show(
    WidgetTester tester,
    List<(String, double)> all, {
    bool isMine = false,
    bool isRtl = false,
    bool isWords = false,
    bool reduceMotion = false,
    String? focused,
  }) async {
    tester.view
      ..physicalSize = const Size(400, 600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    items = ValueNotifier(all);
    list = AppTimelineController();
    await tester.pumpWidget(
      Directionality(
        textDirection: isRtl ? TextDirection.rtl : TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(
            size: const Size(400, 600),
            disableAnimations: reduceMotion,
          ),
          child: ActionScope(
            registry: ActionRegistry(),
            keymap: Keymap.defaults,
            child: AppTheme(
              settings: const AppearanceSettings(),
              child: Overlay.wrap(
                child: RepaintBoundary(
                  key: whole,
                  child: ColoredBox(
                    color: const Color(0xFFFFFFFF),
                    child: ValueListenableBuilder(
                      valueListenable: items,
                      builder: (context, now, _) => AppTimelineView(
                        ids: [for (final (id, _) in now) id],
                        controller: list,
                        toNewestLabel: (_) => 'Newest',
                        itemBuilder: (_, i) {
                          final (id, width) = now[i];
                          return AppBubble(
                            text: isWords ? 'word ' * width.toInt() : '',
                            isMine: isMine,
                            gapAbove: 1,
                            joinsAbove: i + 1 < now.length,
                            joinsBelow: i > 0,
                            isFirst: i + 1 == now.length,
                            isFocused: id == focused,
                            semanticLabel: id,
                            media: isWords
                                ? null
                                : AppBubbleMedia(
                                    width: (_) => width,
                                    isFlush: true,
                                    builder: (_, width) => SizedBox(
                                      width: width,
                                      height: 60,
                                      child: const ColoredBox(
                                        color: Color(0xFF885533),
                                      ),
                                    ),
                                  ),
                          );
                        },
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
    await tester.pumpAndSettle();
  }

  Finder look(String id, {bool isSeen = true}) => find.byWidgetPredicate(
    (w) => w is AppBubbleLook && w.bubble.semanticLabel == id,
    skipOffstage: isSeen,
  );

  _Corners of(WidgetTester tester, String id, {bool freeIsRight = true}) {
    final corners = AppBubble.cornersBelow(
      tester
          .element(
            find.byWidgetPredicate(
              (w) => w is AppBubble && w.semanticLabel == id,
              skipOffstage: false,
            ),
          )
          .findAncestorStateOfType()!
          .context,
    )!;
    return freeIsRight
        ? (
            freeTop: corners.topRight.x,
            top: corners.topLeft.x,
            freeBottom: corners.bottomRight.x,
            bottom: corners.bottomLeft.x,
          )
        : (
            freeTop: corners.topLeft.x,
            top: corners.topRight.x,
            freeBottom: corners.bottomLeft.x,
            bottom: corners.bottomRight.x,
          );
  }

  Future<ByteData> shoot(WidgetTester tester) async =>
      (await tester.runAsync(() async {
        final image =
            await (whole.currentContext!.findRenderObject()!
                    as RenderRepaintBoundary)
                .toImage();
        final data = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        image.dispose();
        return data!;
      }))!;

  /// Whether nothing of a bubble is at this pixel.
  bool isEmpty(ByteData data, double x, double y) =>
      data.getUint32((y.floor() * 400 + x.floor()) * 4) == 0xFFFFFFFF;

  for (final (isMine, isRtl) in [
    (false, false),
    (true, false),
    (false, true),
    (true, true),
  ]) {
    final freeIsRight = isMine == isRtl;
    final who = '${isMine ? 'own' : 'others'}${isRtl ? ', right to left' : ''}';
    _Corners at(WidgetTester tester, String id) =>
        of(tester, id, freeIsRight: freeIsRight);

    testWidgets('a longer one above or below a shorter one is round, $who', (
      tester,
    ) async {
      await show(
        tester,
        [('below', 150), ('long', 240), ('above', 100)],
        isMine: isMine,
        isRtl: isRtl,
      );
      final place = tester.getRect(look('long'));
      expect(freeIsRight ? place.left : 400 - place.right, 0);
      // The first one points to its writer.
      expect(at(tester, 'above'), (
        freeTop: _round,
        top: _small,
        freeBottom: _small,
        bottom: _small,
      ));
      expect(at(tester, 'long'), (
        freeTop: _round,
        top: _small,
        freeBottom: _round,
        bottom: _small,
      ));
      // The last one ends the block.
      expect(at(tester, 'below'), (
        freeTop: _small,
        top: _small,
        freeBottom: _round,
        bottom: _round,
      ));

      // It is drawn so, too: what is cut off at the corners is empty.
      final data = await shoot(tester);
      final free = freeIsRight ? place.right - 4 : place.left + 4;
      final other = freeIsRight ? place.left + 4 : place.right - 4;
      for (final (y, name) in [
        (place.top + 2, 'above'),
        (place.bottom - 3, 'below'),
      ]) {
        expect(isEmpty(data, free, y), isTrue, reason: '$name, free');
        expect(isEmpty(data, other, y), isFalse, reason: name);
      }
      final short = tester.getRect(look('below'));
      expect(
        isEmpty(
          data,
          freeIsRight ? short.right - 4 : short.left + 4,
          short.top + 2,
        ),
        isFalse,
      );
    });

    testWidgets('equally long ones have small corners, $who', (tester) async {
      await show(
        tester,
        [('c', 200), ('b', 200), ('a', 200)],
        isMine: isMine,
        isRtl: isRtl,
      );
      expect(at(tester, 'b'), (
        freeTop: _small,
        top: _small,
        freeBottom: _small,
        bottom: _small,
      ));
      expect(at(tester, 'a').freeBottom, _small);
      expect(at(tester, 'c').freeTop, _small);
    });
  }

  testWidgets('a corner is as round as the step has room, without a leap', (
    tester,
  ) async {
    await show(tester, [('b', 200), ('a', 200)]);
    var last = 0.0;
    for (var more = 0.0; more <= 40; more += 2) {
      items.value = [('b', 200), ('a', 200 + more)];
      await tester.pump();
      final now = of(tester, 'a').freeBottom;
      expect(now, more.clamp(_small, _round));
      expect(now - last, inInclusiveRange(0, _small));
      last = now;
      expect(of(tester, 'b').freeTop, _small);
    }
  });

  testWidgets('three in a row go down like stairs', (tester) async {
    await show(tester, [('c', 100), ('b', 180), ('a', 260)]);
    expect(of(tester, 'a').freeBottom, _round);
    expect(of(tester, 'b').freeTop, _small);
    expect(of(tester, 'b').freeBottom, _round);
    expect(of(tester, 'c').freeTop, _small);
  });

  testWidgets('when a neighbour changes, both are right in the same frame', (
    tester,
  ) async {
    await show(tester, [('b', 100), ('a', 200)]);
    final place = tester.getRect(look('a'));
    final corner = place.bottomRight - const Offset(4, 3);
    expect(isEmpty(await shoot(tester), corner.dx, corner.dy), isTrue);
    // As a picture that has arrived, or an edit. Only the other one is built.
    items.value = [('b', 260), ('a', 200)];
    await tester.pump();
    expect(isEmpty(await shoot(tester), corner.dx, corner.dy), isFalse);
    expect(of(tester, 'a').freeBottom, _small);
    expect(of(tester, 'b').freeTop, _round);
  });

  testWidgets('the ring of the keyboard has the same corners', (tester) async {
    await show(tester, [('b', 100), ('a', 200)], focused: 'a');
    // Outside a round corner, and in the picture where that is small.
    final place = tester.getRect(look('a'));
    final corner = place.bottomRight - const Offset(4, 3);
    Future<int> color() async =>
        (await shoot(tester))
            .getUint32((corner.dy.floor() * 400 + corner.dx.floor()) * 4);
    expect(await color(), isNot(anyOf(0xFFFFFFFF, 0x885533FF)));
    items.value = [('b', 260), ('a', 200)];
    await tester.pump();
    expect(await color(), 0x885533FF);
  });

  testWidgets('a new one changes the corners little by little', (tester) async {
    await show(tester, [('a', 200)]);
    expect(of(tester, 'a').freeBottom, _round);
    items.value = [('b', 200), ('a', 200)];
    await tester.pump();
    expect(of(tester, 'a').freeBottom, _round);
    await tester.pump(AppDurations.fast * 0.5);
    expect(of(tester, 'a').freeBottom, inExclusiveRange(_small, _round));
    await tester.pumpAndSettle();
    expect(of(tester, 'a').freeBottom, _small);
    // The one below was taken back.
    items.value = [('a', 200)];
    await tester.pumpAndSettle();
    expect(of(tester, 'a').freeBottom, _round);
  });

  testWidgets('without motion they change at once', (tester) async {
    await show(tester, [('a', 200)], reduceMotion: true);
    items.value = [('b', 200), ('a', 200)];
    await tester.pump();
    expect(of(tester, 'a').freeBottom, _small);
  });

  testWidgets('one whose neighbour is out of the list, and comes back', (
    tester,
  ) async {
    await show(tester, [
      for (var i = 0; i < 60; i++) ('$i', i.isEven ? 120 : 240),
    ]);
    void check() {
      for (var i = 1; i < 59; i++) {
        if (look('$i').evaluate().isEmpty ||
            look('${i - 1}').evaluate().isEmpty ||
            look('${i + 1}').evaluate().isEmpty) {
          continue;
        }
        final corners = of(tester, '$i');
        final free = i.isEven ? _small : _round;
        expect((corners.freeTop, corners.freeBottom), (free, free));
      }
    }

    check();
    list.show('30');
    await tester.pumpAndSettle();
    check();
    // The list has two parts from here on, and they meet between two of a block.
    await tester.drag(find.byType(AppTimelineView), const Offset(0, -300));
    await tester.pumpAndSettle();
    check();
    list.toNewest();
    await tester.pumpAndSettle();
    check();
    // The one at the end of what is built has nobody to compare with.
    final built = [
      for (var i = 0; i < 60; i++)
        if (look('$i', isSeen: false).evaluate().isNotEmpty) i,
    ];
    expect(built.last, lessThan(59));
    expect(of(tester, '${built.last}').freeTop, _small);
  });

  testWidgets('larger text gives other widths, and other corners', (
    tester,
  ) async {
    await show(tester, [('b', 2), ('a', 5)], isWords: true);
    expect(of(tester, 'a').freeBottom, _round);
    // Both are as wide as they may be.
    items.value = [('b', 70), ('a', 70)];
    await tester.pumpAndSettle();
    expect(tester.getSize(look('a')), tester.getSize(look('b')));
    expect(of(tester, 'a').freeBottom, _small);
    // Turned, the shorter one fits on one line.
    items.value = [('b', 5), ('a', 9)];
    await tester.pumpAndSettle();
    final before = of(tester, 'a').freeBottom;
    tester.view.physicalSize = const Size(900, 400);
    await tester.pumpAndSettle();
    final step =
        tester.getSize(look('a')).width - tester.getSize(look('b')).width;
    expect(of(tester, 'a').freeBottom, step.clamp(_small, _round));
    expect(before, inInclusiveRange(_small, _round));
  });

  testWidgets('one alone is round and points to its writer, and nothing moves '
      'when a neighbour comes', (tester) async {
    await show(tester, [('a', 200)]);
    expect(of(tester, 'a'), (
      freeTop: _round,
      top: _small,
      freeBottom: _round,
      bottom: _round,
    ));
    final size = tester.getSize(look('a'));
    items.value = [('b', 90), ('a', 200)];
    await tester.pump();
    expect(tester.getSize(look('a')), size);
    await tester.pumpAndSettle();
    expect(tester.getSize(look('a')), size);
    expect(tester.getRect(look('b')).top - tester.getRect(look('a')).bottom, 1);
  });
}
