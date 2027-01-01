// SPDX-License-Identifier: AGPL-3.0-or-later
//
// An open conversation with somebody who is reached in several ways stays the
// same page with all of its lanes, whatever comes meanwhile. Looked at after
// every single frame.
import 'dart:async';
import 'dart:math';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/chats/timeline_controller.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/home/message_view.dart';
import 'package:app/src/shared/clock.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

final _start = DateTime(2026, 1, 8, 12);
const _ids = ['instagram', 'whatsapp'];

String _contact(String id) => '@${id}_lena:example.test';
ChatBridge _bridge(String id) => ChatBridge(
  service: id,
  name: id,
  bot: const Person('@bot:example.test', 'Bot'),
);

Message _say(String id, int minute) => Message(
  id: '$id-$minute',
  senderId: _contact(id),
  senderName: 'Lena',
  content: TextContent('$id $minute'),
  time: _start.add(Duration(minutes: minute)),
  protection: Protection.bridged,
);

/// What happens to the chats, and a look at the screen after each frame.
final class _World {
  _World(this.tester, this.app);

  final WidgetTester tester;
  final AppTester app;
  late final _page = tester.state(find.byType(ConversationPage));
  late final State _list = tester.state(find.byType(AppTimelineView));
  Set<String> _known = {};
  Set<Object> _tabs = {};
  var _lines = 0;
  var _next = 1000;
  late final _oldest = {for (final id in lines.keys) id: 0};
  final lines = <String, Chat>{};

  static Future<_World> open(
    WidgetTester tester, {
    Size size = phone,
    String opens = 'whatsapp',
  }) async {
    otherClock = () => _start.add(const Duration(days: 1));
    addTearDown(() => otherClock = null);
    final app = await AppTester.create(tester);
    app.hasLaneTabs = true;
    await app.createVault();
    List<Message> talk(int by) => [
      for (var minute = 900; minute > 700; minute -= by)
        _say(_ids[by % 2], minute),
    ];
    app.account = FakeAccount(
      chats: [
        for (final id in _ids) _chatOf(id),
        chat(
          'ben',
          name: 'Ben',
          contactId: '@ben:example.test',
          last: message('hi'),
        ),
      ],
      messages: {'instagram': talk(10), 'whatsapp': talk(7)},
    );
    await app.account.joins.join([for (final id in _ids) _contact(id)]);
    await app.start(size: size);
    await app.unlock();
    await app.settle();
    (app.phase as Unlocked).content.read(openChatProvider.notifier).open(opens);
    await app.settle();
    final world = _World(tester, app);
    for (final id in _ids) {
      world.lines[id] = _chatOf(id);
      app.account.timelines[id]!.endless = () => world._older(id);
    }
    world.look('at the beginning');
    return world;
  }

  static Chat _chatOf(
    String id, {
    bool isDirect = true,
    bool hasBridge = true,
  }) => chat(
    id,
    name: 'Lena',
    contactId: isDirect ? _contact(id) : null,
    isDirect: isDirect,
    people: const ['Lena', 'Somebody'],
    bridge: hasBridge ? _bridge(id) : null,
    last: _say(id, 900),
  );

  /// A page of older messages, of another length each time.
  List<Message> _older(String id) {
    final from = _oldest[id] = (_oldest[id] ?? 0) + 1;
    final count = (from * 3 + id.length) % 7;
    return [for (var i = 0; i < count; i++) _say(id, 700 - from * 60 - i * 7)];
  }

  void show(Iterable<Chat> chats) => app.account.chats = [
    ...chats,
    ...app.account.chats.where((chat) => chat.id == 'ben'),
  ];

  void arrive(String id) =>
      app.account.timelines[id]!.receive(_say(id, _next++));

  (String, double)? middle() {
    final height = tester.view.physicalSize.height / 2 / 2;
    (String, double, double)? best;
    for (final element in find.byType(MessageView).evaluate()) {
      final box = element.findRenderObject()! as RenderBox;
      if (!box.attached) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      final away = (top + box.size.height / 2 - height).abs();
      if (best == null || away < best.$3) {
        best = (
          (element.widget as MessageView).row.message.key,
          // Something can come above it in its own row.
          top + box.size.height,
          away,
        );
      }
    }
    return best == null ? null : (best.$1, best.$2);
  }

  double? _bottomOf(String key) {
    for (final element in find.byType(MessageView).evaluate()) {
      if ((element.widget as MessageView).row.message.key != key) continue;
      final box = element.findRenderObject()! as RenderBox;
      return box.localToGlobal(Offset.zero).dy + box.size.height;
    }
    return null;
  }

  /// Nothing of what makes it one conversation has gone.
  void look(String reason) {
    expect(tester.takeException(), isNull, reason: reason);
    final pages = find.byType(ConversationPage, skipOffstage: false);
    expect(pages, findsOneWidget, reason: '$reason: one page');
    expect(tester.state(pages), same(_page), reason: '$reason: the same page');
    expect(
      tester.getTopLeft(pages).dx,
      tester.view.physicalSize.width / 2 > AppSplit.breakpoint
          ? AppSplit.listWidth
          : 0,
      reason: '$reason: nothing slides',
    );
    final list = find.byType(AppTimelineView);
    expect(list, findsOneWidget, reason: '$reason: the messages');
    expect(tester.state(list), same(_list), reason: '$reason: the same list');
    final view = tester.widget<AppTimelineView>(list);
    final tabs = {
      for (final tab
          in tester.widget<AppLaneTabs>(find.byType(AppLaneTabs)).tabs)
        tab.id,
    };
    expect(tabs, containsAll(_tabs), reason: '$reason: the tabs');
    _tabs = tabs;
    final lines = view.lanes?.columns.length ?? 0;
    expect(lines, greaterThanOrEqualTo(_lines), reason: '$reason: the lines');
    expect(lines, greaterThan(1), reason: '$reason: the lines');
    _lines = lines;
    expect(view.ids, containsAll(_known), reason: '$reason: what was there');
    _known = {...view.ids};
  }

  /// Lets time go by, and looks after each frame. Whoever does not scroll keeps
  /// the message in the middle.
  Future<void> frames(String reason, {bool isHeld = true}) async {
    final isAtNewest = tester
        .widget<AppTimelineView>(find.byType(AppTimelineView))
        .controller!
        .isAtNewest;
    // Who looks at the end follows it.
    final held = isAtNewest ? null : middle();
    for (final ms in const [0, 16, 16, 16, 40, 80, 120, 240, 300]) {
      await tester.pump(Duration(milliseconds: ms));
      look(reason);
      if (!isHeld || held == null) continue;
      if (_bottomOf(held.$1) case final now?) {
        expect(now, closeTo(held.$2, 1), reason: '$reason: ${held.$1}');
      }
    }
  }

  Future<void> up([double by = 260]) async {
    final finger = await tester.startGesture(
      tester.getCenter(find.byType(AppTimelineView)),
    );
    for (var i = 0; i < 6; i++) {
      await finger.moveBy(Offset(0, by / 6));
      await tester.pump(const Duration(milliseconds: 16));
      look('a finger scrolls up');
    }
    // Without a swing.
    await tester.pump(const Duration(milliseconds: 200));
    await finger.up();
    await frames('after scrolling', isHeld: false);
  }
}

void main() {
  for (final opens in _ids) {
    testWidgets('people of a chat are loaded while one scrolls, in $opens', (
      tester,
    ) async {
      final world = await _World.open(tester, opens: opens);
      await world.up();
      for (final id in _ids) {
        // A bridge has more in it than the one person, until that is known.
        world.show([
          for (final one in _ids) _World._chatOf(one, isDirect: one != id),
        ]);
        await world.frames('$id is no chat with one person');
        await world.up();
        world.show([for (final one in _ids) _World._chatOf(one)]);
        await world.frames('$id is one again');
      }
    });
  }

  testWidgets('a chat is out of the list for a moment', (tester) async {
    final world = await _World.open(tester);
    await world.up();
    for (final id in _ids) {
      world.show([
        for (final one in _ids)
          if (one != id) _World._chatOf(one),
      ]);
      await world.frames('$id is gone');
      world.show([for (final one in _ids) _World._chatOf(one)]);
      await world.frames('$id is back');
    }
    world.show(const []);
    await world.frames('both are gone');
  });

  testWidgets('whoever looks at the end sees what comes, in each way', (
    tester,
  ) async {
    final world = await _World.open(tester);
    for (final id in [..._ids, ..._ids]) {
      world.arrive(id);
      await world.frames('a message in $id');
      final newest = '$id-${world._next - 1}';
      expect(
        world._bottomOf(newest),
        lessThan(tester.getTopLeft(find.byType(AppLaneTabs)).dy),
      );
    }
  });

  testWidgets('whatever happens, in any order', (tester) async {
    // Each in an app of its own would take minutes.
    final world = await _World.open(tester);
    final account = world.app.account;
    final content = (world.app.phase as Unlocked).content;
    var now = _start.add(const Duration(days: 1));
    otherClock = () => now;
    for (var seed = 0; seed < 12; seed++) {
      final random = Random(seed);
      for (var step = 0; step < 40; step++) {
        final reason = 'seed $seed, step $step';
        final ids = [...world.lines.keys];
        final id = ids[random.nextInt(ids.length)];
        Chat other(String one) => world.lines[one]!;
        switch (random.nextInt(14)) {
          case 0 || 1 || 2:
            await world.up(random.nextInt(500) - 160);
          case 3:
            world.show([
              for (final one in ids) _World._chatOf(one, isDirect: one != id),
            ]);
            await world.frames('$reason: $id has more people');
          case 4:
            world.show([
              for (final one in ids) _World._chatOf(one, hasBridge: one != id),
            ]);
            await world.frames('$reason: $id has no bridge');
          case 5:
            world.show([
              for (final one in ids)
                if (one != id) other(one),
            ]);
            await world.frames('$reason: $id is out of the list');
          case 6:
            world.show([...ids.map(other)]..shuffle(random));
            await world.frames('$reason: another order');
          case 7:
            world.arrive(id);
            await world.frames('$reason: a message in $id');
          case 8:
            // The same person under a new number, as another device says it.
            await account.joins.join([for (final one in ids) _contact(one)]);
            await world.frames('$reason: joined elsewhere');
          case 9:
            now = now.add(const Duration(days: 1));
            account.use[id] = random.nextInt(200);
            world.show(ids.map(other));
            await world.frames('$reason: the next day');
          case 10:
            account.timelines[id]!.failure = AccountFailure.offline;
            await world.up(400);
          case 11:
            final slow = Completer<void>();
            account.timelines[id]!.delay = slow.future;
            await world.up(400);
            await world.frames('$reason: $id is slow');
            slow.complete();
            account.timelines[id]!.delay = Future.value();
            await world.frames('$reason: $id has answered');
          case 12:
            // The user writes in another way.
            content.read(openChatProvider.notifier).open(id);
            await world.frames('$reason: to $id');
          case 13 when ids.length < 3 && seed > 4:
            const more = 'telegram';
            account.timelines[more] = FakeTimeline([_say(more, 850)]);
            world.lines[more] = _World._chatOf(more);
            world.show([...ids, more].map(other));
            await account.joins.join([_contact(ids.first), _contact(more)]);
            await world.frames('$reason: another way', isHeld: false);
          default:
            content.invalidate(timelineProvider(id));
            await world.frames('$reason: $id is read anew');
        }
      }
    }
    expect(world.lines, hasLength(3));
    // Only what the user says ends it.
    await account.joins.separate(_contact('whatsapp'));
    content.read(openChatProvider.notifier).open('whatsapp');
    await world.app.settle();
    expect(tester.widget<AppLaneTabs>(find.byType(AppLaneTabs)).tabs, isEmpty);
  }, timeout: const Timeout(Duration(minutes: 4)));

  testWidgets('a chat with threads keeps its lanes too', (tester) async {
    otherClock = () => _start.add(const Duration(days: 1));
    addTearDown(() => otherClock = null);
    final app = await AppTester.create(tester);
    app.hasLaneTabs = true;
    await app.createVault();
    Message say(int minute, {String? thread}) => Message(
      id: 'm$minute',
      senderId: _contact('whatsapp'),
      senderName: 'Lena',
      content: TextContent('message $minute'),
      time: _start.add(Duration(minutes: minute)),
      threadId: thread,
      protection: Protection.bridged,
    );
    Chat now({bool isDirect = true, bool hasBridge = true}) =>
        _World._chatOf('whatsapp', isDirect: isDirect, hasBridge: hasBridge);
    app.account = FakeAccount(
      chats: [now()],
      messages: {
        'whatsapp': [
          for (var minute = 60; minute > 0; minute--)
            say(minute, thread: minute > 3 && minute.isEven ? 'm2' : null),
        ],
      },
    );
    await app.start(size: phone);
    await app.unlock();
    await app.settle();
    final content = (app.phase as Unlocked).content;
    content.read(openChatProvider.notifier).open('whatsapp');
    await app.settle();
    final page = tester.state(find.byType(ConversationPage));
    final list = tester.state(find.byType(AppTimelineView));
    var older = 0;
    app.account.timelines['whatsapp']!.endless = () => [
      for (var i = 0; i < 5; i++) say(-(older++)),
    ];
    final random = Random(1);
    for (var step = 0; step < 120; step++) {
      switch (random.nextInt(6)) {
        case 0:
          app.account.chats = [now(isDirect: false)];
        case 1:
          app.account.chats = [now(hasBridge: false)];
        case 2:
          app.account.chats = const [];
        case 3:
          content.invalidate(timelineProvider('whatsapp'));
        case 4:
          app.account.timelines['whatsapp']!.receive(
            say(100 + step, thread: step.isEven ? 'm2' : null),
          );
        default:
          await tester.drag(find.byType(AppTimelineView), const Offset(0, 200));
      }
      for (final ms in const [0, 16, 16, 60, 200, 300]) {
        await tester.pump(Duration(milliseconds: ms));
        final reason = 'step $step';
        expect(tester.takeException(), isNull, reason: reason);
        expect(tester.state(find.byType(ConversationPage)), same(page));
        expect(
          tester.state(find.byType(AppTimelineView)),
          same(list),
          reason: reason,
        );
        expect(
          tester
              .widget<AppTimelineView>(find.byType(AppTimelineView))
              .lanes
              ?.columns,
          [0, 1],
          reason: reason,
        );
        expect(
          tester.widget<AppLaneTabs>(find.byType(AppLaneTabs)).tabs,
          hasLength(2),
          reason: reason,
        );
      }
    }
  });
}
