// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const _size = Size(400, 700);

/// The light around what somebody went to.
void main() {
  final whole = GlobalKey();
  late ValueNotifier<List<String>> items;
  // It has come down again, and the ring is whole.
  final top = AppDurations.lit * 0.5;

  Future<AppTimelineController> show(
    WidgetTester tester,
    Widget Function(int i) itemOf, {
    int count = 60,
    bool isDark = false,
    bool reduceMotion = false,
    double topPadding = 100,
    double bottomPadding = 80,
  }) async {
    tester.view
      ..physicalSize = _size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppTimelineController();
    items = ValueNotifier([for (var i = 0; i < count; i++) '$i']);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(size: _size, disableAnimations: reduceMotion),
          child: ActionScope(
            registry: ActionRegistry(),
            keymap: Keymap.defaults,
            child: AppTheme(
              settings: AppearanceSettings(
                brightness: isDark ? Brightness.dark : Brightness.light,
              ),
              child: Overlay.wrap(
                child: RepaintBoundary(
                  key: whole,
                  child: Builder(
                    builder: (context) => ColoredBox(
                      color: AppTheme.of(context).colors.window,
                      child: ValueListenableBuilder(
                        valueListenable: items,
                        builder: (context, ids, _) => AppTimelineView(
                          ids: ids,
                          controller: controller,
                          toNewestLabel: (_) => 'Newest',
                          topPadding: topPadding,
                          bottomPadding: bottomPadding,
                          itemBuilder: (_, i) => Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 10,
                            ),
                            child: itemOf(int.parse(ids[i])),
                          ),
                        ),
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
    return controller;
  }

  Future<ByteData> shoot(WidgetTester tester) async =>
      (await tester.runAsync(() async {
        final box =
            whole.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await box.toImage();
        final data = await image.toByteData(
          format: ui.ImageByteFormat.rawStraightRgba,
        );
        image.dispose();
        return data!;
      }))!;

  Color at(ByteData data, Offset place) {
    final i = (place.dy.round() * _size.width.toInt() + place.dx.round()) * 4;
    return Color.fromARGB(
      data.getUint8(i + 3),
      data.getUint8(i),
      data.getUint8(i + 1),
      data.getUint8(i + 2),
    );
  }

  /// How far a colour is towards green, compared with the ground.
  double greenOf(Color color) => color.g - (color.r + color.b) / 2;

  Widget bubble(
    int i, {
    bool isMine = false,
    bool isQuiet = false,
    bool isFocused = false,
    String? text,
    AppBubbleMedia? media,
  }) => AppBubble(
    text: text ?? 'message $i',
    isMine: isMine,
    isQuiet: isQuiet,
    isFocused: isFocused,
    media: media,
    semanticLabel: 'message $i',
  );
  Rect placeOf(WidgetTester tester, int i) => tester.getRect(
    find.byWidgetPredicate(
      (w) => w is AppBubbleLook && w.bubble.semanticLabel == 'message $i',
    ),
  );

  for (final isDark in [false, true]) {
    for (final (name, build) in [
      ('a message', (int i) => bubble(i)),
      ('an own message', (int i) => bubble(i, isMine: true)),
      ('a deleted one or a notice', (int i) => bubble(i, isQuiet: true)),
      (
        'a picture, an album or a poll',
        (int i) => bubble(
          i,
          text: '',
          media: AppBubbleMedia(
            width: (_) => 180,
            isFlush: true,
            builder: (_, width) => SizedBox(
              width: width,
              height: 120,
              child: const ColoredBox(color: Color(0xFF885533)),
            ),
          ),
        ),
      ),
      (
        'a sticker',
        (int i) => bubble(
          i,
          text: '',
          media: AppBubbleMedia(
            width: (_) => 100,
            isBare: true,
            builder: (_, width) => SizedBox(
              width: width,
              height: 100,
              // In a layer of its own, as every picture that can fade in.
              child: const AnimatedOpacity(
                opacity: 1,
                duration: AppDurations.base,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: Color(0xFF885533),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ]) {
      testWidgets('$name gets a ring in its shape and nothing beside it'
          '${isDark ? ', dark' : ''}', (tester) async {
        final controller = await show(tester, build, isDark: isDark);
        final before = await shoot(tester);
        controller.show('2');
        await tester.pump();
        await tester.pump(top);
        final during = await shoot(tester);
        final place = placeOf(tester, 2);
        // Right beside its longer sides, by the middle of the pixels.
        final step = name == 'a sticker' ? 1.0 : 2.0;
        for (final beside in [
          place.centerLeft - Offset(step + 1, 0),
          place.centerRight + Offset(step, 0),
        ]) {
          expect(
            greenOf(at(during, beside)) - greenOf(at(before, beside)),
            greaterThan(0.15),
            reason: '$beside',
          );
        }
        // Not across the whole width.
        final other = place.left < 100
            ? Offset(390, place.center.dy)
            : Offset(10, place.center.dy);
        expect(at(during, other), at(before, other));
        // What it says is as before, once it has come down.
        await tester.pump(AppDurations.lit * 0.05);
        final down = await shoot(tester);
        expect(at(down, place.center), at(before, place.center));
        // A sticker has no box: its corner stays dark.
        if (name == 'a sticker') {
          final corner = place.topLeft + const Offset(1, 1);
          expect(
            greenOf(at(down, corner)),
            lessThan(
              greenOf(at(down, place.centerLeft - const Offset(2, 0))) / 2,
            ),
          );
        }
        await tester.pumpAndSettle();
        final after = await shoot(tester);
        expect(
          after.buffer.asUint8List(),
          before.buffer.asUint8List(),
          reason: 'nothing is left of it',
        );
      });
    }
  }

  /// How large the bubble is drawn.
  double drawn(WidgetTester tester, int i) {
    final box = tester.renderObject<RenderBox>(
      find.byWidgetPredicate(
        (w) => w is AppBubbleLook && w.bubble.semanticLabel == 'message $i',
      ),
    );
    return MatrixUtils.transformRect(
          box.getTransformTo(null),
          Offset.zero & box.size,
        ).width /
        box.size.width;
  }

  testWidgets('without motion the ring is there at once and does not move', (
    tester,
  ) async {
    final controller = await show(tester, bubble, reduceMotion: true);
    final before = await shoot(tester);
    controller.show('2');
    await tester.pump();
    final place = placeOf(tester, 2);
    final first = await shoot(tester);
    final beside = place.centerLeft - const Offset(3, 0);
    expect(at(first, beside), isNot(at(before, beside)));
    // Where it would be lifted most.
    await tester.pump(AppDurations.lit * 0.18);
    final lifted = await shoot(tester);
    expect(lifted.buffer.asUint8List(), first.buffer.asUint8List());
    await tester.pump(AppDurations.lit * 0.3);
    final later = await shoot(tester);
    expect(later.buffer.asUint8List(), first.buffer.asUint8List());
  });

  testWidgets('the ring of the keyboard waits until the light is out', (
    tester,
  ) async {
    final controller = await show(tester, (i) => bubble(i, isFocused: i == 2));
    bool hasRing() => tester
        .widgetList<AppFocusRing>(find.byType(AppFocusRing))
        .any((ring) => ring.isVisible);
    expect(hasRing(), isTrue);
    controller.show('2');
    await tester.pump();
    await tester.pump(top);
    expect(hasRing(), isFalse);
    await tester.pumpAndSettle();
    expect(hasRing(), isTrue);
  });

  testWidgets('one goes out when another is lit, and none comes again', (
    tester,
  ) async {
    final controller = await show(tester, bubble);
    final before = await shoot(tester);
    controller.show('2');
    await tester.pump();
    await tester.pump(top);
    controller.show('4');
    await tester.pump();
    await tester.pump(top);
    final now = await shoot(tester);
    Offset beside(int i) => placeOf(tester, i).centerLeft - const Offset(3, 0);
    expect(at(now, beside(2)), at(before, beside(2)));
    expect(at(now, beside(4)), isNot(at(before, beside(4))));
    // Far away and back, by scrolling alone.
    await tester.pumpAndSettle();
    controller.toOldest();
    await tester.pumpAndSettle();
    expect(find.text('message 4'), findsNothing);
    controller.toNewest();
    while (find.text('message 4').evaluate().isEmpty) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    Iterable<int?> shows() => tester
        .widgetList<AppLightUp>(find.byType(AppLightUp))
        .map((light) => light.shows);
    expect(shows(), everyElement(isNull));
    await tester.pumpAndSettle();
    final after = await shoot(tester);
    expect(at(after, beside(4)), at(before, beside(4)));
  });

  double beside(ByteData now, ByteData before, Rect place) {
    final at0 = place.centerLeft - const Offset(3, 0);
    return greenOf(at(now, at0)) - greenOf(at(before, at0));
  }

  testWidgets('it stays while messages come and lanes change', (tester) async {
    final controller = await show(tester, bubble);
    final before = await shoot(tester);
    controller.show('40');
    await tester.pump();
    items.value = ['61', '60', ...items.value];
    await tester.pump();
    await tester.pump();
    // All of them are built anew at another place.
    controller.hold();
    items.value = [
      for (final id in items.value)
        if (id != '39') id,
    ];
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    items.value = ['62', ...items.value];
    await tester.pump();
    await tester.pump(AppDurations.lit * 0.4);
    expect(
      beside(await shoot(tester), before, placeOf(tester, 40)),
      greaterThan(0.15),
    );
    await tester.pumpAndSettle();
  });

  testWidgets('of two jumps in one moment only the last one is lit', (
    tester,
  ) async {
    final controller = await show(tester, bubble);
    final before = await shoot(tester);
    controller
      ..show('50')
      ..show('3');
    await tester.pump();
    controller.show('30');
    await tester.pump();
    await tester.pump(top);
    expect(
      beside(await shoot(tester), before, placeOf(tester, 30)),
      greaterThan(0.15),
    );
    expect(
      tester
          .widgetList<AppLightUp>(find.byType(AppLightUp))
          .where((light) => light.shows != null),
      hasLength(1),
    );
    await tester.pumpAndSettle();
  });

  for (final target in ['3', '40']) {
    testWidgets('one higher than the screen begins in sight, $target', (
      tester,
    ) async {
      final controller = await show(
        tester,
        (i) => bubble(i, text: '$i' == target ? 'line\n' * 80 : null),
      );
      controller.show(target);
      await tester.pump();
      await tester.pump(top);
      await tester.pump(AppDurations.base);
      final place = placeOf(tester, int.parse(target));
      expect(place.height, greaterThan(_size.height));
      // Clear of what floats, with the ring above it.
      expect(place.top, inInclusiveRange(100 + 4, 160));
      // It hardly grows: a share of so much would be a leap.
      expect(drawn(tester, int.parse(target)), 1);
      await tester.pumpAndSettle();
    });
  }
}
