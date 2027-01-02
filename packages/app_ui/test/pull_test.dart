// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

class _Ticks implements AppHaptics {
  int count = 0;

  @override
  void mark() => count++;
}

/// A list of invented rows that can be pulled down.
class _Pull {
  _Pull(this.tester);

  final WidgetTester tester;
  final ticks = _Ticks();
  final scroll = ScrollController();
  final rows = ValueNotifier(30);
  final _picture = GlobalKey();
  int looks = 0;
  int builds = 0;
  Completer<AppPullNews>? answer;
  late TestGesture finger;

  static const head = 60.0;
  static const top = 88.0;

  /// The rule, whatever the code says.
  static const air = 20.0;
  static const news = (text: '3 new mails', isTrouble: false);
  static const size = Size(360, 640);

  Future<void> show({
    Brightness brightness = Brightness.light,
    double textScale = 1,
    bool isStill = false,
    bool isPlain = false,
    bool isOn = true,
  }) async {
    addTearDown(scroll.dispose);
    addTearDown(rows.dispose);
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery(
          data: MediaQueryData(
            size: size,
            textScaler: TextScaler.linear(textScale),
            disableAnimations: isStill,
            highContrast: isPlain,
          ),
          child: AppTheme(
            settings: AppearanceSettings(brightness: brightness),
            child: AppHapticsScope(
              haptics: ticks,
              child: RepaintBoundary(
                key: _picture,
                child: ValueListenableBuilder(
                  valueListenable: rows,
                  builder: (context, count, _) => AppPull(
                    onPull: !isOn
                        ? null
                        : () {
                            looks++;
                            return (answer = Completer()).future;
                          },
                    head: head,
                    top: top,
                    releaseText: 'Let go',
                    lookingText: 'Looking',
                    failedText: 'It did not work',
                    builder: (context, hold) {
                      builds++;
                      return CustomScrollView(
                        controller: scroll,
                        physics: hold.physics,
                        slivers: [
                          AppPullRoom(hold: hold, above: top),
                          SliverToBoxAdapter(
                            child: LayoutBuilder(
                              builder: (_, _) {
                                if (count > 30) {
                                  scroll.position.correctPixels(0);
                                }
                                return const SizedBox();
                              },
                            ),
                          ),
                          SliverList.builder(
                            itemCount: count,
                            itemBuilder: (_, i) => SizedBox(
                              key: ValueKey(i),
                              height: 50,
                              child: const SizedBox(),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// How far the first row is from where it rests.
  double get gap => tester.getTopLeft(find.byKey(const ValueKey(0))).dy - top;

  /// What a screen reader hears.
  bool says(String words) => find
      .byWidgetPredicate((w) => w is Semantics && w.properties.label == words)
      .evaluate()
      .isNotEmpty;

  bool get isThere => says('') || says('Let go') || says('Looking');

  /// Puts a finger down, and moves it so far that the list goes along.
  Future<void> touch() async {
    finger = await tester.startGesture(const Offset(180, 200));
    await finger.moveBy(const Offset(0, kTouchSlop));
    await finger.moveBy(const Offset(0, 4));
    await tester.pump(const Duration(milliseconds: 16));
  }

  Future<void> move(double by, {double step = 10}) async {
    for (var left = by.abs(); left > 0; left -= step) {
      final now = (left < step ? left : step) * by.sign;
      await finger.moveBy(Offset(0, now));
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  Future<void> frames(int count) async {
    for (var i = 0; i < count; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
  }

  /// Until nothing moves any more.
  Future<void> ends() => tester.pumpAndSettle(
    const Duration(milliseconds: 50),
    EnginePhase.sendSemanticsUpdate,
    const Duration(seconds: 20),
  );

  /// Pulls beyond the point and lets go.
  Future<void> start() async {
    await touch();
    await move(150);
    await finger.up();
    await frames(2);
  }

  /// Red, green, blue and alpha of each pixel. The ground is not drawn.
  Future<Uint8List> pixels() async => (await tester.runAsync(() async {
    final boundary =
        _picture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage();
    final data = await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    );
    image.dispose();
    return data!.buffer.asUint8List();
  }))!;

  /// Whether anything is drawn between [from] and [to] from the top.
  Future<bool> isDrawn(double from, double to) async {
    final all = await pixels();
    final width = size.width.toInt();
    for (var y = from.ceil(); y < to.floor(); y++) {
      for (var x = 0; x < width; x++) {
        if (all[4 * (y * width + x) + 3] > 2) return true;
      }
    }
    return false;
  }
}

void main() {
  final touch = TargetPlatformVariant.only(TargetPlatform.iOS);

  testWidgets('a list that changes while it is let go is looked at all the '
      'same', (tester) async {
    final pull = _Pull(tester);
    await pull.show();
    await pull.touch();
    await pull.move(300, step: 50);
    expect(pull.says('Let go'), isTrue);
    await pull.finger.up();
    // A mail comes, what is looked at keeps its place, and the list comes to rest
    // while it is laid out.
    pull.rows.value = 31;
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.pump();
    expect(pull.looks, 1);
    expect(pull.says('Looking'), isTrue);
    pull.answer!.complete(_Pull.news);
    await pull.ends();
    expect(pull.says('Looking'), isFalse);
  }, variant: touch);

  testWidgets('the list follows the finger exactly until letting go counts, '
      'and the way back is the same', (tester) async {
    final pull = _Pull(tester);
    await pull.show();
    await pull.touch();
    final first = pull.gap;
    await pull.move(100);
    expect(pull.gap, moreOrLessEquals(first + 100, epsilon: 0.1));
    await pull.move(100);
    final far = pull.gap;
    expect(far, inExclusiveRange(AppPull.reach + 20, first + 180));
    await pull.move(-150);
    expect(pull.gap, moreOrLessEquals(first + 50, epsilon: 2));
    await pull.finger.up();
    await pull.ends();
    expect(pull.gap, 0);
    expect(pull.looks, 0);
  }, variant: touch);

  testWidgets('from one point on the phone answers, and letting go counts', (
    tester,
  ) async {
    final pull = _Pull(tester);
    await pull.show();
    await pull.touch();
    await pull.move(AppPull.reach - 4 - pull.gap, step: 3);
    expect(pull.ticks.count, 0);
    expect(pull.says('Let go'), isFalse);
    await pull.move(5, step: 1);
    expect(pull.ticks.count, 1);
    expect(pull.says('Let go'), isTrue);
    await pull.move(40);
    expect(pull.ticks.count, 1);
    final before = pull.gap;
    await pull.finger.up();
    await pull.frames(1);
    // It is taken over where it is.
    expect(pull.gap, moreOrLessEquals(before, epsilon: 6));
    await pull.frames(60);
    expect(pull.looks, 1);
    expect(pull.gap, moreOrLessEquals(AppPull.reach, epsilon: 0.2));
  }, variant: touch);

  testWidgets('the strip goes on with the speed of the finger', (tester) async {
    final pull = _Pull(tester);
    await pull.show();
    await pull.touch();
    // The speed is known from the times of the events.
    for (var i = 1; i <= 6; i++) {
      await pull.finger.moveBy(
        const Offset(0, 24),
        timeStamp: Duration(milliseconds: 16 * i),
      );
      await pull.frames(1);
    }
    final last = pull.gap;
    await pull.finger.up();
    await pull.frames(2);
    final taken = pull.gap;
    expect(taken, greaterThan(last));
    await pull.frames(2);
    expect(pull.gap, greaterThan(taken + 3));
    await pull.frames(60);
    expect(pull.gap, moreOrLessEquals(AppPull.reach, epsilon: 0.2));
    pull.answer!.complete(_Pull.news);
    await pull.ends();
  }, variant: touch);

  testWidgets('a flick that ends before the point does nothing', (
    tester,
  ) async {
    final pull = _Pull(tester);
    await pull.show();
    await pull.touch();
    await pull.move(90, step: 45);
    await pull.finger.up();
    await pull.ends();
    expect(pull.looks, 0);
    expect(pull.ticks.count, 0);
    expect(pull.gap, 0);
    expect(pull.isThere, isFalse);
  }, variant: touch);

  testWidgets('who pushes back has changed their mind', (tester) async {
    final pull = _Pull(tester);
    await pull.show();
    await pull.touch();
    await pull.move(140);
    expect(pull.says('Let go'), isTrue);
    await pull.move(-60);
    expect(pull.says('Let go'), isFalse);
    await pull.move(60);
    expect(pull.says('Let go'), isTrue);
    expect(pull.ticks.count, 2);
    await pull.move(-80);
    await pull.finger.up();
    await pull.ends();
    expect(pull.looks, 0);
  }, variant: touch);

  testWidgets('a second pull while it looks only stretches', (tester) async {
    final pull = _Pull(tester);
    await pull.show();
    await pull.start();
    await pull.frames(60);
    await pull.touch();
    await pull.move(160);
    expect(pull.gap, greaterThan(AppPull.reach + 40));
    await pull.finger.up();
    await pull.frames(60);
    expect(pull.gap, moreOrLessEquals(AppPull.reach, epsilon: 0.2));
    expect(pull.looks, 1);
    pull.answer!.complete(_Pull.news);
    await pull.ends();
    expect(pull.gap, 0);
    // The next one counts again.
    await pull.start();
    expect(pull.looks, 2);
    await pull.frames(60);
    pull.answer!.complete(_Pull.news);
    await pull.ends();
  }, variant: touch);

  testWidgets('what closes can be caught, and pulled again', (tester) async {
    final pull = _Pull(tester);
    await pull.show();
    await pull.start();
    await pull.frames(60);
    pull.answer!.complete(_Pull.news);
    await pull.frames(8);
    expect(pull.gap, inExclusiveRange(30, AppPull.reach));
    final held = await tester.startGesture(const Offset(180, 200));
    await pull.frames(1);
    final at = pull.gap;
    await pull.frames(20);
    expect(pull.gap, at);
    await held.up();
    await pull.frames(8);
    await pull.touch();
    final from = pull.gap;
    await pull.move(40);
    expect(pull.gap, moreOrLessEquals(from + 40, epsilon: 0.1));
    await pull.move(120);
    await pull.finger.up();
    await pull.frames(2);
    expect(pull.looks, 2);
    await pull.frames(60);
    pull.answer!.complete(_Pull.news);
    await pull.ends();
    expect(pull.gap, 0);
  }, variant: touch);

  for (final (name, scale, isStill, isPlain) in [
    ('', 1.0, false, false),
    ('in the largest letters', 3.1, false, false),
    ('without motion', 2.0, true, false),
    ('in high contrast', 2.0, false, true),
  ]) {
    for (final brightness in Brightness.values) {
      testWidgets('there is clear air above the list and below the head '
          '$name ${brightness.name}', (tester) async {
        final pull = _Pull(tester);
        await pull.show(
          brightness: brightness,
          textScale: scale,
          isStill: isStill,
          isPlain: isPlain,
        );
        // Beyond it only the last light falls on the snow.
        Future<void> clear({bool words = false}) async {
          final row = _Pull.top + pull.gap;
          expect(
            await pull.isDrawn(row - _Pull.air + 1, row),
            isFalse,
            reason: 'above the list at ${pull.gap}',
          );
          expect(await pull.isDrawn(0, _Pull.head), isFalse, reason: 'head');
        }

        await pull.touch();
        var wasDrawn = false;
        for (var i = 0; i < 14; i++) {
          await pull.move(16);
          await clear();
          wasDrawn |= await pull.isDrawn(_Pull.head, _Pull.top + pull.gap);
        }
        expect(wasDrawn, isTrue);
        await pull.finger.up();
        for (var i = 0; i < 6; i++) {
          await pull.frames(8);
          await clear();
        }
        pull.answer!.complete((
          text: 'No connection. It tries again by itself.',
          isTrouble: true,
        ));
        await pull.frames(2);
        final words = find.textContaining('No connection');
        for (var i = 0; i < 8; i++) {
          await pull.frames(6);
          await clear();
          expect(
            tester.getRect(words).bottom,
            lessThanOrEqualTo(_Pull.top + pull.gap - _Pull.air + 0.1),
          );
        }
        expect(
          tester.getRect(words).top,
          greaterThanOrEqualTo(_Pull.head + 20),
        );
        await pull.ends();
      }, variant: touch);
    }
  }

  testWidgets('the sky comes with the finger and not by itself', (
    tester,
  ) async {
    final pull = _Pull(tester);
    await pull.show();
    await pull.touch();
    await pull.move(70);
    await pull.frames(2);
    final before = await pull.pixels();
    expect(tester.binding.hasScheduledFrame, isFalse);
    await pull.frames(60);
    expect(await pull.pixels(), before);
    await pull.move(20);
    expect(await pull.pixels(), isNot(before));
    await pull.finger.up();
    await pull.ends();
  }, variant: touch);

  testWidgets('while it looks the lights wander, nothing is built, and '
      'afterwards nothing runs', (tester) async {
    final pull = _Pull(tester);
    await pull.show();
    await pull.start();
    await pull.frames(60);
    final before = await pull.pixels();
    final builds = pull.builds;
    await pull.frames(60);
    expect(await pull.pixels(), isNot(before));
    expect(pull.builds, builds);
    pull.answer!.complete(_Pull.news);
    await pull.ends();
    // What it says and that it is over, and not each frame between.
    expect(pull.builds, lessThanOrEqualTo(builds + 2));
    expect(tester.binding.hasScheduledFrame, isFalse);
    expect(pull.isThere, isFalse);
    expect(await pull.isDrawn(0, _Pull.size.height), isFalse);
  }, variant: touch);

  testWidgets('it says what has come, or that it did not work', (tester) async {
    final pull = _Pull(tester);
    await pull.show();
    await pull.start();
    await pull.frames(60);
    // The picture says it, and a screen reader the same in words.
    expect(find.text('Looking'), findsNothing);
    expect(pull.says('Looking'), isTrue);
    pull.answer!.complete(_Pull.news);
    await pull.frames(50);
    expect(find.text('3 new mails'), findsOneWidget);
    expect(pull.says('3 new mails'), isTrue);
    await pull.ends();
    expect(find.text('3 new mails'), findsNothing);

    await pull.start();
    await pull.frames(60);
    pull.answer!.completeError(StateError('invented'));
    await pull.frames(50);
    final words = tester.widget<Text>(find.text('It did not work'));
    expect(words.style!.color, AppColors.light.warning);
    await pull.ends();
    expect(pull.gap, 0);
  }, variant: touch);

  testWidgets('without motion it is a still picture with words', (
    tester,
  ) async {
    final pull = _Pull(tester);
    await pull.show(isStill: true);
    await pull.start();
    final open = pull.gap;
    expect(open, greaterThan(AppPull.reach));
    expect(find.text('Looking'), findsOneWidget);
    await pull.frames(60);
    expect(pull.gap, open);
    expect(tester.binding.hasScheduledFrame, isFalse);
    pull.answer!.complete(_Pull.news);
    await pull.frames(10);
    expect(find.text('3 new mails'), findsOneWidget);
    expect(pull.gap, open);
    // The list moves once, at the end.
    final seen = <double>{};
    for (var i = 0; i < 200; i++) {
      await pull.frames(1);
      seen.add(pull.gap);
    }
    expect(seen, {open, 0});
    expect(pull.isThere, isFalse);
  }, variant: touch);

  testWidgets('it can go away at any moment', (tester) async {
    for (final moment in ['pulls', 'looks', 'says', 'closes']) {
      final pull = _Pull(tester);
      await pull.show();
      await pull.touch();
      await pull.move(150);
      if (moment != 'pulls') {
        await pull.finger.up();
        await pull.frames(60);
      }
      if (moment == 'says' || moment == 'closes') {
        pull.answer!.complete(_Pull.news);
        await pull.frames(moment == 'says' ? 10 : 100);
      }
      await tester.pumpWidget(const SizedBox());
      if (moment == 'pulls') await pull.finger.up();
      if (moment == 'looks') pull.answer!.complete(_Pull.news);
      await tester.pump(const Duration(seconds: 5));
      expect(tester.takeException(), isNull, reason: moment);
    }
  }, variant: touch);

  testWidgets('with nothing to look for the list only gives way', (
    tester,
  ) async {
    final pull = _Pull(tester);
    await pull.show(isOn: false);
    await pull.touch();
    await pull.move(200);
    expect(pull.gap, greaterThan(40));
    expect(pull.isThere, isFalse);
    expect(await pull.isDrawn(0, _Pull.size.height), isFalse);
    await pull.finger.up();
    await pull.ends();
    expect(pull.looks, 0);
    expect(pull.ticks.count, 0);
  }, variant: touch);

  testWidgets('scrolled away while it looks, the strip goes with the list', (
    tester,
  ) async {
    final pull = _Pull(tester);
    await pull.show();
    await pull.start();
    await pull.frames(60);
    await pull.touch();
    await pull.move(-90);
    expect(pull.gap, lessThan(AppPull.reach - 60));
    final row = _Pull.top + pull.gap;
    expect(await pull.isDrawn(row - _Pull.air + 1, row), isFalse);
    await pull.move(-200);
    expect(await pull.isDrawn(0, _Pull.size.height), isFalse);
    await pull.finger.up();
    pull.answer!.complete(_Pull.news);
    await pull.ends();
    expect(pull.isThere, isFalse);
  }, variant: touch);
}
