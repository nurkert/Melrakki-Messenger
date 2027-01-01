// SPDX-License-Identifier: AGPL-3.0-or-later
//
// When something moves in the lanes of a conversation, and that it is never in
// the way.
import 'dart:math' as math;

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/lanes/lanes_controller.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_ui/src/lanes/app_lane_field.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

final _phone = TargetPlatformVariant.only(TargetPlatform.iOS);
final _both = const TargetPlatformVariant({
  TargetPlatform.macOS,
  TargetPlatform.iOS,
});

void main() {
  late FakeTimeline timeline;
  late AppTester app;
  late List<String> roots;

  /// So many threads that take turns with the main lane. The oldest first.
  List<Message> talk(int threads, {int rounds = 6}) {
    final today = DateTime.now();
    final start = DateTime(today.year, today.month, today.day - 1, 8);
    var minute = 0;
    Message say(String text, {String? thread, String who = ben}) => message(
      text,
      sender: who,
      threadId: thread,
      time: start.add(Duration(minutes: 7 * minute++)),
    );
    final first = [for (var t = 0; t < threads; t++) say('Topic $t')];
    roots = [for (final root in first) root.id];
    return [
      ...first,
      for (var i = 0; i < rounds; i++) ...[
        for (var t = 0; t < threads; t++)
          say('Answer $i in $t', thread: roots[t], who: mira),
        say('Main $i ${'and more words ' * (i % 4)}'),
      ],
    ];
  }

  Future<void> start(WidgetTester tester, List<Message> messages) async {
    timeline = FakeTimeline(messages.reversed.toList())
      ..rights = const ChatRights(
        canSend: true,
        canReact: true,
        canStartThread: true,
        sendsThreads: true,
      );
    app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        chat('a', name: 'Hut in January', isDirect: false),
        chat('z', name: 'Somewhere else'),
      ],
    )..timelines['a'] = timeline;
    await app.start(size: isTouchPlatform ? phone : desktop);
    await app.unlock();
  }

  LanesController lanes() =>
      (app.phase as Unlocked).content.read(lanesProvider('a').notifier);
  LanesView view() => (app.phase as Unlocked).content.read(lanesProvider('a'));
  AppLaneMotion? motion(WidgetTester tester) => tester
      .widget<AppTimelineView>(find.byType(AppTimelineView))
      .lanes
      ?.motion;
  bool rowsMove(WidgetTester tester) => tester
      .renderObject<RenderLaneField>(find.byType(AppLaneField).first)
      .rowMotion
      .isRunning;
  Future<void> open(WidgetTester tester, String name) =>
      app.tap(find.text(name).first);
  Future<void> send(WidgetTester tester, String text) async {
    await tester.enterText(find.byType(EditableText).last, text);
    await tester.pump();
    final label = tester
        .widget<AppComposer>(find.byType(AppComposer))
        .sendLabel;
    await tester.tap(
      find.byWidgetPredicate((w) => w is AppPressable && w.label == label),
    );
    await tester.pump();
  }

  testWidgets('lanes grow once, and all words are there from the first frame', (
    tester,
  ) async {
    await start(tester, talk(2));
    Future<void> openNow() async {
      await tester.tap(find.text('Hut in January').first);
      for (var i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 1));
        if (find.byType(AppLaneField).evaluate().isNotEmpty) return;
      }
    }

    await openNow();
    expect(motion(tester)!.growth, isNotNull);
    expect(find.text('Answer 5 in 1', findRichText: true), findsWidgets);
    await app.settle();
    expect(motion(tester)!.isActive, isFalse);
    await open(tester, 'Somewhere else');
    await openNow();
    expect(motion(tester)!.isActive, isFalse);
    await app.settle();
    // After a lock nobody knows any more which chats were open.
    Set<String> grown() =>
        (app.phase as Unlocked).content.read(grownChatsProvider);
    final before = grown();
    expect(before, contains('a'));
    await app.lock();
    await app.unlock();
    expect(grown(), isNot(same(before)));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('a drop runs for what is sent here, once for each block', (
    tester,
  ) async {
    await start(tester, talk(2));
    await open(tester, 'Hut in January');
    // Somebody else, and the user on another device.
    timeline
      ..receive(message('Hello', sender: mira))
      ..receive(message('From my other device', sender: anna));
    await tester.pump();
    expect(motion(tester)!.isActive, isFalse);
    await app.settle();
    timeline.receive(message('And you?', sender: ben));
    await app.settle();
    await send(tester, 'One');
    expect(motion(tester)!.hasDrops, isTrue);
    // The words do not wait for it.
    expect(find.textContaining('One', findRichText: true), findsWidgets);
    // Neither does the next one, which goes on with the block.
    await tester.pump(const Duration(milliseconds: 50));
    await send(tester, 'Two');
    expect(find.textContaining('Two', findRichText: true), findsWidgets);
    await app.settle();
    expect(motion(tester)!.isActive, isFalse);
    await send(tester, 'Three');
    expect(motion(tester)!.isActive, isFalse);
    await app.settle();
  }, variant: _both);

  testWidgets('a lane that is finished curves back, also halfway and again', (
    tester,
  ) async {
    await start(tester, talk(2));
    await open(tester, 'Hut in January');
    final tab = view().tabs.last;
    expect(lanes().finish(tab), LaneEnd.done);
    await tester.pump();
    expect(motion(tester)!.endings.keys, [tab.lane]);
    await tester.pump(const Duration(milliseconds: 80));
    // Somebody writes in it.
    timeline.receive(message('Wait', sender: mira, threadId: tab.threadId));
    await tester.pump();
    expect(motion(tester)!.endings.values.single.goesOn, isTrue);
    await app.settle();
    expect(motion(tester)!.isActive, isFalse);
  }, variant: _both);

  testWidgets('nobody waits for rows that move', (tester) async {
    await start(tester, talk(3, rounds: 30));
    await open(tester, 'Hut in January');
    final list = find.byType(AppTimelineView);
    lanes().showOnly(view().tabs[1]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(rowsMove(tester), isTrue);
    // The field takes letters.
    await tester.enterText(find.byType(EditableText).last, 'Now');
    expect(find.text('Now'), findsOneWidget);
    // The list follows the finger from the first frame on.
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: list, matching: find.byType(Scrollable)).first,
        )
        .position;
    final before = position.pixels;
    final finger = await tester.startGesture(tester.getCenter(list));
    await finger.moveBy(const Offset(0, 40));
    await finger.moveBy(const Offset(0, 60));
    await tester.pump(const Duration(milliseconds: 16));
    expect(rowsMove(tester), isTrue);
    expect(position.pixels, greaterThan(before + 50));
    await finger.up();
    await app.settle();
    expect(rowsMove(tester), isFalse);
  }, variant: _both);

  testWidgets('a lane that fades has one colour down into its tab', (
    tester,
  ) async {
    await start(tester, talk(2));
    await open(tester, 'Hut in January');
    lanes().showOnly(view().tabs[1]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    final field = find.byType(AppLaneField).first;
    final AppLaneField(lanes: lines, :bottomPadding) = tester.widget(field);
    final place = tester.getRect(field);
    final x = place.left + lines.start;
    final begin = place.bottom - bottomPadding;
    final screen = tester.binding.renderViews.single;
    final colors = (await tester.runAsync(() async {
      final image = await (screen.debugLayer! as OffsetLayer).toImage(
        Offset.zero & screen.size * tester.view.devicePixelRatio,
      );
      final data = (await image.toByteData())!;
      final ratio = tester.view.devicePixelRatio;
      final width = image.width;
      image.dispose();
      return [
        for (var y = begin - 6; y < begin + AppLaneLines.fade + 2; y += 2)
          data.getUint32(
            ((y * ratio).floor() * width + (x * ratio).floor()) * 4,
          ),
      ];
    }))!;
    final ground = AppColors.light.window.toARGB32();
    expect(colors.first, isNot((ground << 8 | 0xFF) & 0xFFFFFFFF));
    expect(colors.toSet(), hasLength(1));
    await app.settle();
  }, variant: _phone);

  testWidgets('whatever happens on the way, it ends at rest', (tester) async {
    final random = math.Random(11);
    // More than there are places for.
    await start(tester, talk(6, rounds: 8));
    await open(tester, 'Hut in January');
    for (var step = 0; step < 150; step++) {
      final tabs = view().tabs;
      final tab = tabs[random.nextInt(tabs.length)];
      switch (random.nextInt(7)) {
        case 0:
          lanes().toggle(tab);
        case 1:
          lanes().showOnly(tab);
        case 2:
          lanes().showAll();
        case 3:
          if (tab.threadId != null && tabs.length > 3) lanes().finish(tab);
        case 4:
          timeline.receive(
            message(
              'New $step',
              sender: mira,
              threadId: random.nextBool()
                  ? null
                  : roots[random.nextInt(roots.length)],
            ),
          );
        case 5:
          await tester.fling(
            find.byType(AppTimelineView),
            Offset(0, random.nextBool() ? 200 : -200),
            2000,
          );
        case 6:
          await send(tester, 'Mine $step');
      }
      await tester.pump(Duration(milliseconds: random.nextInt(200)));
      expect(tester.takeException(), isNull, reason: 'step $step');
    }
    await app.settle();
    await app.settle();
    expect(motion(tester)?.isActive ?? false, isFalse);
    expect(rowsMove(tester), isFalse);
  }, variant: _both);

  testWidgets('the lock and another chat end what is on its way', (
    tester,
  ) async {
    await start(tester, talk(3));
    for (final end in [
      () => app.lock(),
      () => open(tester, 'Somewhere else'),
    ]) {
      await open(tester, 'Hut in January');
      lanes().showOnly(view().tabs[1]);
      await tester.pump();
      final moving = tester
          .renderObject<RenderLaneField>(find.byType(AppLaneField).first)
          .rowMotion;
      await tester.pump(const Duration(milliseconds: 60));
      // And something in the lines as well.
      lanes().finish(view().tabs.last);
      await tester.pump(const Duration(milliseconds: 60));
      expect(moving.isRunning && moving.hasLeaving, isTrue);
      await end();
      expect(tester.takeException(), isNull);
      await app.settle();
      expect(moving.isRunning || moving.hasLeaving, isFalse);
      if (app.phase is! Unlocked) await app.unlock();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

  testWidgets('at rest no frame is drawn', (tester) async {
    await start(tester, talk(3));
    await open(tester, 'Hut in January');
    lanes().showOnly(view().tabs[1]);
    await app.settle();
    lanes().showAll();
    await app.settle();
    var frames = 0;
    SchedulerBinding.instance.addPersistentFrameCallback((_) => frames++);
    for (var i = 0; i < 100; i++) {
      // Only what asks for a frame gets one.
      if (tester.binding.hasScheduledFrame) await tester.pump();
      await tester.runAsync(() async {});
      tester.binding.clock;
      await tester.binding.delayed(const Duration(milliseconds: 100));
    }
    expect(frames, 0);
  }, variant: _phone);

  testWidgets('with reduced motion everything is at its end at once', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await start(tester, talk(3));
    await tester.tap(find.text('Hut in January').first);
    for (var i = 0; i < 9; i++) {
      await tester.pump(const Duration(milliseconds: 1));
      if (find.byType(AppLaneField).evaluate().isEmpty) continue;
      expect(motion(tester)!.isActive, isFalse);
    }
    await app.settle();
    timeline.receive(message('Hello', sender: mira));
    await app.settle();
    await send(tester, 'One');
    expect(motion(tester)!.isActive, isFalse);
    lanes().finish(view().tabs.last);
    await tester.pump();
    expect(motion(tester)!.isActive, isFalse);
    lanes().showOnly(view().tabs[1]);
    await tester.pump();
    expect(rowsMove(tester), isFalse);
    await app.settle();
  }, variant: _both);

  testWidgets('a chat without threads has nothing that could move', (
    tester,
  ) async {
    await start(tester, talk(0));
    await open(tester, 'Hut in January');
    await send(tester, 'One');
    expect(find.byType(AppLaneField), findsNothing);
    await app.settle();
  }, variant: _both);
}
