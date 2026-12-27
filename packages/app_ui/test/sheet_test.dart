// SPDX-License-Identifier: AGPL-3.0-or-later

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_ui/src/layers/app_place.dart' show AppPlaceState;
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

const frame = Duration(milliseconds: 16);
const phone = Size(390, 844);
const laptop = Size(1180, 740);

/// Three questions of different height. The second has a field.
class Questions extends StatefulWidget {
  const Questions({super.key, this.filler = 0, this.hint});

  /// Below the field.
  final String? hint;

  /// More lines on the second one.
  final int filler;

  @override
  State<Questions> createState() => QuestionsState();
}

class QuestionsState extends State<Questions> {
  final field = TextEditingController();
  final focus = FocusNode();
  int open = 1;
  int backs = 0;
  int left = 0;
  int presses = 0;
  int others = 0;
  bool isBusy = false;

  /// Whether a page goes when it is asked to.
  bool obeys = true;

  void show(int pages) => setState(() => open = pages);
  void work(bool value) => setState(() => isBusy = value);

  @override
  void dispose() {
    field.dispose();
    focus.dispose();
    super.dispose();
  }

  void _on() {
    presses++;
    if (open < 3) show(open + 1);
  }

  @override
  Widget build(BuildContext context) => AppSheet(
    onBack: isBusy
        ? null
        : () {
            backs++;
            if (obeys) show(open - 1);
          },
    onLeave: () => left++,
    backCorner: (back) => AppIconButton(
      icon: AppIcon(AppIcons.back),
      label: 'Back',
      onPressed: back,
    ),
    pages: [
      AppSheetPage(
        key: const ValueKey(1),
        title: 'First',
        text: 'One line.',
        button: AppSheetButton(label: 'Begin', onPressed: _on),
        below: [
          AppButton(
            label: 'Another way',
            kind: AppButtonKind.quiet,
            isWide: true,
            onPressed: () => others++,
          ),
        ],
      ),
      if (open > 1)
        AppSheetPage(
          key: const ValueKey(2),
          title: 'Second',
          text: 'A question with a field.',
          step: 'Step 1 of 2',
          focus: focus,
          children: [
            for (var i = 0; i < widget.filler; i++) Text('line $i'),
            AppTextField(
              label: 'Word',
              hint: widget.hint,
              isLabelInside: true,
              controller: field,
              focusNode: focus,
            ),
          ],
          button: AppSheetButton(label: 'Go on', onPressed: _on),
        ),
      if (open > 2)
        AppSheetPage(
          key: const ValueKey(3),
          title: 'Third',
          text: 'Something to read. ' * 14,
          step: 'Step 2 of 2',
          scene: const AppPlaceScene(lanes: [true, false, false, false]),
          button: AppSheetButton(label: 'Finish', onPressed: _on),
        ),
    ],
  );
}

void main() {
  late List<String> said;

  Future<QuestionsState> pump(
    WidgetTester tester, {
    Size size = phone,
    double keyboard = 0,
    int filler = 0,
    String? hint,
    TextDirection direction = TextDirection.ltr,
    AppearanceSettings settings = const AppearanceSettings(),
    Widget Function(Widget questions)? around,
  }) async {
    said = [];
    tester.binding.defaultBinaryMessenger.setMockDecodedMessageHandler<Object?>(
      SystemChannels.accessibility,
      (message) async {
        said.add(((message! as Map)['data'] as Map)['message'] as String);
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(
            SystemChannels.accessibility,
            null,
          ),
    );
    tester.view
      ..devicePixelRatio = 1
      ..physicalSize = size
      ..viewInsets = FakeViewPadding(bottom: keyboard);
    addTearDown(tester.view.reset);
    final questions = Questions(filler: filler, hint: hint);
    await tester.pumpWidget(
      WidgetsApp(
        color: AppColors.light.accent,
        localizationsDelegates: const [DefaultWidgetsLocalizations.delegate],
        builder: (_, _) => AppTheme(
          settings: settings,
          child: Directionality(
            textDirection: direction,
            child: ActionScope(
              registry: ActionRegistry(),
              keymap: Keymap.defaults,
              child: AppPlace(
                child: AppStage(child: around?.call(questions) ?? questions),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state(find.byType(Questions));
  }

  Rect sheet(WidgetTester tester) =>
      tester.state<AppPlaceState>(find.byType(AppPlace)).rect;

  Rect button(WidgetTester tester, String label) =>
      tester.getRect(find.widgetWithText(AppButton, label).first);

  /// How clear a text is, through everything around it.
  double clear(WidgetTester tester, String text) {
    if (find.text(text).evaluate().isEmpty) return 0;
    var opacity = 1.0;
    tester.element(find.text(text).first).visitAncestorElements((element) {
      if (element.widget case FadeTransition(opacity: final fade)) {
        opacity *= fade.value;
      }
      return true;
    });
    return opacity;
  }

  /// Every frame until nothing moves.
  Future<void> watch(WidgetTester tester, void Function() look) async {
    for (var i = 0; i < 200 && tester.binding.hasScheduledFrame; i++) {
      await tester.pump(frame);
      look();
    }
  }

  testWidgets('asks for no frame while nothing changes', (tester) async {
    for (final brightness in Brightness.values) {
      await tester.pumpWidget(const SizedBox());
      final state = await pump(
        tester,
        settings: AppearanceSettings(brightness: brightness),
      );
      expect(tester.binding.hasScheduledFrame, isFalse);
      state.show(3);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
      // A minute later, too.
      await tester.pump(const Duration(minutes: 1));
      expect(tester.binding.hasScheduledFrame, isFalse);
    }
  });

  testWidgets('begins in a window that has no size yet', (tester) async {
    late StateSetter set;
    var hasSize = false;
    await pump(
      tester,
      around: (questions) => StatefulBuilder(
        builder: (context, setState) {
          set = setState;
          return MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(size: hasSize ? phone : Size.zero),
            child: questions,
          );
        },
      ),
    );
    set(() => hasSize = true);
    await tester.pumpAndSettle();
    expect(sheet(tester).bottom, phone.height);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('words fade in their place, and nothing comes from the side', (
    tester,
  ) async {
    for (final size in [phone, laptop]) {
      await tester.pumpWidget(const SizedBox());
      final state = await pump(tester, size: size);
      final left = tester.getTopLeft(find.text('First')).dx;
      final before = sheet(tester);
      state.show(3);
      final heights = <double>[];
      await watch(tester, () {
        for (final word in ['First', 'Third']) {
          if (find.text(word).evaluate().isEmpty) continue;
          expect(tester.getTopLeft(find.text(word)).dx, left);
        }
        // The old words are gone before the new ones begin.
        expect(clear(tester, 'First') * clear(tester, 'Third'), 0);
        heights.add(sheet(tester).height);
        expect(sheet(tester).left, before.left);
      });
      expect(find.text('First'), findsNothing);
      expect(clear(tester, 'Third'), 1);
      // It grows on the way, without going back or beyond.
      for (var i = 1; i < heights.length; i++) {
        expect(heights[i], greaterThanOrEqualTo(heights[i - 1] - 0.01));
      }
      expect(heights.toSet().length, greaterThan(10));
      expect(heights.last, greaterThan(before.height + 50));
    }
  });

  testWidgets('the button stays, only its word changes', (tester) async {
    final state = await pump(tester);
    final element = tester.element(find.widgetWithText(AppButton, 'Begin'));
    var place = button(tester, 'Begin');
    await tester.tap(find.text('Begin'));
    var most = 0.0;
    await watch(tester, () {
      final now = tester.getRect(find.byElementPredicate((e) => e == element));
      most = [
        most,
        (now.top - place.top).abs(),
      ].reduce((a, b) => a > b ? a : b);
      place = now;
      expect(now.bottom, lessThanOrEqualTo(phone.height));
    });
    expect(state.open, 2);
    expect(find.widgetWithText(AppButton, 'Go on'), findsOneWidget);
    expect(find.widgetWithText(AppButton, 'Begin'), findsNothing);
    expect(most, lessThan(12), reason: 'no jump between two frames');
  });

  testWidgets('a hasty second press does not go past a page', (tester) async {
    final state = await pump(tester);
    final at = button(tester, 'Begin').center;
    await tester.tapAt(at);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(at);
    await tester.pumpAndSettle();
    expect((state.open, state.presses), (2, 1));
  });

  testWidgets('nor does it take another way of a page nobody has seen', (
    tester,
  ) async {
    // Then everything is in its place at once, and only the words fade.
    final state = await pump(
      tester,
      settings: const AppearanceSettings(reduceMotion: true),
    );
    for (final ms in [20, 60, 120]) {
      state
        ..show(2)
        ..others = 0;
      await tester.pumpAndSettle();
      state.show(1);
      await tester.pump();
      await tester.pump(Duration(milliseconds: ms));
      // Its words are not there yet, or have only begun to come.
      await tester.tap(find.text('Another way'), warnIfMissed: false);
      expect(state.others, 0, reason: '$ms');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Another way'));
      expect(state.others, 1);
    }
  });

  testWidgets('a change can be turned round at every moment', (tester) async {
    for (var at = 1; at < 40; at += 4) {
      await tester.pumpWidget(const SizedBox());
      final state = await pump(tester);
      final start = sheet(tester);
      state.show(3);
      for (var i = 0; i < at; i++) {
        await tester.pump(frame);
      }
      var before = sheet(tester);
      final word = clear(tester, 'First');
      state.show(1);
      await tester.pump();
      expect(sheet(tester), before, reason: 'it goes on from what is seen');
      expect(clear(tester, 'First'), word);
      await watch(tester, () {
        // 844 high in 0.4 s is about 80 for each frame at the most.
        expect((sheet(tester).height - before.height).abs(), lessThan(60));
        before = sheet(tester);
      });
      expect(sheet(tester), start);
      expect(clear(tester, 'First'), 1);
      expect(find.text('Third'), findsNothing);
    }
  });

  group('going back', () {
    testWidgets('by the corner, Esc, the mouse and the stage', (tester) async {
      final state = await pump(tester);
      final ways = <String, Future<void> Function()>{
        'corner': () => tester.tap(find.bySemanticsLabel('Back')),
        'Esc': () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
        'mouse': () => tester.tapAt(
          const Offset(300, 100),
          buttons: kBackMouseButton,
          kind: PointerDeviceKind.mouse,
        ),
        'command': () async =>
            ActionScope.registryOf(tester.element(find.byType(Questions)))
                .run(AppAction.goBack),
        'system': () => tester.binding.handlePopRoute(),
      };
      for (final MapEntry(key: name, value: back) in ways.entries) {
        state.show(3);
        await tester.pumpAndSettle();
        await back();
        await tester.pumpAndSettle();
        expect(state.open, 2, reason: name);
        await back();
        await tester.pumpAndSettle();
        expect(state.open, 1, reason: name);
      }
      expect(state.left, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      expect(state.left, 1, reason: 'the first page says what back means');
      state
        ..show(2)
        ..work(true);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(state.open, 2, reason: 'not while it works');
    });

    for (final direction in TextDirection.values) {
      testWidgets('a finger drives the change, ${direction.name}', (
        tester,
      ) async {
        final state = await pump(tester, direction: direction);
        final first = sheet(tester);
        state.show(3);
        await tester.pumpAndSettle();
        final third = sheet(tester);
        final way = direction == TextDirection.ltr ? 1.0 : -1.0;
        final edge = direction == TextDirection.ltr ? 4.0 : phone.width - 4;
        final finger = await tester.startGesture(Offset(edge, 300));
        await finger.moveBy(Offset(30 * way, 0));
        await tester.pump();
        await tester.pump();
        // 'Second' is on its way in, and the sheet between the two.
        await finger.moveBy(Offset(120 * way, 0));
        await tester.pump();
        final half = sheet(tester);
        expect(half.height, lessThan(third.height));
        expect(half.height, greaterThan(first.height - 60));
        expect(clear(tester, 'Third'), lessThan(1));
        expect(state.backs, 0);
        // It stays under the finger as long as that rests.
        await tester.pump(const Duration(seconds: 1));
        expect(sheet(tester), half);
        // And back again.
        await finger.moveBy(Offset(-150 * way, 0));
        await tester.pump();
        expect(sheet(tester).height, closeTo(third.height, 0.5));
        expect(clear(tester, 'Third'), 1);
        await finger.up();
        await tester.pumpAndSettle();
        expect((state.open, sheet(tester)), (3, third));
        expect(find.text('Second'), findsNothing);

        final next = await tester.startGesture(Offset(edge, 300));
        for (var i = 0; i < 10; i++) {
          await next.moveBy(Offset(30 * way, 0));
          await tester.pump(frame);
        }
        await next.up();
        var before = sheet(tester).height;
        await watch(tester, () {
          expect((sheet(tester).height - before).abs(), lessThan(40));
          before = sheet(tester).height;
        });
        expect((state.open, state.backs), (2, 1));
        expect(clear(tester, 'Second'), 1);
        expect(find.text('Third'), findsNothing);
      });
    }

    testWidgets('what a finger let go can be caught again', (tester) async {
      final state = await pump(tester);
      state.show(3);
      await tester.pumpAndSettle();
      final finger = await tester.startGesture(const Offset(4, 300));
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(const Offset(30, 0));
        await tester.pump(frame);
      }
      await finger.up();
      await tester.pump(frame);
      await tester.pump(frame);
      final again = await tester.startGesture(const Offset(200, 300));
      await tester.pump();
      final held = sheet(tester);
      await tester.pump(const Duration(milliseconds: 300));
      expect(sheet(tester), held);
      await again.moveBy(const Offset(-300, 0));
      await tester.pump(const Duration(milliseconds: 300));
      await again.moveBy(const Offset(-1, 0));
      await again.up();
      await tester.pumpAndSettle();
      expect((state.open, state.backs), (3, 0));
    });

    testWidgets('a page that has to stay comes back', (tester) async {
      final state = await pump(tester);
      state
        ..obeys = false
        ..show(3);
      await tester.pumpAndSettle();
      final third = sheet(tester);
      await tester.timedDragFrom(
        const Offset(4, 300),
        const Offset(380, 0),
        const Duration(milliseconds: 200),
      );
      await tester.pumpAndSettle();
      expect((state.open, state.backs), (3, 1));
      expect(sheet(tester), third);
      expect(clear(tester, 'Third'), 1);
    });

    testWidgets('with the preview of Android', (tester) async {
      final state = await pump(tester);
      state.show(3);
      await tester.pumpAndSettle();
      Future<void> send(String method, [double progress = 0]) =>
          tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            'flutter/backgesture',
            const StandardMethodCodec().encodeMethodCall(
              MethodCall(method, {
                'touchOffset': [5.0, 300.0],
                'progress': progress,
                'swipeEdge': 0,
              }),
            ),
            (_) {},
          );
      await send('startBackGesture');
      await tester.pump();
      await send('updateBackGestureProgress', 0.4);
      await tester.pump();
      expect(clear(tester, 'Third'), lessThan(1));
      await send('commitBackGesture');
      await tester.pumpAndSettle();
      expect((state.open, state.backs), (2, 1));
    });
  });

  testWidgets('with reduced motion the sheet is there at once', (tester) async {
    final state = await pump(
      tester,
      settings: const AppearanceSettings(reduceMotion: true),
    );
    state.show(3);
    await tester.pump();
    final there = sheet(tester);
    var frames = 0;
    await watch(tester, () {
      frames++;
      expect(sheet(tester), there);
    });
    expect(frames, lessThan(25), reason: 'only a short fade');
    expect(clear(tester, 'Third'), 1);
    expect(find.text('First'), findsNothing);
  });

  testWidgets('fading words are gone when the app is hidden', (tester) async {
    final state = await pump(tester);
    state.show(3);
    await tester.pump(frame);
    await tester.pump(frame);
    expect(find.text('First'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    // Without a frame that somebody asks for.
    await tester.idle();
    expect(find.text('First'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(clear(tester, 'Third'), 1);
  });

  testWidgets(
    'a phone that takes a picture of the app gets no words',
    (tester) async {
      await pump(tester);
      bool isSeen() => Visibility.of(tester.element(find.text('First')));
      Future<void> go(AppLifecycleState state) async {
        tester.binding.handleAppLifecycleStateChanged(state);
        await tester.idle();
      }

      expect(isSeen(), isTrue);
      await go(AppLifecycleState.inactive);
      expect(isSeen(), isTrue, reason: 'only a notice lies over it');
      await go(AppLifecycleState.hidden);
      // In a frame that nobody asked for: the app gets no others there.
      expect(isSeen(), isFalse);
      await go(AppLifecycleState.paused);
      expect(isSeen(), isFalse);
      await go(AppLifecycleState.hidden);
      await go(AppLifecycleState.inactive);
      await go(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(isSeen(), isTrue);
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets('nothing of a sheet outlives it', (tester) async {
    var isLocked = false;
    late StateSetter set;
    final state = await pump(
      tester,
      around: (questions) => StatefulBuilder(
        builder: (context, setState) {
          set = setState;
          return isLocked ? const AppPlaceAlone() : questions;
        },
      ),
    );
    state.show(3);
    await tester.pump(frame);
    set(() => isLocked = true);
    await tester.pump();
    for (final word in ['First', 'Third', 'Begin', 'Finish']) {
      expect(find.text(word), findsNothing);
    }
    // The sheet itself is out of sight as well.
    expect(sheet(tester).top, greaterThanOrEqualTo(phone.height));
    await tester.pumpAndSettle();
  });

  testWidgets('the keyboard goes to the field or to the title, and a screen '
      'reader is told once', (tester) async {
    final semantics = tester.ensureSemantics();
    final state = await pump(tester);
    expect(said, isEmpty, reason: 'the first page has no number');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(state.presses, 0, reason: 'nothing goes on by itself');
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(state.open, 2);
    expect(state.focus.hasFocus, isTrue);
    expect(said, ['Step 1 of 2. Second']);
    // The page only changes.
    state.work(true);
    await tester.pumpAndSettle();
    state.show(3);
    await tester.pumpAndSettle();
    expect(said, ['Step 1 of 2. Second', 'Step 2 of 2']);
    expect(
      tester.getSemantics(find.text('Third')),
      isSemantics(label: 'Third', isHeader: true, isFocused: true),
    );
    expect(find.bySemanticsLabel('Second'), findsNothing);
    semantics.dispose();
  });

  testWidgets('longer text scrolls on the sheet, with the button in reach', (
    tester,
  ) async {
    final state = await pump(
      tester,
      size: const Size(360, 640),
      keyboard: 260,
      filler: 30,
      settings: const AppearanceSettings(textScale: 2),
    );
    state.show(2);
    await tester.pumpAndSettle();
    const keys = 640.0 - 260;
    final go = button(tester, 'Go on');
    expect(go.bottom, lessThan(keys));
    expect(sheet(tester).top, greaterThanOrEqualTo(60));
    // The field has the keyboard, so it is seen above the button.
    final field = tester.getRect(find.byType(AppFieldFrame));
    expect(field.bottom, lessThanOrEqualTo(go.top));
    expect(field.top, greaterThan(sheet(tester).top));
    // The title can be reached again.
    await tester.drag(find.text('line 29'), const Offset(0, 3000));
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.text('Second')).top,
      greaterThan(sheet(tester).top),
    );
    expect(button(tester, 'Go on'), go);
  });

  testWidgets('a field whose hint is higher than the room is seen itself', (
    tester,
  ) async {
    final state = await pump(
      tester,
      size: const Size(360, 640),
      keyboard: 260,
      filler: 4,
      hint: 'Words that help. ' * 12,
      settings: const AppearanceSettings(textScale: 2),
    );
    state.show(2);
    await tester.pumpAndSettle();
    final field = tester.getRect(find.byType(AppFieldFrame));
    expect(field.top, greaterThan(sheet(tester).top));
    expect(field.bottom, lessThanOrEqualTo(button(tester, 'Go on').top));
  });

  testWidgets('the button does not jump when a field moves into view', (
    tester,
  ) async {
    final state = await pump(tester, size: const Size(360, 640), filler: 14);
    state.show(2);
    await tester.pump(const Duration(milliseconds: 100));
    var before = button(tester, 'Go on').top;
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    await tester.pump(frame);
    // It moves together with the keyboard, which comes at once here.
    before -= 200;
    await watch(tester, () {
      final now = button(tester, 'Go on').top;
      expect((now - before).abs(), lessThan(20));
      before = now;
    });
  });

  testWidgets('the sheet stands on the keyboard while that moves', (
    tester,
  ) async {
    final state = await pump(tester);
    state.show(2);
    await tester.pumpAndSettle();
    for (var up = 0.0; up <= 300; up += 30) {
      tester.view.viewInsets = FakeViewPadding(bottom: up);
      await tester.pump(frame);
      expect(sheet(tester).bottom, closeTo(phone.height - up, 40));
      expect(
        button(tester, 'Go on').bottom,
        lessThanOrEqualTo(phone.height - up + 40),
      );
    }
    await tester.pumpAndSettle();
    expect(sheet(tester).bottom, phone.height - 300);
  });

  testWidgets('follows the window at once when that gets another size', (
    tester,
  ) async {
    await pump(tester, size: laptop);
    for (final size in const [
      Size(1300, 800),
      Size(700, 900),
      Size(420, 520),
    ]) {
      tester.view.physicalSize = size;
      await tester.pump();
      final there = sheet(tester);
      await tester.pumpAndSettle();
      expect(sheet(tester), there);
      expect(there.right, lessThanOrEqualTo(size.width));
      expect(there.bottom, lessThanOrEqualTo(size.height));
    }
  });

  group('the sheet becomes the chats', () {
    Future<void Function()> open(
      WidgetTester tester, {
      required Size size,
      bool isMoment = false,
      bool hidesScene = false,
      bool reduces = false,
      Brightness? brightness,
    }) async {
      var isOpen = false;
      late StateSetter set;
      await pump(
        tester,
        size: size,
        settings: AppearanceSettings(
          reduceMotion: reduces,
          brightness: brightness,
        ),
        around: (questions) => StatefulBuilder(
          builder: (context, setState) {
            set = setState;
            return !isOpen
                ? questions
                : AppSheetOpened(
                    scene: const AppPlaceScene(),
                    isSplit: size.width > 760,
                    hidesScene: hidesScene || size.width <= 760,
                    isMoment: isMoment,
                    child: const Text('chats'),
                  );
          },
        ),
      );
      return () => set(() => isOpen = !isOpen);
    }

    testWidgets('on a phone it covers everything first', (tester) async {
      final go = await open(tester, size: phone);
      go();
      await watch(tester, () {
        if (clear(tester, 'chats') > 0) {
          expect(sheet(tester).top, lessThan(9));
        }
      });
      final place = tester.state<AppPlaceState>(find.byType(AppPlace));
      expect(clear(tester, 'chats'), 1);
      expect(sheet(tester), Offset.zero & phone);
      expect(place.isCovered, isTrue, reason: 'nothing is drawn below them');
    });

    testWidgets('the sheet has the colour of the chats when they come', (
      tester,
    ) async {
      PaintPattern paintsSheet(Color color) => paints
        ..something(
          (method, arguments) =>
              method == #drawRRect &&
              (arguments[1] as Paint).color.toARGB32() == color.toARGB32(),
        );
      final landscape = find
          .descendant(
            of: find.byType(AppPlace),
            matching: find.byType(CustomPaint),
          )
          .first;
      for (final (size, color) in [
        (phone, AppColors.dark.window),
        (laptop, AppColors.dark.pane),
      ]) {
        await tester.pumpWidget(const SizedBox());
        final go = await open(tester, size: size, brightness: Brightness.dark);
        expect(landscape, paintsSheet(AppColors.dark.dialog));
        go();
        await tester.pump();
        while (clear(tester, 'chats') == 0) {
          await tester.pump(frame);
        }
        expect(landscape, paintsSheet(color));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('on a computer it is the list beside the landscape', (
      tester,
    ) async {
      final go = await open(tester, size: laptop);
      go();
      await tester.pumpAndSettle();
      final place = tester.state<AppPlaceState>(find.byType(AppPlace));
      expect(sheet(tester), const Rect.fromLTWH(10, 10, 308, 720));
      expect(place.isCovered, isFalse);
    });

    testWidgets('coming back out of the chats it never cuts its words', (
      tester,
    ) async {
      for (final size in [laptop, phone, const Size(1920, 1080)]) {
        await tester.pumpWidget(const SizedBox());
        final go = await open(tester, size: size);
        go();
        await tester.pumpAndSettle();
        go();
        await tester.pump();
        final place = tester.state<AppPlaceState>(find.byType(AppPlace));
        final button = find.widgetWithText(AppButton, 'Begin');
        var waited = 0;
        while (tester.binding.hasScheduledFrame) {
          if (place.settled == 0) {
            waited++;
          } else {
            final words = tester.getRect(button);
            expect(words.right, lessThan(sheet(tester).right), reason: '$size');
            expect(words.left, greaterThan(sheet(tester).left));
            expect(words.bottom, lessThan(sheet(tester).bottom));
          }
          await tester.pump(frame);
        }
        expect(place.settled, 1);
        // The way is short, so nobody waits for long.
        expect(waited, inInclusiveRange(1, 24), reason: '$size');
      }
    });

    testWidgets('after the first start the landscape stands alone for a '
        'moment, and a touch ends that', (tester) async {
      for (final touches in [false, true]) {
        await tester.pumpWidget(const SizedBox());
        final go = await open(tester, size: phone, isMoment: true);
        go();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 900));
        expect(sheet(tester).top, greaterThan(phone.height));
        expect(clear(tester, 'chats'), 0);
        if (touches) {
          await tester.tapAt(const Offset(200, 200));
          await tester.pump();
        } else {
          await tester.pump(const Duration(milliseconds: 900));
        }
        await tester.pump(const Duration(milliseconds: 100));
        expect(sheet(tester).top, lessThan(phone.height));
        await tester.pumpAndSettle();
        expect(clear(tester, 'chats'), 1);
      }
    });

    testWidgets('with reduced motion there is no moment', (tester) async {
      final go = await open(tester, size: phone, isMoment: true, reduces: true);
      go();
      await tester.pump();
      expect(sheet(tester), Offset.zero & phone);
      await tester.pump(const Duration(milliseconds: 400));
      expect(clear(tester, 'chats'), 1);
    });
  });
}
