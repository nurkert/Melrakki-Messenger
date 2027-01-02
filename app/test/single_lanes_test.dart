// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Showing single lanes: nothing moves, nothing hidden counts as read, and what
// is hidden still reaches the user.
import 'dart:async';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/message_view.dart';
import 'package:app/src/lanes/lanes_controller.dart';
import 'package:app/src/notices/notice_center.dart';
import 'package:app/src/scheduled/scheduled_dialog.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_streams/app_streams.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

final _mac = TargetPlatformVariant.only(TargetPlatform.macOS);
final _phone = TargetPlatformVariant.only(TargetPlatform.android);
final _both = const TargetPlatformVariant({
  TargetPlatform.macOS,
  TargetPlatform.iOS,
});

const _rights = ChatRights(
  canSend: true,
  canReact: true,
  canPin: true,
  canStartThread: true,
  sendsThreads: true,
);

const _topics = ['Train', 'Hut', 'Food'];

void main() {
  late FakeTimeline timeline;
  late FakeAccount account;
  late AppTester app;
  late List<Message> history;
  late Map<String?, String> roots;
  var minute = 0;
  // At the same time of day whenever this runs, and all on one day: the line at
  // midnight stands between the same messages then. What comes once the chat is
  // open comes now, or in the evening it would be too old for a notice.
  final today = DateTime.now();
  final start = DateTime(today.year, today.month, today.day - 1, 10, 25);
  var isOpen = false;

  Message say(
    String text, {
    String? thread,
    String who = ben,
    bool mentionsMe = false,
    MessageReference? replyTo,
  }) => message(
    text,
    sender: who,
    threadId: thread,
    mentionsMe: mentionsMe,
    replyTo: replyTo,
    time: isOpen ? DateTime.now() : start.add(Duration(minutes: 2 * minute++)),
  );

  /// The main lane and three threads, one message of each in turn, in different
  /// lengths. The first messages of the threads come first.
  List<Message> talk(int rounds) {
    roots = {};
    final all = <Message>[say('Hello')];
    for (final topic in _topics) {
      final root = say(topic);
      roots[topic] = root.id;
      all.add(root);
    }
    for (var i = 0; i < rounds; i++) {
      for (final (at, topic) in [null, ..._topics].indexed) {
        // No pattern that hides a fault.
        if ((i * 5 + at) % 7 == 0) continue;
        all.add(
          say(
            '${topic ?? 'Main'} $i ${'and more words ' * ((i * 3 + at) % 9)}',
            thread: roots[topic],
            who: (i + at).isEven ? ben : mira,
          ),
        );
      }
    }
    return all;
  }

  setUp(() {
    minute = 0;
    isOpen = false;
  });

  Future<AppTester> open(
    WidgetTester tester,
    List<Message> messages, {
    List<Message> older = const [],
    Map<String?, int> unread = const {},
    ChatRights rights = _rights,
    bool isDirect = false,
    Size? size,
    double textScale = 1,
  }) async {
    history = messages;
    timeline = FakeTimeline(
      messages.reversed.toList(),
      older: older.reversed.toList(),
    )..rights = rights;
    if (unread.isNotEmpty) timeline.unreadOf = unread;
    app = await AppTester.create(tester);
    await app.createVault();
    app.account = account = FakeAccount(
      chats: [
        chat(
          'a',
          name: 'Hut in January',
          isDirect: isDirect,
          unread: unread.values.fold(0, (a, b) => a + b),
        ),
        chat('z', name: 'Somewhere else'),
      ],
    )..timelines['a'] = timeline;
    await app.start(
      size: size ?? (isTouchPlatform ? phone : desktop),
      textScale: textScale,
    );
    await app.unlock();
    (app.phase as Unlocked).content
        .read(noticeLevelProvider.notifier)
        .set(NoticeLevel.full);
    await app.tap(find.text('Hut in January').first);
    isOpen = true;
    return app;
  }

  ProviderContainer content() => (app.phase as Unlocked).content;
  LanesController lanes() => content().read(lanesProvider('a').notifier);
  LanesView view() => content().read(lanesProvider('a'));
  LaneTab tabOf(String? topic) =>
      view().tabs.firstWhere((tab) => tab.threadId == roots[topic]);
  Finder tab(String? topic) => find.byWidgetPredicate(
    (w) =>
        w is AppPressable &&
        w.role != null &&
        w.label!.startsWith(
          topic == null ? 'Conversation' : 'Thread: \u2068$topic',
        ),
  );
  Finder button(String label) =>
      find.byWidgetPredicate((w) => w is AppPressable && w.label == label);
  final showAll = find.descendant(
    of: find.byType(AppLaneBar),
    matching: find.byType(AppPressable),
  );
  Finder bubble(String text) => find.byWidgetPredicate(
    (w) => w is AppBubble && w.text.startsWith(text),
    description: 'bubble "$text"',
  );

  /// Where the bubbles go away at the top.
  double clearOf(WidgetTester tester) =>
      tester.widget<AppTimelineView>(find.byType(AppTimelineView)).topPadding;

  /// Everything that can be read now, by its words.
  Map<String, double> places(WidgetTester tester) => {
    for (final element in find.byType(AppBubble).evaluate())
      if (AppBubble.placeBelow(element.findAncestorStateOfType()!.context)
          case final place?
          when place.bottom > clearOf(tester) && place.top < 600)
        (element.widget as AppBubble).text: place.top,
  };
  String? laneIn(String text) =>
      _topics.where((t) => text == t || text.startsWith('$t ')).firstOrNull;

  /// Shows exactly the lanes of [wanted], one step after the other.
  void show(Set<String?> wanted, {VoidCallback? before, VoidCallback? after}) {
    for (final isShown in [true, false]) {
      for (final topic in [null, ..._topics]) {
        final now = tabOf(topic);
        if (wanted.contains(topic) != isShown || now.isShown == isShown) {
          continue;
        }
        before?.call();
        expect(lanes().toggle(now), LaneHiding.done);
        after?.call();
      }
    }
  }

  List<Set<String?>> ways() => [
    for (var bits = 1; bits < 16; bits++)
      {
        for (final (i, topic) in [null, ..._topics].indexed)
          if (bits & (1 << i) != 0) topic,
      },
  ];

  Future<void> key(
    WidgetTester tester,
    LogicalKeyboardKey key, [
    List<LogicalKeyboardKey> held = const [],
  ]) async {
    for (final modifier in held) {
      await tester.sendKeyDownEvent(modifier);
    }
    await tester.sendKeyEvent(key);
    for (final modifier in held.reversed) {
      await tester.sendKeyUpEvent(modifier);
    }
    await app.settle();
  }

  const command = [LogicalKeyboardKey.metaLeft, LogicalKeyboardKey.altLeft];

  List<String> announcements(WidgetTester tester) {
    final said = <String>[];
    void handle(Future<Object?> Function(Object?)? handler) => tester
        .binding
        .defaultBinaryMessenger
        .setMockDecodedMessageHandler<Object?>(
          SystemChannels.accessibility,
          handler,
        );
    handle((message) async {
      if (message case {
        'type': 'announce',
        'data': {'message': final String text},
      }) {
        said.add(text);
      }
      return null;
    });
    addTearDown(() => handle(null));
    return said;
  }

  group('the place', () {
    testWidgets('is held in all 15 ways, and found again exactly', (
      tester,
    ) async {
      await open(tester, talk(40));
      final timelineView = find.byType(AppTimelineView);
      // To the middle of the chat.
      await tester.drag(timelineView, const Offset(0, 1500));
      await app.settle();
      final home = places(tester);
      expect(home.length, greaterThan(2));
      // The rows on the screen, the one closest to the middle first.
      List<String> byMiddle() {
        final view = tester.widget<AppTimelineView>(timelineView);
        final middle =
            (view.topPadding +
                tester.getSize(timelineView).height -
                view.bottomPadding) /
            2;
        double away(String text) {
          final box = tester.getRect(
            find
                .ancestor(
                  of: bubble(text).first,
                  matching: find.byType(MessageView),
                )
                .first,
          );
          return [
            box.top - middle,
            middle - box.bottom,
            0.0,
          ].reduce((a, b) => a > b ? a : b);
        }

        return places(tester).keys.toList()
          ..sort((a, b) => away(a).compareTo(away(b)));
      }

      var steps = 0;
      for (final way in ways()) {
        for (final isShown in [true, false]) {
          for (final topic in [null, ..._topics]) {
            final now = tabOf(topic);
            if (way.contains(topic) != isShown || now.isShown == isShown) {
              continue;
            }
            final before = places(tester);
            final order = byMiddle();
            expect(lanes().toggle(now), LaneHiding.done);
            await tester.pump();
            final after = places(tester);
            if (view().filter.isAll) continue;
            final held = order
                .where((text) => way.contains(laneIn(text)) || now.isShown)
                .where((text) => laneIn(text) != topic || !now.isShown)
                .where(after.containsKey)
                .firstOrNull;
            if (held == null) continue;
            expect(
              after[held],
              closeTo(before[held]!, 0.001),
              reason: '$way, $topic: $held',
            );
            steps++;
          }
        }
        // Back to all of them, and exactly there.
        lanes().showAll();
        await tester.pump();
        final back = places(tester);
        for (final MapEntry(:key, :value) in home.entries) {
          expect(back[key], closeTo(value, 0.001), reason: '$way: $key');
        }
        await app.settle();
      }
      expect(steps, greaterThan(20));
    }, variant: _both);

    testWidgets('is held during a fling in all ways', (tester) async {
      // So many that one lane alone is longer than the fling.
      await open(tester, talk(140));
      final list = find.byType(AppTimelineView);

      /// How far a message goes from frame to frame.
      Future<List<double>> fling(Set<String?> way) async {
        await tester.drag(list, const Offset(0, -20000));
        await app.settle();
        await tester.drag(list, const Offset(0, 3000));
        await app.settle();
        // One that stays is in view.
        while (!places(tester).entries
            .any((e) => way.contains(laneIn(e.key)) && e.value < 330)) {
          await tester.drag(list, const Offset(0, 90));
          await app.settle();
        }
        await tester.fling(list, const Offset(0, 200), 1200);
        await tester.pump(const Duration(milliseconds: 16));
        final before = {
          for (final MapEntry(:key, :value) in places(tester).entries)
            if (way.contains(laneIn(key))) key: value,
        };
        expect(before, isNotEmpty, reason: '$way');
        String nearest(String a, String b) =>
            (before[a]! - 330).abs() < (before[b]! - 330).abs() ? a : b;
        final middle = before.keys.reduce(nearest);
        show(way);
        final steps = <double>[];
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          steps.add(tester.getTopLeft(bubble(middle).first).dy);
        }
        await app.settle();
        lanes().showAll();
        await app.settle();
        return [for (final at in steps) at - steps.first];
      }

      final alone = await fling({null, ..._topics});
      expect(alone.last, greaterThan(40));
      for (final way in ways().take(14)) {
        final held = await fling(way);
        for (final (i, at) in held.indexed) {
          expect(at, closeTo(alone[i], 0.5), reason: '$way, frame $i');
        }
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

    testWidgets('at the end is the end of each lane, and the end again', (
      tester,
    ) async {
      await open(tester, talk(30));
      final home = places(tester);
      for (final topic in [null, ..._topics]) {
        lanes().showOnly(tabOf(topic));
        await app.settle();
        final last = history.lastWhere((m) => m.threadId == roots[topic]);
        final box = tester.getRect(bubble((last.content as TextContent).text));
        expect(box.bottom, lessThan(tester.getTopLeft(tab(null)).dy));
        expect(box.bottom, greaterThan(500));
        lanes().showAll();
        await app.settle();
        expect(places(tester), home);
      }
    }, variant: _mac);

    testWidgets('a short lane is shown completely', (tester) async {
      final all = talk(30);
      final few = say('Few');
      roots['Few'] = few.id;
      all
        ..insert(40, few)
        ..insert(60, say('Few 1', thread: few.id))
        ..insert(90, say('Few 2', thread: few.id));
      await open(tester, all);
      await tester.drag(find.byType(AppTimelineView), const Offset(0, 1200));
      await app.settle();
      final home = places(tester);
      lanes().showOnly(tabOf('Few'));
      await tester.pump();
      final few3 = places(tester);
      expect(few3.keys, unorderedEquals(['Few', 'Few 1', 'Few 2']));
      // Nothing of it lies behind the head.
      expect(
        few3['Few'],
        greaterThanOrEqualTo(
          tester
              .widget<AppTimelineView>(find.byType(AppTimelineView))
              .topPadding,
        ),
      );
      expect(few3['Few'], lessThan(few3['Few 1']!));
      expect(few3['Few 1'], lessThan(few3['Few 2']!));
      await app.settle();
      lanes().showAll();
      await tester.pump();
      expect(
        places(tester).entries.where((e) => home[e.key] == e.value),
        hasLength(home.length),
      );
    }, variant: _mac);
  });

  group('what is hidden', () {
    testWidgets('gets no receipt in any of the ways', (tester) async {
      final all = talk(12);
      // Also the first messages of the threads.
      final unreadIds = {for (final m in all.skip(1)) m.id};
      Map<String?, int> counts() => {
        for (final topic in [null, ..._topics])
          roots[topic]: all
              .where((m) => unreadIds.contains(m.id))
              .where((m) => m.threadId == roots[topic])
              .length,
      };
      await open(tester, all);
      for (final way in ways().take(14)) {
        show(way);
        await app.settle();
        account.calls.clear();
        // All of it is unread now, on any device.
        timeline.unreadOf = counts();
        account.changeChat('a', unread: unreadIds.length);
        await app.settle();
        final receipts = account.calls.where((c) => c.startsWith('markRead'));
        expect(receipts, hasLength(1), reason: '$way');
        for (final topic in [null, ..._topics]) {
          final last = all.lastWhere((m) => m.threadId == roots[topic]).id;
          final part = '${roots[topic]}: $last';
          expect(
            receipts.single.contains(part),
            way.contains(topic),
            reason: '$way, $topic: ${receipts.single}',
          );
          expect(tabOf(topic).unread > 0, !way.contains(topic));
        }
        // The first messages are shown alone where the main lane is hidden, and
        // that reads nothing of it.
        if (!way.contains(null)) {
          expect(receipts.single, isNot(contains('null:')));
        }
        lanes().showAll();
        // Read on another device.
        timeline.unreadOf = const {};
        await app.settle();
      }
    }, variant: _mac);

    testWidgets('is not passed by the receipt of a later message', (
      tester,
    ) async {
      final all = talk(4);
      final older = [
        message('Late', time: start.subtract(const Duration(minutes: 20))),
        message(
          'Late 1',
          threadId: 'late',
          time: start.subtract(const Duration(minutes: 10)),
        ),
      ];
      // One answer alone stands in the main lane, and stays there when another
      // one is found further up.
      final second = say('Late 2', thread: 'late');
      await open(tester, [...all, second], older: older);
      lanes().showOnly(tabOf(null));
      await app.settle();
      account.calls.clear();
      await timeline.loadOlder();
      timeline.unreadOf = {'late': 2};
      account.changeChat('a', unread: 2);
      await app.settle();
      expect(bubble('Late 2'), findsOneWidget);
      expect(view().hidden.any((tab) => tab.threadId == 'late'), isTrue);
      expect(
        account.calls.where((c) => c.contains('late: ${second.id}')),
        isEmpty,
      );
    }, variant: _mac);

    testWidgets('is told by a notice while the chat is open, until it is '
        'shown', (tester) async {
      await open(tester, talk(6));
      Future<void> receive(Message message) async {
        timeline.receive(message);
        final thread = message.threadId;
        timeline.unreadOf = {
          ...timeline.state.unreadOf,
          thread: (timeline.state.unreadOf[thread] ?? 0) + 1,
        };
        account.tell('a', [message]);
        await app.settle();
        await tester.pump(const Duration(seconds: 2));
      }

      await receive(say('seen', thread: roots['Hut']));
      expect(app.notices.shown, isEmpty);
      lanes().showOnly(tabOf(null));
      await app.settle();
      await receive(say('in front of me'));
      expect(app.notices.shown, isEmpty);
      final hidden = say('behind', thread: roots['Hut']);
      await receive(hidden);
      expect(app.notices.lines.single, contains('behind'));
      expect(tabOf('Hut').unread, 1);
      // The list says so too, although the chat is open.
      final row = tester.widget<AppConversationTile>(
        find.byType(AppConversationTile).first,
      );
      expect(row.unread, 1);
      // A chat at the top is a tile, and says the same.
      await account.pin('a', after: null);
      await app.settle();
      expect(
        tester.widget<AppPinnedTile>(find.byType(AppPinnedTile)).unread,
        1,
      );
      // A press on it leads there.
      app.notices.click(app.notices.shown.values.single.title);
      await app.settle();
      expect(tabOf('Hut').isShown, isTrue);
      expect(tabOf('Train').isShown, isFalse);
      expect(bubble('behind'), findsOneWidget);
      expect(app.notices.shown, isEmpty);
      expect(tabOf('Hut').unread, 0);
    }, variant: _mac);

    /// [message] comes, unread, and the list and the notices hear of it.
    Future<void> comes(WidgetTester tester, Message message) async {
      timeline.receive(message);
      final counts = timeline.state.unreadOf;
      timeline.unreadOf = {
        ...counts,
        message.threadId: (counts[message.threadId] ?? 0) + 1,
      };
      account.tell(
        'a',
        [
              for (final m in timeline.state.messages)
                if (!m.isMine &&
                    timeline.state.unreadOf.containsKey(m.threadId))
                  m,
            ]
            .take(timeline.state.unreadOf.values.fold(0, (a, b) => a + b))
            .toList(),
      );
      await app.settle();
      await tester.pump(const Duration(seconds: 2));
      await app.settle();
    }

    int counted() => find
        .byType(AppConversationTile)
        .evaluate()
        .map((e) => (e.widget as AppConversationTile).unread)
        .first;

    for (final (name, notices, isNamed, isTold) in [
      ('of a loud chat', ChatNotices.all, false, true),
      ('of a muted chat', ChatNotices.none, true, false),
      ('that names nobody', ChatNotices.mentions, false, false),
      ('that names the user', ChatNotices.mentions, true, true),
    ]) {
      testWidgets('counts the same everywhere, in one $name', (tester) async {
        await open(tester, talk(6));
        account.changeChat('a', notices: notices);
        lanes().toggle(tabOf('Hut'));
        await app.settle();
        await comes(
          tester,
          say('behind', thread: roots['Hut'], mentionsMe: isNamed),
        );
        expect(app.notices.shown, hasLength(isTold ? 1 : 0));
        expect(tabOf('Hut').unread, 1);
        expect(counted(), 1);
        expect(find.textContaining('1 unread'), findsOneWidget);
        expect(tabOf('Hut').mention != null, isNamed);
        expect(
          find.textContaining('you were mentioned').evaluate().length,
          isNamed ? 1 : 0,
        );
        // Scrolled away, and back at the end.
        await tester.drag(find.byType(AppTimelineView), const Offset(0, 900));
        await app.settle();
        expect(counted(), 1);
        await tester.drag(find.byType(AppTimelineView), const Offset(0, -2000));
        await app.settle();
        expect(counted(), 1);
        expect(
          account.calls.where(
            (c) => c.startsWith('markRead') && c.contains(roots['Hut']!),
          ),
          isEmpty,
        );
      }, variant: _mac);
    }

    testWidgets('waits while the window is behind, and afterwards', (
      tester,
    ) async {
      await open(tester, talk(6));
      lanes().toggle(tabOf('Hut'));
      await app.settle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      final hidden = say('behind', thread: roots['Hut']);
      final main = say('in the main lane');
      await comes(tester, hidden);
      timeline
        ..receive(main)
        ..unreadOf = {roots['Hut']: 1, null: 1};
      account.tell('a', [main, hidden]);
      await tester.pump(const Duration(seconds: 2));
      expect(app.notices.shown, hasLength(1));
      expect(app.notices.lines.last, contains('in the main lane'));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await app.settle();
      await tester.pump(const Duration(seconds: 2));
      expect(tabOf(null).unread, 0);
      expect(tabOf('Hut').unread, 1);
      expect(counted(), 1);
      // It still waits, with what is left.
      expect(app.notices.shown, hasLength(1));
      expect(app.notices.lines.last, contains('behind'));
    }, variant: _mac);

    testWidgets('and gets its key late is told then', (tester) async {
      await open(tester, talk(6));
      account.changeChat('a', notices: ChatNotices.mentions);
      lanes().toggle(tabOf('Hut'));
      await app.settle();
      final locked = message(
        '',
        threadId: roots['Hut'],
        content: const UndecryptableContent(),
      );
      await comes(tester, locked);
      expect(tabOf('Hut').unread, 1);
      expect(tabOf('Hut').mention, isNull);
      expect(app.notices.shown, isEmpty);
      timeline.unlock(locked.id, 'Anna, look', mentionsMe: true);
      account.tell('a', [timeline.state.messages.first]);
      await app.settle();
      await tester.pump(const Duration(seconds: 2));
      expect(tabOf('Hut').mention, isNotNull);
      expect(find.textContaining('you were mentioned'), findsOneWidget);
      expect(app.notices.shown, hasLength(1));
    }, variant: _mac);

    testWidgets(
      'and begins a thread counts from the first one that is hidden',
      (tester) async {
        await open(tester, talk(4));
        lanes().showOnly(tabOf(null));
        await app.settle();
        final root = say('Games');
        roots['Games'] = root.id;
        await comes(tester, root);
        await comes(tester, say('Games 1', thread: root.id));
        expect(counted(), 0);
        expect(app.notices.shown, isEmpty);
        await comes(tester, say('Games 2', thread: root.id));
        expect(tabOf('Games').isShown, isFalse);
        expect(tabOf('Games').unread, 1);
        expect(counted(), 1);
        expect(app.notices.shown, hasLength(1));
      },
      variant: _mac,
    );

    testWidgets('and names the user is said in the chat as well', (
      tester,
    ) async {
      await open(tester, talk(6));
      lanes().toggle(tabOf('Hut'));
      await app.settle();
      timeline.receive(
        say('Anna, look', thread: roots['Hut'], mentionsMe: true),
      );
      timeline.unreadOf = {roots['Hut']: 1};
      await app.settle();
      expect(
        find.text('Thread: \u2068Hut\u2069: you were mentioned'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<AppLaneTabs>(find.byType(AppLaneTabs))
            .tabs
            .firstWhere((t) => t.isHidden)
            .sign,
        AppLaneSign.mention,
      );
      expect(find.textContaining('mentions you'), findsOneWidget);
      await app.tap(find.text('Show').last);
      expect(tabOf('Hut').isShown, isTrue);
      expect(bubble('Anna, look'), findsOneWidget);
    }, variant: _mac);

    testWidgets('and was not sent is said as well', (tester) async {
      await open(tester, talk(6));
      timeline.answer = FakeAnswer.waits;
      lanes().choose(roots['Hut']);
      await app.settle();
      await timeline.send(
        'on its way',
        target: SendTarget(threadId: roots['Hut']),
      );
      await app.settle();
      lanes().showOnly(tabOf(null));
      await app.settle();
      timeline.answer = FakeAnswer.refuses;
      await app.settle();
      expect(find.textContaining('a message was not sent'), findsOneWidget);
      expect(tabOf('Hut').refused, isNotNull);
    }, variant: _mac);

    testWidgets('and came meanwhile is read only once somebody saw it', (
      tester,
    ) async {
      await open(tester, talk(20));
      lanes().toggle(tabOf('Hut'));
      await app.settle();
      // More of the others follows than fits on the screen.
      final first = say('Hut new', thread: roots['Hut']);
      timeline.receive(first);
      for (var i = 0; i < 20; i++) {
        timeline.receive(say('Main late $i'));
      }
      timeline.unreadOf = {roots['Hut']: 1};
      account.changeChat('a', unread: 1);
      await app.settle();
      account.calls.clear();
      lanes().showAll();
      await app.settle();
      expect(account.calls.where((c) => c.startsWith('markRead')), isEmpty);
      expect(tabOf('Hut').unread, 1);
      expect(find.text('1 new message further up'), findsOneWidget);
      await app.tap(find.text('Show').last);
      expect(bubble('Hut new'), findsOneWidget);
      expect(find.byType(AppNewLabel), findsOneWidget);
      await app.tap(find.bySemanticsLabel(RegExp('newest')).first);
      await app.settle();
      expect(
        account.calls.where((c) => c.startsWith('markRead')).single,
        'markRead a ${timeline.state.messages.first.id} false',
      );
      expect(tabOf('Hut').unread, 0);
    }, variant: _mac);

    /// Hides the lanes of [topics], and one message comes into each, followed by
    /// more of the main lane than fits on the screen.
    Future<void> missIn(List<String> topics) async {
      for (final topic in topics) {
        lanes().toggle(tabOf(topic));
      }
      await app.settle();
      for (final topic in topics) {
        timeline.receive(say('$topic new', thread: roots[topic]));
      }
      for (var i = 0; i < 20; i++) {
        timeline.receive(say('Main late $i'));
      }
      timeline.unreadOf = {for (final topic in topics) roots[topic]: 1};
      account.changeChat('a', unread: topics.length);
      await app.settle();
      account.calls.clear();
    }

    Iterable<String> receipts() =>
        account.calls.where((c) => c.startsWith('markRead'));

    testWidgets('and came meanwhile is only pointed out where it is out of '
        'view', (tester) async {
      await open(tester, talk(20));
      lanes().toggle(tabOf('Hut'));
      await app.settle();
      timeline
        ..receive(say('Hut new', thread: roots['Hut']))
        ..unreadOf = {roots['Hut']: 1};
      account.changeChat('a', unread: 1);
      await app.settle();
      lanes().showAll();
      await app.settle();
      expect(bubble('Hut new'), findsOneWidget);
      expect(find.byType(AppNewLabel), findsOneWidget);
      expect(find.textContaining('further up'), findsNothing);
      expect(tabOf('Hut').unread, 0);
    }, variant: _mac);

    testWidgets('and came meanwhile is not read by sending elsewhere', (
      tester,
    ) async {
      await open(tester, talk(20));
      await missIn(['Hut']);
      lanes().showAll();
      await app.settle();
      await tester.enterText(find.byType(EditableText).last, 'to all');
      await app.settle();
      await app.tap(button('Send to the conversation'));
      expect(bubble('to all'), findsOneWidget);
      expect(receipts().join(), isNot(contains(roots['Hut']!)));
      expect(receipts().where((c) => !c.contains('{')), isEmpty);
      expect(tabOf('Hut').unread, 1);
    }, variant: _mac);

    testWidgets('and came meanwhile is not read when another lane is hidden '
        'again', (tester) async {
      await open(tester, talk(20));
      await missIn(['Train', 'Hut']);
      lanes().showAll();
      await app.settle();
      expect(find.text('2 new messages further up'), findsOneWidget);
      lanes().toggle(tabOf('Train'));
      await app.settle();
      expect(receipts(), isEmpty);
      expect(tabOf('Hut').unread, 1);
      expect(tabOf('Train').unread, 1);
    }, variant: _mac);

    testWidgets('and came meanwhile keeps nothing else unread', (tester) async {
      await open(tester, talk(20));
      await missIn(['Hut']);
      lanes().showAll();
      await app.settle();
      final next = say('in front of me');
      timeline
        ..receive(next)
        ..unreadOf = {roots['Hut']: 1, null: 1};
      account.changeChat('a', unread: 2);
      await app.settle();
      expect(bubble('in front of me'), findsOneWidget);
      expect(receipts().single, contains('null: ${next.id}'));
      expect(receipts().single, isNot(contains(roots['Hut']!)));
      expect(tabOf(null).unread, 0);
      expect(tabOf('Hut').unread, 1);
      expect(
        tester
            .widget<AppConversationTile>(find.byType(AppConversationTile).first)
            .unread,
        1,
      );
    }, variant: _mac);

    testWidgets('and came meanwhile stays unread if its first one is deleted', (
      tester,
    ) async {
      await open(tester, talk(20));
      lanes().toggle(tabOf('Hut'));
      await app.settle();
      final first = say('Hut new', thread: roots['Hut']);
      final second = say('Hut newer', thread: roots['Hut'], mentionsMe: true);
      timeline
        ..receive(first)
        ..receive(second);
      for (var i = 0; i < 20; i++) {
        timeline.receive(say('Main late $i'));
      }
      timeline.unreadOf = {roots['Hut']: 2};
      account.changeChat('a', unread: 2);
      await app.settle();
      lanes().showAll();
      await app.settle();
      account.calls.clear();
      timeline
        ..loseText(first.id)
        ..unreadOf = {roots['Hut']: 1};
      account.changeChat('a', unread: 1);
      await app.settle();
      expect(receipts(), isEmpty);
      expect(tabOf('Hut').unread, 1);
    }, variant: _mac);

    testWidgets('and names the user is said beside a deleted one', (
      tester,
    ) async {
      await open(tester, talk(6));
      lanes().toggle(tabOf('Hut'));
      await app.settle();
      final gone = say('oops', thread: roots['Hut']);
      timeline
        ..receive(say('Anna, look', thread: roots['Hut'], mentionsMe: true))
        ..receive(gone)
        ..loseText(gone.id)
        ..unreadOf = {roots['Hut']: 1};
      await app.settle();
      expect(tabOf('Hut').mention, isNotNull);
    }, variant: _mac);

    testWidgets('is all there again after a lock or another chat', (
      tester,
    ) async {
      await open(tester, talk(6));
      lanes().showOnly(tabOf('Hut'));
      await app.settle();
      expect(find.byType(AppLaneBar), findsOneWidget);
      await app.tap(find.text('Somewhere else').first);
      await app.tap(find.text('Hut in January').first);
      expect(find.byType(AppLaneBar), findsNothing);
      expect(view().filter.isAll, isTrue);
      lanes().showOnly(tabOf('Hut'));
      await app.settle();
      await app.lock();
      expect(app.controller, isNotNull);
      expect(account.calls.join(), isNot(contains('hide')));
    }, variant: _mac);
  });

  group('is shown again by', () {
    late Message quoted;
    Future<void> hideHut(WidgetTester tester) async {
      final all = talk(20);
      quoted = all.firstWhere(
        (m) => (m.content as TextContent).text.startsWith('Hut 2 '),
      );
      all.add(
        say(
          'about that',
          replyTo: MessageReference(quoted.id, ReferenceState.found, quoted),
        ),
      );
      await open(tester, all);
      lanes().toggle(tabOf('Hut'));
      await app.settle();
      expect(bubble('Hut 2'), findsNothing);
    }

    void isBack(WidgetTester tester) {
      expect(tabOf('Hut').isShown, isTrue);
      final place = tester.getRect(bubble('Hut 2 ').first);
      expect(place.top, greaterThan(80));
      expect(place.bottom, lessThan(620));
    }

    testWidgets('a quote', (tester) async {
      await hideHut(tester);
      await tester.tap(find.byType(AppQuote).last);
      await app.settle();
      isBack(tester);
    }, variant: _mac);

    testWidgets('a pin', (tester) async {
      await hideHut(tester);
      await timeline.pin(quoted.id);
      await app.settle();
      await app.tap(find.byType(AppCountButton));
      await app.tap(
        find
            .descendant(
              of: find.byType(AppDialog),
              matching: find.textContaining('Hut 2'),
            )
            .first,
      );
      isBack(tester);
    }, variant: _mac);

    testWidgets('a link and a search in all chats', (tester) async {
      await hideHut(tester);
      content().read(jumpProvider.notifier).open('a', messageId: quoted.id);
      await app.settle();
      isBack(tester);
    }, variant: _mac);

    testWidgets('a message for later that went into it', (tester) async {
      await hideHut(tester);
      account.scheduled
        ..limits = FakeScheduled.usual
        ..all = [
          scheduled(
            'a',
            'see you there',
            DateTime.now().add(const Duration(days: 1)),
            target: SendTarget(threadId: roots['Hut']),
          ),
        ];
      await app.settle();
      // What waits is said above the field, and hides nothing itself.
      expect(tabOf('Hut').isShown, isFalse);
      await key(tester, LogicalKeyboardKey.escape);
      lanes().toggle(tabOf('Hut'));
      await app.settle();
      unawaited(
        openScheduled(
          tester.element(find.byType(AppTimelineView)),
          chatId: 'a',
        ),
      );
      await app.settle();
      await app.tap(
        find.descendant(
          of: find.byType(AppDialog),
          matching: find.textContaining('see you there'),
        ),
      );
      await app.tap(find.text('Send now').last);
      expect(tabOf('Hut').isShown, isFalse);
      await app.tap(find.text('Go to the chat').last);
      expect(find.byType(AppDialog), findsNothing);
      expect(tabOf('Hut').isShown, isTrue);
    }, variant: _mac);

    testWidgets('a hit in this chat', (tester) async {
      await hideHut(tester);
      account.search.hits = [
        hit(
          (quoted.content as TextContent).text,
          chatId: 'a',
          messageId: quoted.id,
        ),
      ];
      await key(tester, LogicalKeyboardKey.keyF, [LogicalKeyboardKey.metaLeft]);
      await tester.enterText(
        find.descendant(
          of: find.byType(AppFindBar),
          matching: find.byType(EditableText),
        ),
        'Hut',
      );
      await app.settle();
      await tester.pump(const Duration(seconds: 1));
      await app.settle();
      isBack(tester);
    }, variant: _mac);
  });

  group('the field', () {
    testWidgets('goes to the lane that is shown, and is never emptied', (
      tester,
    ) async {
      await open(tester, talk(6));
      final drafts = content().read(draftsProvider);
      await app.tap(tab('Hut'));
      expect(view().filter.isAll, isTrue);
      await app.tap(tab('Hut'));
      expect(view().single!.threadId, roots['Hut']);
      expect(find.text('Only the thread: \u2068Hut\u2069'), findsOneWidget);
      // Other tabs lead to theirs.
      await app.tap(tab('Food'));
      expect(view().single!.threadId, roots['Food']);
      expect(drafts.threadOf('a'), roots['Food']);
      await app.tap(tab('Food'));
      expect(view().filter.isAll, isTrue);
      // With a text for it, a lane stays.
      await tester.enterText(find.byType(EditableText).last, 'for the food');
      await app.settle();
      expect(lanes().toggle(tabOf('Food')), LaneHiding.isInUse);
      expect(tabOf('Food').isShown, isTrue);
      expect(drafts.of('a'), 'for the food');
      await key(tester, LogicalKeyboardKey.digit4, command);
      expect(find.textContaining('still something in the field'), findsWidgets);
      // An empty field goes along.
      await tester.enterText(find.byType(EditableText).last, '');
      await app.settle();
      expect(lanes().toggle(tabOf('Food')), LaneHiding.done);
      await app.settle();
      expect(drafts.threadOf('a'), isNull);
      expect(tabOf('Food').isShown, isFalse);
      // Choosing a hidden one shows it.
      await app.tap(tab('Food'));
      expect(tabOf('Food').isShown, isTrue);
      expect(drafts.threadOf('a'), roots['Food']);
    }, variant: _mac);

    testWidgets('shows the lane that its text goes to, wherever it came from', (
      tester,
    ) async {
      await open(tester, talk(6));
      lanes().toggle(tabOf('Hut'));
      await app.settle();
      // Begun on another device.
      content().read(draftsProvider)
        ..keep('a', 'from elsewhere')
        ..setThread('a', roots['Hut'], keepsAnswer: false);
      await app.settle();
      expect(tabOf('Hut').isShown, isTrue);
      expect(view().selected!.threadId, roots['Hut']);
      // Also beside a single one.
      lanes().showOnly(tabOf('Hut'));
      content()
          .read(draftsProvider)
          .setThread('a', roots['Food'], keepsAnswer: false);
      await app.settle();
      expect(tabOf('Food').isShown, isTrue);
      expect(tabOf(null).isShown, isFalse);
      // A thread that is over leaves the text, and it is seen where it goes.
      lanes().finish(tabOf('Food'));
      await app.settle();
      expect(content().read(draftsProvider).of('a'), 'from elsewhere');
      expect(view().selected!.isShown, isTrue);
    }, variant: _mac);

    testWidgets('brings the lane of another version of its text along', (
      tester,
    ) async {
      final history = talk(6);
      final mine = say('My plan', thread: roots['Hut'], who: anna);
      await open(tester, [...history, mine]);
      final drafts = content().read(draftsProvider);
      lanes().toggle(tabOf('Hut'));
      drafts.keep('a', 'from here');
      account.receiveOther('a', Draft('from there', threadId: roots['Hut']));
      await app.settle();
      // It only waits: nothing moves before somebody takes it.
      expect(tabOf('Hut').isShown, isFalse);
      await app.press('Swap');
      expect(tabOf('Hut').isShown, isTrue);
      expect(view().selected!.threadId, roots['Hut']);
      await app.press('Swap');
      expect(view().selected!.threadId, isNull);
      expect(drafts.of('a'), 'from here');

      // One that changes a message shows that one, with the field in the main
      // lane.
      lanes().toggle(tabOf('Hut'));
      account.receiveOther('a', Draft('My new plan', editOf: mine.id));
      await app.settle();
      expect(tabOf('Hut').isShown, isFalse);
      await app.press('Swap');
      expect(tabOf('Hut').isShown, isTrue);
      expect(bubble('My plan'), findsOneWidget);

      // Esc leaves the edit first, then shows all lanes, and never the version.
      lanes().toggle(tabOf('Food'));
      await app.settle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      expect(drafts.targetOf('a'), isNull);
      expect(view().filter.isAll, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await app.settle();
      expect(view().filter.isAll, isTrue);
      expect(account.otherDraftOf('a')!.text, 'from here');
    }, variant: _mac);

    testWidgets('has room for another version while lanes are hidden, on a '
        'small phone with large text', (tester) async {
      await open(tester, talk(6), size: const Size(360, 640), textScale: 2);
      content().read(draftsProvider).keep('a', 'from here');
      account.receiveOther('a', const Draft('from there'));
      lanes().toggle(tabOf('Hut'));
      await app.settle();
      expect(tester.takeException(), isNull);
      final hidden = tester.getRect(find.byType(AppLaneBar));
      final other = tester.getRect(find.text('Other version'));
      final field = tester.getRect(find.byType(EditableText).last);
      expect(hidden.bottom, lessThan(other.top));
      expect(other.bottom, lessThan(field.top));
      expect(field.bottom, lessThanOrEqualTo(640));
      await app.tap(find.text('Other version'));
      await app.press('Swap');
      expect(content().read(draftsProvider).of('a'), 'from there');
      expect(tabOf('Hut').isShown, isFalse);
      await app.picture('lanes-other-version', isCut: true);
    }, variant: _phone);

    testWidgets('answers the first message in the thread that is shown', (
      tester,
    ) async {
      await open(tester, talk(3));
      lanes().showOnly(tabOf('Hut'));
      await app.settle();
      await tester.tap(
        find.descendant(
          of: find.byWidgetPredicate((w) => w is AppBubble && w.text == 'Hut'),
          matching: find.byType(AppBubbleLook),
        ),
        buttons: kSecondaryButton,
      );
      await app.settle();
      await app.tap(find.text('Reply').last);
      expect(view().single!.threadId, roots['Hut']);
      await tester.enterText(find.byType(EditableText).last, 'yes');
      await app.settle();
      await app.tap(button('Send to the thread'));
      expect(
        timeline.calls.last,
        'send yes > ${roots['Hut']} in ${roots['Hut']}',
      );
      expect(bubble('yes'), findsOneWidget);
    }, variant: _mac);

    testWidgets(
      'that cannot write into threads has a ring where it is hidden',
      (tester) async {
        await open(
          tester,
          talk(4),
          rights: const ChatRights(canSend: true, canReact: true),
        );
        lanes().toggle(tabOf(null));
        await app.settle();
        expect(tabOf(null).isShown, isFalse);
        expect(view().selected!.threadId, isNull);
        BoxDecoration edge(String? topic) =>
            tester
                    .widgetList<Container>(
                      find.descendant(
                        of: tab(topic),
                        matching: find.byType(Container),
                      ),
                    )
                    .first
                    .foregroundDecoration!
                as BoxDecoration;
        expect(edge(null).border!.top.width, 2);
        lanes().toggle(tabOf('Hut'));
        await app.settle();
        expect(edge('Hut').border!.top.width, 1);
      },
      variant: _mac,
    );

    testWidgets('that cannot write into threads shows where its text went', (
      tester,
    ) async {
      await open(
        tester,
        talk(4),
        rights: const ChatRights(canSend: true, canReact: true),
      );
      lanes().showOnly(tabOf('Hut'));
      await app.settle();
      expect(view().single!.threadId, roots['Hut']);
      expect(view().selected!.threadId, isNull);
      await tester.enterText(find.byType(EditableText).last, 'to all');
      await app.settle();
      await app.tap(button('Send to the conversation'));
      expect(timeline.calls.last, 'send to all');
      expect(tabOf(null).isShown, isTrue);
      expect(bubble('to all'), findsOneWidget);
    }, variant: _mac);
  });

  group('threads', () {
    testWidgets('one lane always stays', (tester) async {
      await open(tester, talk(4));
      for (final last in [null, ..._topics]) {
        show({last});
        await app.settle();
        expect(lanes().toggle(tabOf(last)), LaneHiding.isLast);
        expect(view().shown.single.threadId, roots[last]);
        expect(find.byType(MessageView), findsWidgets);
        lanes().showAll();
        await app.settle();
      }
      lanes().showOnly(tabOf(null));
      await app.settle();
      await key(tester, LogicalKeyboardKey.digit1, command);
      expect(find.text('The last one that is shown stays.'), findsOneWidget);
    }, variant: _mac);

    testWidgets('that begin are hidden beside a single one, and shown beside '
        'a hidden one', (tester) async {
      await open(tester, talk(4));
      lanes().showOnly(tabOf(null));
      await app.settle();
      final root = say('Games');
      roots['Games'] = root.id;
      timeline
        ..receive(root)
        ..receive(say('Games 1', thread: root.id));
      await app.settle();
      // One answer is no lane yet.
      expect(bubble('Games 1'), findsOneWidget);
      timeline.receive(say('Games 2', thread: root.id));
      await app.settle();
      expect(tabOf('Games').isShown, isFalse);
      expect(bubble('Games 2'), findsNothing);
      expect(bubble('Games'), findsOneWidget);
      lanes().showAll();
      await app.settle();
      lanes().toggle(tabOf('Hut'));
      final other = say('Music');
      roots['Music'] = other.id;
      timeline
        ..receive(other)
        ..receive(say('Music 1', thread: other.id))
        ..receive(say('Music 2', thread: other.id));
      await app.settle();
      expect(tabOf('Music').isShown, isTrue);
      expect(bubble('Music 2'), findsOneWidget);
    }, variant: _mac);

    testWidgets('nothing stays hidden without a tab that says so', (
      tester,
    ) async {
      final all = talk(4)
        ..removeWhere(
          (m) => {roots['Train'], roots['Food']}.contains(m.threadId),
        );
      await open(tester, all);
      lanes().toggle(tabOf('Hut'));
      await app.settle();
      expect(bubble('Hut 2'), findsNothing);
      lanes().finish(tabOf('Hut'));
      await app.settle();
      expect(find.byType(AppLaneBar), findsNothing);
      expect(view().filter.isAll, isTrue);
      expect(bubble('Hut 2'), findsOneWidget);
    }, variant: _mac);

    testWidgets('that end while they are the only one bring back all', (
      tester,
    ) async {
      await open(tester, talk(4));
      lanes().showOnly(tabOf('Hut'));
      await app.settle();
      lanes().finish(tabOf('Hut'));
      await app.settle();
      expect(view().filter.isAll, isTrue);
      expect(content().read(draftsProvider).threadOf('a'), isNull);
    }, variant: _mac);

    testWidgets('more than have a place are hidden and counted too', (
      tester,
    ) async {
      final all = <Message>[];
      roots = {};
      for (var i = 0; i < 7; i++) {
        final root = say('Topic $i');
        roots['Topic $i'] = root.id;
        all
          ..add(root)
          ..add(say('one $i', thread: root.id))
          ..add(say('two $i', thread: root.id));
      }
      await open(tester, all, size: phone);
      lanes().showOnly(tabOf(null));
      await app.settle();
      final row = tester.widget<AppLaneTabs>(find.byType(AppLaneTabs));
      expect(row.rest!.isHidden, isTrue);
      expect(find.text('7 threads hidden'), findsOneWidget);
      timeline
        ..receive(say('three 6', thread: roots['Topic 6']))
        ..unreadOf = {roots['Topic 6']: 1};
      await app.settle();
      expect(find.text('1 unread · 7 threads hidden'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: _phone);

    testWidgets('older messages of hidden lanes do not load the whole chat', (
      tester,
    ) async {
      final all = talk(3);
      await open(tester, all);
      lanes().toggle(tabOf('Hut'));
      await app.settle();
      var pages = 0;
      timeline
        ..endless = () {
          pages++;
          return [
            for (var i = 0; i < 20; i++)
              message(
                'old $pages $i',
                threadId: roots['Hut'],
                time: start.subtract(Duration(minutes: 20 * pages + i)),
              ),
          ];
        }
        ..older = [message('older', threadId: roots['Hut'], time: start)];
      await tester.drag(find.byType(AppTimelineView), const Offset(0, 5000));
      for (var i = 0; i < 12; i++) {
        await app.settle();
      }
      expect(pages, inInclusiveRange(1, 5));
      final before = pages;
      await app.tap(find.text('Load older messages'));
      await app.settle();
      expect(pages, greaterThan(before));
      expect(pages, lessThan(before + 6));
    }, variant: _mac);
  });

  testWidgets('what cannot be read does not load the whole chat', (
    tester,
  ) async {
    Message locked(String id, int minutes) => message(
      id,
      time: start.subtract(Duration(minutes: minutes)),
      content: const UndecryptableContent(isBeforeDevice: true),
    );
    await open(tester, [locked('b', 2), locked('a', 1), ...talk(0)]);
    var pages = 0;
    timeline
      ..endless = () {
        pages++;
        return [
          for (var i = 0; i < 20; i++) locked('$pages $i', 20 * pages + i),
        ];
      }
      ..older = [locked('older', 3)]
      ..receive(locked('c', 0));
    for (var i = 0; i < 12; i++) {
      await app.settle();
    }
    expect(pages, inInclusiveRange(1, 5));
    expect(find.textContaining('cannot be read on this'), findsOneWidget);
    await app.tap(find.text('What helps'));
    expect(find.text('Another device of yours'), findsOneWidget);
    expect(find.textContaining('admins'), findsNothing);
    timeline.bridge = BridgeCheck(
      bot: const Person('@bot:example.test', 'Bot'),
      service: 'Example',
      refusesOldKeys: true,
    );
    await app.settle();
    // It says why, and leads nobody to become one.
    expect(find.textContaining('only to its admins'), findsOneWidget);
    expect(find.textContaining('permissions'), findsNothing);
    expect(find.text('Copy setting'), findsNothing);
  }, variant: _mac);

  group('where the other person is', () {
    testWidgets('is said with one lane, by a report only', (tester) async {
      final all = talk(4)..add(say('Mine', thread: roots['Hut'], who: anna));
      await open(tester, all, isDirect: true);
      lanes().showOnly(tabOf('Hut'));
      await app.settle();
      final mark = find.byType(AppReaders);
      expect(mark, findsNothing);
      final seen = all.lastWhere((m) => m.threadId == roots['Hut'] && m.isMine);
      timeline.seenUpToOf = {null: all.first.id};
      await app.settle();
      expect(mark, findsNothing);
      timeline.seenUpToOf = {null: all.first.id, roots['Hut']: seen.id};
      await app.settle();
      // In the corner of that message, and not below it.
      expect(mark, findsOneWidget);
      final text = (seen.content as TextContent).text;
      expect(find.descendant(of: bubble(text), matching: mark), findsOneWidget);
      lanes().showAll();
      await app.settle();
      expect(mark, findsNothing);
    }, variant: _mac);

    testWidgets('is not said in a group', (tester) async {
      final all = talk(4);
      await open(tester, all);
      timeline.seenUpToOf = {
        roots['Hut']: all.lastWhere((m) => m.threadId == roots['Hut']).id,
      };
      lanes().showOnly(tabOf('Hut'));
      await app.settle();
      expect(find.byType(AppReaders), findsNothing);
    }, variant: _mac);
  });

  testWidgets('looking at a lane fades the others and moves nothing', (
    tester,
  ) async {
    await open(tester, talk(8));
    double opacityOf(String text) => tester
        .widget<AnimatedOpacity>(
          find
              .ancestor(
                of: bubble(text).first,
                matching: find.byType(AnimatedOpacity),
              )
              .first,
        )
        .opacity;
    final before = places(tester);
    final hut = before.keys.firstWhere((t) => laneIn(t) == 'Hut');
    final food = before.keys.firstWhere((t) => laneIn(t) == 'Food');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(tab('Hut')));
    await tester.pump(const Duration(milliseconds: 200));
    expect(opacityOf(food), 1);
    await tester.pump(const Duration(milliseconds: 100));
    expect(opacityOf(food), AppLaneLook.faded);
    expect(opacityOf(hut), 1);
    expect(places(tester), before);
    // Typing is reading.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await app.settle();
    expect(opacityOf(food), 1);
    await mouse.moveTo(Offset.zero);
    await app.settle();
    // The line does the same.
    final field = tester.getTopLeft(find.byType(AppTimelineView));
    final lines = tester
        .widget<AppTimelineView>(find.byType(AppTimelineView))
        .lanes!;
    final place = lines.columns.indexOf(tabOf('Hut').column!);
    await mouse.moveTo(
      field + Offset(lines.start + place * lines.gap + 2, 300),
    );
    await tester.pump(const Duration(milliseconds: 300));
    await app.settle();
    expect(opacityOf(food), AppLaneLook.faded);
    await mouse.moveTo(Offset.zero);
    await app.settle();
    expect(opacityOf(food), 1);
  }, variant: _mac);

  testWidgets('a thread that ends below the finger leaves nothing faded', (
    tester,
  ) async {
    // Then the tab goes at once, without a word from the finger on it.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await open(tester, talk(5));
    bool isFaded() => tester
        .widgetList<AnimatedOpacity>(
          find.descendant(
            of: find.byType(AppLaneFade),
            matching: find.byType(AnimatedOpacity),
          ),
        )
        .any((w) => w.opacity == AppLaneLook.faded);
    final last = view().tabs.lastWhere((tab) => tab.column != null);
    final topic = roots.entries.firstWhere((e) => e.value == last.threadId).key;
    final finger = await tester.startGesture(tester.getCenter(tab(topic)));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(isFaded(), isTrue);
    lanes().finish(last);
    await app.settle();
    await finger.up();
    await app.settle();
    expect(isFaded(), isFalse);
  }, variant: _phone);

  testWidgets('a finger looks, opens the menu and shows one', (tester) async {
    await open(tester, talk(5));
    final finger = await tester.startGesture(tester.getCenter(tab('Hut')));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      tester
          .widgetList<AnimatedOpacity>(
            find.descendant(
              of: find.byType(AppLaneFade),
              matching: find.byType(AnimatedOpacity),
            ),
          )
          .any((w) => w.opacity == AppLaneLook.faded),
      isTrue,
    );
    await tester.pump(const Duration(milliseconds: 500));
    await finger.up();
    await app.settle();
    await app.tap(find.text('Only this thread'));
    expect(view().single!.threadId, roots['Hut']);
    // The way back of the phone shows all first.
    await tester.binding.handlePopRoute();
    await app.settle();
    expect(view().filter.isAll, isTrue);
    expect(find.byType(AppTimelineView), findsOneWidget);
  }, variant: _phone);

  testWidgets('everything can be done by keys alone, and is said', (
    tester,
  ) async {
    await open(tester, talk(5));
    final said = announcements(tester);
    await key(tester, LogicalKeyboardKey.keyS, command);
    expect(view().single!.threadId, isNull);
    expect(said.last, 'Only the conversation. 3 threads hidden');
    await key(tester, LogicalKeyboardKey.arrowRight, command);
    expect(view().single!.threadId, view().tabs[1].threadId);
    await key(tester, LogicalKeyboardKey.escape);
    expect(view().filter.isAll, isTrue);
    expect(said, contains('Everything is shown again'));
    await key(tester, LogicalKeyboardKey.digit3, command);
    expect(view().tabs[2].isShown, isFalse);
    expect(said.last, '1 thread hidden');
    expect(
      tester.widget<AppLaneTabs>(find.byType(AppLaneTabs)).tabs[2].label,
      endsWith(', hidden'),
    );
    await key(tester, LogicalKeyboardKey.digit0, command);
    expect(view().filter.isAll, isTrue);
    await key(tester, LogicalKeyboardKey.digit3, command);
    await app.tap(showAll);
    expect(view().filter.isAll, isTrue);
  }, variant: _mac);

  testWidgets('where nobody may write, what is hidden comes back by a key', (
    tester,
  ) async {
    await open(tester, talk(5), rights: const ChatRights());
    lanes().toggle(tabOf('Hut'));
    await app.settle();
    expect(find.byType(AppLaneTabs), findsNothing);
    expect(find.text('1 thread hidden'), findsOneWidget);
    await key(tester, LogicalKeyboardKey.digit0, command);
    expect(view().filter.isAll, isTrue);
  }, variant: _mac);

  testWidgets('a chat without threads has nothing of it', (tester) async {
    roots = {};
    await open(tester, [say('one'), say('two')]);
    final registry = ActionScope.registryOf(
      tester.element(find.byType(AppTimelineView)),
    );
    for (final action in [
      AppAction.highlightLane,
      AppAction.showAllLanes,
      ...AppAction.toggleLanes,
    ]) {
      expect(registry.canRun(action), isFalse, reason: action.name);
    }
    expect(find.byType(AppLaneBar), findsNothing);
    expect(find.byType(AppLaneFade), findsNothing);
    expect(find.byType(AppSight), findsNothing);
    expect(view().filter, const LaneFilter.all());
  }, variant: _both);
}
