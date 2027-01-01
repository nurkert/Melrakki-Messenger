// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

double _contrast(Color a, Color b) {
  final one = a.computeLuminance(), other = b.computeLuminance();
  return (math.max(one, other) + 0.05) / (math.min(one, other) + 0.05);
}

const _corners = AlwaysStoppedAnimation(BorderRadius.zero);

void main() {
  test('every word on a coloured ground keeps 4.5', () {
    final between = [
      for (var i = 0; i + 1 < AppOwnColors.lights.length; i++)
        for (var t = 0.0; t <= 1; t += 0.1)
          Color.lerp(AppOwnColors.lights[i], AppOwnColors.lights[i + 1], t)!,
    ];
    const own = AppColors.own;
    for (final ground in [
      ...between,
      AppOwnColors.green,
      AppOwnColors.indigo,
    ]) {
      for (final on in [ground, Color.alphaBlend(own.quoteOnAccent, ground)]) {
        for (final word in [own.text, own.textMuted, own.warning]) {
          expect(
            _contrast(Color.alphaBlend(word, on), on),
            greaterThanOrEqualTo(4.5),
            reason: '$word on $on',
          );
        }
      }
    }
  });

  final ground = GlobalKey();

  Future<Color> colorOf(WidgetTester tester) async {
    final box = ground.currentContext!.findRenderObject()! as RenderBox;
    final at = box.localToGlobal(box.size.center(Offset.zero));
    return (await tester.runAsync(() async {
      final layer = tester.binding.renderViews.first.debugLayer! as OffsetLayer;
      final image = await layer.toImage(
        at * tester.view.devicePixelRatio & const Size(1, 1),
      );
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      image.dispose();
      final bytes = data!.buffer.asUint8List();
      return Color.fromARGB(255, bytes[0], bytes[1], bytes[2]);
    }))!;
  }

  Future<ScrollController> show(
    WidgetTester tester, {
    AppOwnBubbles value = AppOwnBubbles.lights,
    AppearanceSettings settings = const AppearanceSettings(),
  }) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery.fromView(
          view: tester.view,
          child: AppTheme(
            settings: settings,
            child: AppOwnBubblesScope(
              value: value,
              child: ListView(
                controller: scroll,
                children: [
                  const SizedBox(height: 480),
                  AppOwnGround(
                    key: ground,
                    corners: _corners,
                    child: const SizedBox(height: 40),
                  ),
                  const SizedBox(height: 900),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return scroll;
  }

  testWidgets('takes the colour of its place, also while it scrolls', (
    tester,
  ) async {
    final scroll = await show(tester);
    final low = await colorOf(tester);
    scroll.jumpTo(470);
    await tester.pumpAndSettle();
    final high = await colorOf(tester);
    expect(high, isNot(low));
    expect(high.b, greaterThan(high.g)); // violet at the top
    expect(low.g, greaterThan(low.r)); // green at the bottom
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    expect(await colorOf(tester), low);
  });

  testWidgets('asks for no frame while nothing moves', (tester) async {
    final scroll = await show(tester);
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
    scroll.jumpTo(100);
    // One that moves it, one that paints it.
    expect(await tester.pumpAndSettle(), lessThanOrEqualTo(3));
  });

  testWidgets('one that the list only keeps asks for no frame', (tester) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: MediaQuery.fromView(
          view: tester.view,
          child: AppTheme(
            child: ListView(
              controller: scroll,
              children: const [
                _Kept(
                  child: AppOwnGround(
                    corners: _corners,
                    child: SizedBox(height: 40),
                  ),
                ),
                SizedBox(height: 5000),
              ],
            ),
          ),
        ),
      ),
    );
    scroll.jumpTo(4000);
    expect(await tester.pumpAndSettle(), lessThanOrEqualTo(3));
    expect(find.byType(AppOwnGround, skipOffstage: false), findsOneWidget);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('keeps one colour without motion', (tester) async {
    final scroll = await show(
      tester,
      settings: const AppearanceSettings(reduceMotion: true),
    );
    final before = await colorOf(tester);
    scroll.jumpTo(470);
    await tester.pumpAndSettle();
    expect(await colorOf(tester), before);
  });

  testWidgets('the plain one is black in the light mode and white in the dark '
      'one', (tester) async {
    for (final (brightness, color) in [
      (Brightness.light, AppColors.light.accent),
      (Brightness.dark, AppColors.dark.accent),
    ]) {
      await show(
        tester,
        value: AppOwnBubbles.plain,
        settings: AppearanceSettings(brightness: brightness),
      );
      await tester.pumpAndSettle();
      expect(await colorOf(tester), color);
    }
  });
}

class _Kept extends StatefulWidget {
  const _Kept({required this.child});

  final Widget child;

  @override
  State<_Kept> createState() => _KeptState();
}

class _KeptState extends State<_Kept> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}
