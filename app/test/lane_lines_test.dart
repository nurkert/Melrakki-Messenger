// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The lines of the lanes beside a conversation: when they come, that nothing
// jumps for them, and what a screen reader says instead.
import 'dart:math' as math;

import 'package:app/l10n/generated/app_localizations_de.dart';
import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/chats/timeline_rows.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/home/message_view.dart';
import 'package:app/src/lanes/lane_lines.dart';
import 'package:app/src/lanes/lanes_controller.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:app_ui/src/lanes/app_lane_field.dart';
import 'package:app_ui/src/lanes/app_lane_gutter.dart';
import 'package:app_ui/src/lanes/lane_geometry.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/sample_polls.dart';

const _rights = ChatRights(
  canSend: true,
  canReact: true,
  canStartThread: true,
  sendsThreads: true,
  canVote: true,
);

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);
final _phone = TargetPlatformVariant.only(TargetPlatform.iOS);
final _both = const TargetPlatformVariant({
  TargetPlatform.macOS,
  TargetPlatform.iOS,
});

void main() {
  late FakeTimeline timeline;
  // In the morning of the day before yesterday. A talk of some hours must not
  // reach midnight: a new day has a line of its own, which takes room.
  final today = DateTime.now();
  final start = DateTime(today.year, today.month, today.day - 2, 8);

  Message say(String text, int minute, {String who = ben, Message? thread}) =>
      message(
        text,
        sender: who,
        threadId: thread?.id,
        time: start.add(Duration(minutes: minute)),
      );

  /// So many messages of the main lane, the oldest first.
  List<Message> plain(int count, {int from = 0, String name = 'line'}) => [
    for (var i = 0; i < count; i++)
      say(
        '$name $i ${'and more words ' * (i % 5)}',
        from + i,
        who: i.isEven ? ben : mira,
      ),
  ];

  Future<AppTester> open(
    WidgetTester tester,
    List<Message> history, {
    List<Message> older = const [],
    Size? size,
    Map<String, int> unread = const {},
  }) async {
    timeline = FakeTimeline(
      history.reversed.toList(),
      older: older.reversed.toList(),
    )..rights = _rights;
    if (unread.isNotEmpty) timeline.unreadOf = unread;
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        chat('a', name: 'Hut in January', people: ['Ben'], isDirect: false),
      ],
    )..timelines['a'] = timeline;
    await app.start(
      size:
          size ??
          (defaultTargetPlatform == TargetPlatform.iOS ? phone : desktop),
    );
    await app.unlock();
    await app.tap(find.text('Hut in January'));
    return app;
  }

  /// How far the messages stand aside for the lanes. Zero without any.
  double inset(WidgetTester tester) {
    final gutters = find.byType(AppLaneGutter);
    if (gutters.evaluate().isEmpty) return 0;
    return {
      for (final gutter in tester.widgetList<AppLaneGutter>(gutters))
        gutter.inset,
    }.single;
  }

  Finder bubble(String text) => find.byWidgetPredicate(
    (w) => w is AppBubble && w.text.startsWith(text),
    description: 'bubble "$text"',
  );
  Rect look(WidgetTester tester, Finder bubble) => tester.getRect(
    find.descendant(of: bubble, matching: find.byType(AppBubbleLook)),
  );

  /// The messages in the free part of the view, by their text.
  Map<String, double> places(WidgetTester tester) => {
    for (final element in find.byType(AppBubble).evaluate())
      if (AppBubble.placeBelow(element.findAncestorStateOfType()!.context)
          case final place? when place.top > 120 && place.top < 560)
        (element.widget as AppBubble).text: place.top,
  };

  /// The column in which a lane is drawn.
  int? columnOf(AppLaneLines lanes, LaneId lane) {
    for (var i = 0; i < 12; i++) {
      for (final drawn in lanes.rowAt(i).graph!.lanes) {
        if (drawn.lane == lane) return drawn.column;
      }
    }
    return null;
  }

  group('a chat without threads', () {
    testWidgets('has nothing of the lanes', variant: _both, (tester) async {
      await open(tester, [
        ...plain(3),
        // A silence is nothing new there either.
        say('much later', 60 * 9),
      ]);
      expect(find.byType(AppLaneField), findsNothing);
      expect(find.byType(AppLaneGutter), findsNothing);
      expect(find.byType(LaneRowScope), findsNothing);
      expect(find.textContaining('No messages for'), findsNothing);
      expect(
        tester.widget<AppTimelineView>(find.byType(AppTimelineView)).lanes,
        isNull,
      );
    });

    testWidgets('and one answer is no lane yet', variant: _mac, (tester) async {
      final root = say('question', 0);
      await open(tester, [root, say('answer', 1, thread: root)]);
      expect(find.byType(AppLaneField), findsNothing);
      timeline.receive(say('second', 2, thread: root));
      await tester.pumpAndSettle();
      expect(find.byType(AppLaneField), findsWidgets);
      expect(inset(tester), greaterThan(20));
    });
  });

  group('the room for the lanes', () {
    testWidgets('is there before anybody can read', variant: _both, (
      tester,
    ) async {
      final root = say('question', 0);
      final app = await AppTester.create(tester);
      await app.createVault();
      timeline = FakeTimeline(
        [
          root,
          say('one', 1, thread: root),
          say('two', 2, thread: root),
        ].reversed.toList(),
      )..rights = _rights;
      app.account = FakeAccount(chats: [chat('a', name: 'Ben Brandt')])
        ..timelines['a'] = timeline;
      await app.start();
      await app.unlock();
      await tester.tap(find.text('Ben Brandt'));
      final seen = <double>{};
      for (var i = 0; i < 60; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 1)),
        );
        await tester.pump(const Duration(milliseconds: 8));
        if (find.byType(MessageView).evaluate().isNotEmpty) {
          seen.add(inset(tester));
        }
      }
      expect(seen, hasLength(1));
      expect(seen.single, greaterThan(0));
    });

    testWidgets(
      'does not change while somebody reads further up',
      variant: _both,
      (tester) async {
        for (final seed in [1, 2, 3]) {
          final random = math.Random(seed);
          final past = plain(60, name: 'past');
          final old = past[20];
          past.insertAll(30, [
            say('old one', 20, thread: old),
            say('old two', 21, thread: old),
          ]);
          final now = plain(50, from: 100);
          await open(tester, [
            ...past.skip(40),
            ...now,
          ], older: past.sublist(0, 40));
          final view = find.byType(AppTimelineView);
          await tester.drag(view, const Offset(0, 900));
          await tester.pumpAndSettle();
          final before = inset(tester);
          final widths = <double>{};
          var minute = 200;
          final roots = [now[10], now[20], now[30], now[40]];
          for (var step = 0; step < 40; step++) {
            final held = places(tester);
            switch (random.nextInt(4)) {
              case 0 || 1:
                final root = roots[random.nextInt(4)];
                timeline.receive(say('new $step', minute++, thread: root));
              case 2:
                timeline.receive(say('main $step', minute++));
              default:
                // Up, never back to the end.
                await tester.drag(view, const Offset(0, 120));
                await tester.pumpAndSettle();
                widths.add(inset(tester));
                continue;
            }
            for (var i = 0; i < 4; i++) {
              await tester.pump(const Duration(milliseconds: 16));
              widths.add(inset(tester));
              final moved = places(tester);
              for (final MapEntry(:key, :value) in held.entries) {
                expect(moved[key], closeTo(value, 0.01), reason: '$key $step');
              }
            }
          }
          expect(widths, {before}, reason: 'seed $seed');
          // Back at the end there is room for all of them.
          final scroll = tester.state<ScrollableState>(
            find.descendant(of: view, matching: find.byType(Scrollable)).first,
          );
          scroll.position.jumpTo(scroll.position.minScrollExtent);
          await tester.pumpAndSettle();
          expect(inset(tester), greaterThan(before));
          await tester.pumpWidget(const SizedBox());
        }
      },
    );

    testWidgets('comes at the end without a jump', variant: _both, (
      tester,
    ) async {
      // With the lanes the last hours without a message are said, below what
      // stands in the middle.
      final now = [...plain(37), ...plain(2, from: 38 + 8 * 60, name: 'late')];
      await open(tester, now);
      final scroll = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(AppTimelineView),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      // The end is in view, but it is not quite there.
      scroll.position.jumpTo(30);
      await tester.pumpAndSettle();
      timeline.receive(say('one', 50 + 8 * 60, thread: now[35]));
      await tester.pumpAndSettle();
      scroll.position.jumpTo(scroll.position.minScrollExtent + 30);
      await tester.pump();
      expect(inset(tester), 0);
      final before = places(tester);
      // The message there, not the one whose upper edge is closest.
      final list = tester.widget<AppTimelineView>(find.byType(AppTimelineView));
      final free = tester.getRect(find.byType(AppTimelineView));
      final at =
          (free.top + list.topPadding + free.bottom - list.bottomPadding) / 2;
      final middle = before.entries
          .where((place) => place.value <= at)
          .reduce((a, b) => a.value > b.value ? a : b);
      // Somebody answers a second time: the first line, and the tabs open.
      timeline.receive(say('two', 51 + 8 * 60, thread: now[35]));
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          places(tester)[middle.key],
          closeTo(middle.value, 0.01),
          reason: '${middle.key} in frame $i',
        );
      }
      expect(inset(tester), greaterThan(0));
    });

    testWidgets('and at the newest message the view follows', variant: _both, (
      tester,
    ) async {
      final now = plain(40);
      await open(tester, [...now, say('one', 50, thread: now[35])]);
      timeline.receive(say('two', 51, thread: now[35]));
      await tester.pumpAndSettle();
      expect(inset(tester), greaterThan(0));
      final field = tester.getRect(find.byType(AppLaneTabs));
      final newest = look(tester, bubble('two'));
      // It stands above the bend into the tab.
      expect(newest.bottom, lessThan(field.top - LaneGeometry.turn(1)));
      expect(field.top - newest.bottom, lessThan(110));
    });

    test('is asked for only when it is known', () {
      final root = message('root');
      final state = FakeTimeline([message('a', threadId: root.id), root]).state;
      expect(waitsForLanes(LanesView.none, state), isTrue);
      expect(
        waitsForLanes(LanesView.none, FakeTimeline([root]).state),
        isFalse,
      );
    });
  });

  testWidgets('the words name a thread where it begins, then its line does', (
    tester,
  ) async {
    final roots = [say('question', 0), say('other', 1, who: mira)];
    await open(tester, [
      ...roots,
      say('one', 10, thread: roots.first),
      say('two', 20, thread: roots.first, who: mira),
      say('three', 30, thread: roots.first),
      // One answer has no line of its own.
      say('alone', 40, thread: roots.last, who: mira),
    ]);
    final named = {
      for (final bubble in tester.widgetList<AppBubble>(find.byType(AppBubble)))
        bubble.text: bubble.lane != null,
    };
    expect(named, {
      'question': false,
      'other': false,
      'one': true,
      'two': false,
      'three': false,
      'alone': true,
    });
    // Somebody who only hears it is told with every message.
    for (final bubble in tester.widgetList<AppBubble>(find.byType(AppBubble))) {
      expect(
        bubble.semanticLabel.contains('Thread: '),
        !['question', 'other'].contains(bubble.text),
        reason: bubble.text,
      );
    }
  }, variant: _mac);

  testWidgets('nothing jumps when a thread turns out to begin further up', (
    tester,
  ) async {
    final root = say('question', 0);
    await open(
      tester,
      [
        ...plain(30, from: 40, name: 'before'),
        say('two', 90, thread: root),
        say('three', 91, thread: root, who: mira),
        ...plain(30, from: 100, name: 'after'),
      ],
      older: [
        root,
        say('one', 1, thread: root),
        ...plain(20, from: 2, name: 'first'),
      ],
    );
    AppBubble? bubble() => tester
        .widgetList<AppBubble>(find.byType(AppBubble))
        .where((b) => b.text == 'two')
        .firstOrNull;
    final view = tester.getRect(find.byType(AppTimelineView));
    final list = find.byType(AppTimelineView);
    // It stands below the middle, so what is read lies on it.
    while (bubble() == null ||
        tester.getRect(find.byWidget(bubble()!)).top < view.center.dy + 40) {
      await tester.drag(list, const Offset(0, 60));
      await tester.pumpAndSettle();
    }
    expect(bubble()!.lane, isNotNull);
    Map<String, double> tops() => {
      for (final e in find.byType(AppBubbleLook).evaluate())
        (e.widget as AppBubbleLook).bubble.text: tester
            .getRect(find.byWidget(e.widget))
            .top,
    };
    final before = tops();
    await timeline.loadOlder();
    await tester.pumpAndSettle();
    expect(bubble()!.lane, isNull);
    final now = tops();
    final read = before.entries.where(
      (e) => e.value < view.center.dy && now.containsKey(e.key),
    );
    expect(read, isNotEmpty);
    for (final MapEntry(:key, :value) in read) {
      expect(now[key], closeTo(value, 0.01), reason: key);
    }
  }, variant: _both);

  testWidgets('the first lane stands exactly above its tab', variant: _both, (
    tester,
  ) async {
    final root = say('question', 0);
    await open(tester, [
      root,
      say('one', 1, thread: root),
      say('two', 2, thread: root),
    ]);
    final lanes = tester
        .widget<AppTimelineView>(find.byType(AppTimelineView))
        .lanes!;
    final state = tester.state<AppLaneTabsState>(find.byType(AppLaneTabs));
    final view = tester.getRect(find.byType(AppTimelineView));
    final first = lanes.tabOf[const LaneId.main()]!;
    expect(state.endOf(first)!.dx, closeTo(view.left + lanes.start, 0.01));
    // Each lane has the tab of its own thread.
    expect(lanes.tabOf.keys.nonNulls.map((l) => l.isMain), [true, false]);
    expect(
      lanes.isSelected(const RowLane(lane: LaneId.main(), column: 0)),
      isTrue,
    );
    expect(
      lanes.isSelected(
        RowLane(lane: lanes.tabOf.keys.nonNulls.last, column: 1),
      ),
      isFalse,
    );
  });

  for (final direction in TextDirection.values) {
    testWidgets(
      'every lane arrives at its tab, ${direction.name}',
      variant: _both,
      (tester) async {
        final roots = [say('first', 0), say('second', 1), say('third', 2)];
        final app = await open(tester, [
          ...roots,
          for (final (i, root) in roots.indexed)
            for (var n = 0; n < 6; n++)
              say('answer $i $n', 3 + i + n, thread: root),
        ]);
        if (direction == TextDirection.rtl) {
          await app.showMirrored(
            UncontrolledProviderScope(
              container: (app.phase as Unlocked).content,
              child: ActionScope(
                registry: ActionRegistry(),
                keymap: Keymap.defaults,
                child: const ConversationView(chatId: 'a'),
              ),
            ),
          );
        }
        final layer =
            tester.binding.renderViews.single.debugLayer! as OffsetLayer;
        final size = tester.view.physicalSize;
        final shot = (await tester.runAsync(() async {
          final image = await layer.toImage(Offset.zero & size);
          return (image.width, (await image.toByteData())!);
        }))!;
        int at(double x, double y) => shot.$2.getUint32(
          ((y * 2).round() * shot.$1 + (x * 2).floor()) * 4,
        );
        int rgba(Color color) =>
            ((color.toARGB32() << 8) | (color.toARGB32() >> 24)) & 0xFFFFFFFF;
        final colors = AppColors.light;
        final view = tester.widget<AppTimelineView>(
          find.byType(AppTimelineView),
        );
        final state = tester.state<AppLaneTabsState>(find.byType(AppLaneTabs));
        final lanes = view.lanes!;
        final area = tester.getRect(find.byType(AppTimelineView));
        final isPhone = defaultTargetPlatform == TargetPlatform.iOS;
        for (final (place, color) in [
          colors.accent,
          colors.lane1,
          colors.lane2,
          if (isPhone) colors.textMuted else colors.lane3,
        ].indexed) {
          final id = lanes.tabOf.entries
              .firstWhere(
                (e) => e.key == null
                    ? place == 3
                    : e.key!.isMain
                    ? place == 0
                    : columnOf(lanes, e.key!) == place,
              )
              .value;
          final end = state.endOf(id)!;
          // Up from the tab, past the bends of the others: only its own colour
          // until it turns, so no lane crosses another.
          final level =
              end.dy -
              LaneGeometry.lead -
              LaneGeometry.corner -
              LaneGeometry.step * math.max(0, place - 1);
          for (var y = end.dy - 1; y > level + LaneGeometry.corner; y -= 0.5) {
            expect(at(end.dx, y), rgba(color), reason: 'tab $place at $y');
          }
          // And down its own column to there.
          final from = lanes.start + place * lanes.gap;
          final x = direction == TextDirection.ltr
              ? area.left + from
              : area.right - from;
          for (
            var y = level - LaneGeometry.corner - 12;
            y < level - LaneGeometry.corner;
            y += 0.5
          ) {
            expect(at(x, y), rgba(color), reason: 'lane $place at $y');
          }
          // Above the symbols there is nothing of them.
          for (var y = 64.0; y < view.topPadding - 1; y += 0.5) {
            expect(at(x, y), isNot(rgba(color)), reason: 'above $place at $y');
          }
        }
      },
    );
  }

  testWidgets('says that nobody wrote, once, with the day', variant: _mac, (
    tester,
  ) async {
    final root = say('question', 0);
    await open(tester, [
      root,
      say('one', 1, thread: root),
      say('two', 2, thread: root),
      say('five hours and more', 2 + 5 * 60 + 59),
      say('six hours', 2 + 11 * 60 + 59),
    ]);
    final labels = tester.widgetList<AppDayLabel>(
      find.byWidgetPredicate((w) => w is AppDayLabel && w.isSilence),
    );
    expect(labels.single.text, contains('No messages for 6 hours'));
    final texts = AppLocalizationsDe();
    expect(texts.silence(const Duration(hours: 23)), contains('23 Stunden'));
    expect(texts.silence(const Duration(hours: 47)), '1 Tag keine Nachrichten');
    expect(
      AppLocalizationsEn().silence(const Duration(days: 9)),
      'No messages for 9 days',
    );
  });

  test('a silence belongs to the row after it, also with an album', () {
    AttachmentContent picture() => AttachmentContent(
      kind: AttachmentKind.picture,
      name: 'a.jpg',
      width: 10,
      height: 10,
    );
    Message at(Duration time, [MessageContent? content]) =>
        message('x', time: DateTime.utc(2026).add(time), content: content);
    final messages = [
      at(const Duration(hours: 7, seconds: 10), picture()),
      at(const Duration(hours: 7), picture()),
      at(Duration.zero),
    ];
    final rows = TimelineRows(messages).rows;
    expect(rows.map((r) => r.album.length), [2, 0]);
    expect(rows.first.silence, const Duration(hours: 7));
    // Above the oldest one there could be more.
    expect(rows.last.silence, isNull);
    // A clock that is wrong makes no silence.
    expect(
      timelineRows([at(Duration.zero), at(const Duration(hours: 9))])
          .first
          .silence,
      isNull,
    );
  });

  test('an album has the lanes of all its pictures', () {
    const main = LaneId.main();
    const one = LaneId(LaneKind.thread, 'one');
    RowGraph graph({bool begins = false, bool runs = false}) => RowGraph([
      const RowLane(
        lane: main,
        column: 0,
        above: true,
        below: true,
        isNode: true,
      ),
      if (begins || runs)
        RowLane(
          lane: one,
          column: 1,
          above: runs,
          below: true,
          forkFrom: begins ? 0 : null,
        ),
    ], own: main);
    final pictures = [message('a'), message('b'), message('c')];
    final graphs = {
      pictures[0].id: graph(),
      pictures[1].id: graph(begins: true),
      pictures[2].id: graph(runs: true),
    };
    final row = MessageRow(
      pictures.first,
      album: pictures,
      startsDay: false,
      isFirst: true,
      isLast: true,
    );
    final lanes = RowLanes.of(row, (id) => graphs[id], const [0, 1]);
    expect(lanes.startsThread, isTrue);
    expect(lanes.isDrawn, isTrue);
    final thread = lanes.graph!.lanes.last;
    expect((thread.above, thread.below, thread.forkFrom), (false, true, 0));
    expect(RowLanes.of(row, (_) => null, const []).isDrawn, isFalse);
    // Also in a place that other lanes pass already.
    graphs[pictures[0].id] = graph(runs: true);
    expect(
      RowLanes.of(row, (id) => graphs[id], const [0, 1]).startsThread,
      isTrue,
    );
  });

  group('a screen reader', () {
    testWidgets('hears what the lines show', variant: _mac, (tester) async {
      final root = say('question', 0);
      await open(tester, [
        root,
        say('one', 1, thread: root),
        say('between', 2, who: mira),
        say('two', 3, thread: root),
      ]);
      final handle = tester.ensureSemantics();
      SemanticsData of(String text) => tester
          .getSemantics(
            find
                .descendant(of: bubble(text), matching: find.byType(Semantics))
                .first,
          )
          .getSemanticsData();
      expect(of('question').label, contains('A thread starts here'));
      expect(of('one').label, isNot(contains('starts here')));
      Iterable<String> actions(String text) =>
          tester.widget<AppBubble>(bubble(text)).spokenActions.keys;
      expect(
        actions('one'),
        containsAll([
          'Next message in this thread',
          'Previous message in this thread',
        ]),
      );
      expect(
        actions('between'),
        containsAll([
          'Next message in the conversation',
          'Previous message in the conversation',
        ]),
      );
      void run(String text, String action) =>
          tester.widget<AppBubble>(bubble(text)).spokenActions[action]!();
      String? focused() {
        final shown = tester
            .widgetList<AppBubble>(find.byType(AppBubble))
            .where((b) => b.isFocused);
        return shown.isEmpty ? null : shown.single.text;
      }

      run('one', 'Next message in this thread');
      await tester.pumpAndSettle();
      expect(focused(), 'two');
      run('two', 'Previous message in this thread');
      await tester.pumpAndSettle();
      expect(focused(), 'one');
      run('between', 'Previous message in the conversation');
      await tester.pumpAndSettle();
      expect(focused(), 'question');
      run('two', 'Next message in this thread');
      await tester.pump();
      expect(find.text('There is no other message there.'), findsOneWidget);
      await tester.pump(AppDurations.undo * 2);
      handle.dispose();
    });
  });

  testWidgets('focus and the menu of a message work beside lanes', (
    tester,
  ) async {
    final root = say('question', 0);
    final app = await open(tester, [
      root,
      say('one', 1, thread: root),
      say('two', 2, thread: root),
    ]);
    // The ring lies around the message, not around the row.
    final view = tester.widget<AppTimelineView>(find.byType(AppTimelineView));
    view.controller!.focusOlder();
    await app.settle();
    final ring = tester.getRect(
      find.descendant(
        of: bubble('two'),
        matching: find.byWidgetPredicate(
          (w) => w is AppFocusRing && w.isVisible,
        ),
      ),
    );
    expect(ring.left, greaterThan(view.lanes!.start));
    await app.tap(find.text('one'));
    expect(tester.takeException(), isNull);
  }, variant: _mac);

  testWidgets(
    'a poll in a thread takes votes and keeps its line',
    variant: _both,
    (tester) async {
      final root = say('question', 0);
      final poll = message(
        '',
        // Of somebody else than the one before, so that it has a node.
        sender: mira,
        threadId: root.id,
        time: start.add(const Duration(minutes: 2)),
        content: samplePoll('Lunch?', [
          'Soup',
          'Bread',
        ]).counted(someVotes([2, 1])),
      );
      final app = await open(tester, [
        root,
        say('one', 1, thread: root),
        poll,
        say('between', 3, who: mira),
        say('two', 4, thread: root),
      ]);
      final lanes = tester
          .widget<AppTimelineView>(find.byType(AppTimelineView))
          .lanes!;
      final view = tester.getRect(find.byType(AppTimelineView));
      double top() => tester
          .getRect(
            find.ancestor(
              of: find.byType(AppPoll),
              matching: find.byType(AppBubbleLook),
            ),
          )
          .top;

      /// The node of the thread lies beside the first line of the poll.
      Future<void> check(String what) async {
        final layer =
            tester.binding.renderViews.single.debugLayer! as OffsetLayer;
        final size = tester.view.physicalSize;
        final (width, data) = (await tester.runAsync(() async {
          final image = await layer.toImage(Offset.zero & size);
          final data = (await image.toByteData())!;
          final result = (image.width, data);
          image.dispose();
          return result;
        }))!;
        final color = AppColors.light.lane1.toARGB32();
        final rgba = ((color << 8) | (color >> 24)) & 0xFFFFFFFF;
        // Beside the line itself, where only the node is.
        final x = ((view.left + lanes.start + lanes.gap + 3) * 2).round();
        final seen = [
          for (var y = top() * 2; y < top() * 2 + 100; y++)
            if (data.getUint32((y.round() * width + x) * 4) == rgba) y / 2,
        ];
        expect(seen, isNotEmpty, reason: what);
        expect(
          (seen.first + seen.last) / 2 - top(),
          closeTo(20, 1.6),
          reason: what,
        );
      }

      await check('at first');
      Iterable<String> votes() =>
          timeline.calls.where((c) => c.startsWith('vote'));
      await tester.tap(find.text('Soup'));
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        await check('frame $i after a vote');
      }
      await app.settle();
      expect(votes(), hasLength(1));
      if (defaultTargetPlatform == TargetPlatform.macOS) {
        // The keys go to its answers, and past it to the next message.
        tester
            .widget<AppTimelineView>(find.byType(AppTimelineView))
            .controller!
            .show(poll.key, takesFocus: true);
        await app.settle();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await app.settle();
        await check('with the keyboard at an answer');
        await tester.sendKeyEvent(LogicalKeyboardKey.space);
        await app.settle();
        expect(votes(), hasLength(2));
        await check('after a vote by key');
      }
      // Nothing of an answer lies below the lanes.
      expect(
        tester.getRect(find.byType(AppPoll)).left,
        greaterThan(view.left + lanes.start + lanes.gap * 1.5),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'hundreds of lanes stay quick and in their place',
    variant: _phone,
    (tester) async {
      final roots = plain(300);
      final history = [
        ...roots,
        for (final (i, root) in roots.indexed) ...[
          say('first $i', 400 + 2 * i, thread: root),
          say('second $i', 401 + 2 * i, thread: root),
        ],
      ];
      final app = await open(tester, history);
      final view = tester.widget<AppTimelineView>(find.byType(AppTimelineView));
      // The main lane, two of their own, and one for all others.
      expect(view.lanes!.columns, [0, 1, 2, 3]);
      expect(find.byType(AppLaneGutter), findsWidgets);
      expect(view.lanes!.tabOf[null], AppLaneTabs.restId);
      await tester.drag(find.byType(AppTimelineView), const Offset(0, 400));
      await app.settle();
      expect(tester.takeException(), isNull);
      // The one that is chosen has the line of its place.
      final thread = timeline.state.messages.first.threadId;
      (app.phase as Unlocked).content
          .read(draftsProvider)
          .setThread('a', thread);
      await app.settle();
      final lanes = tester
          .widget<AppTimelineView>(find.byType(AppTimelineView))
          .lanes!;
      expect(lanes.isSelected(const RowLane(lane: null, column: 3)), isTrue);
      expect(lanes.tabOf[null], isNot(AppLaneTabs.restId));
    },
  );

  testWidgets(
    'a symbol at the edge leads to the first message',
    variant: _phone,
    (tester) async {
      final root = say('question', 0);
      final app = await open(tester, [
        root,
        say('one', 1, thread: root),
        for (var i = 0; i < 30; i++) say('more $i', 2 + i, thread: root),
      ]);
      expect(bubble('question').hitTestable(), findsNothing);
      final view = tester.widget<AppTimelineView>(find.byType(AppTimelineView));
      final lanes = view.lanes!;
      await tester.tapAt(
        Offset(
          lanes.start + lanes.gap,
          math.max(view.topPadding, lanes.top) + 10,
        ),
      );
      await app.settle();
      expect(bubble('question').hitTestable(), findsOneWidget);
    },
  );
}
