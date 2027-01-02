// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/chat_tile.dart';
import 'package:app/src/lanes/way_lanes.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';

/// Somebody who is reached in several ways.
void main() {
  final en = AppLocalizationsEn();
  const there = '@signal_lena:example.test';
  const here = '@lena:example.test';
  final signal = ChatBridge(
    service: 'signal',
    name: 'Signal',
    bot: const Person('@signalbot:example.test', 'Bot'),
  );
  final line = find.byType(AppConversationTile);

  List<Chat> chats() => [
    chat(
      'signal',
      name: 'Lena',
      people: ['Lena'],
      contactId: there,
      bridge: signal,
      unread: 2,
      last: message('from Signal', sender: there),
    ),
    chat(
      'ben',
      name: 'Ben',
      contactId: '@ben:example.test',
      last: message('hello'),
    ),
    chat(
      'matrix',
      name: 'Lena Brandt',
      people: ['Lena Brandt'],
      contactId: here,
      unread: 1,
      last: message('from Matrix', sender: here),
    ),
  ];

  Future<AppTester> open(
    WidgetTester tester, {
    bool isJoined = true,
    Size size = desktop,
  }) async {
    final app = await AppTester.create(tester);
    app.hasLaneTabs = true;
    await app.createVault();
    app.account = FakeAccount(
      chats: chats(),
      messages: {
        'signal': [message('from Signal', sender: there)],
        'matrix': [message('from Matrix', sender: here)],
        'ben': [message('hello')],
      },
    );
    if (isJoined) await app.account.joins.join([here, there]);
    await app.start(size: size);
    await app.unlock();
    await app.settle();
    return app;
  }

  ProviderContainer inside(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(AppSplit)));
  String? openId(WidgetTester tester) => inside(tester).read(openChatProvider);

  List<Object> tabs(WidgetTester tester) => [
    for (final tab in tester.widget<AppLaneTabs>(find.byType(AppLaneTabs)).tabs)
      tab.id,
  ];
  Object? chosen(WidgetTester tester) =>
      tester.widget<AppLaneTabs>(find.byType(AppLaneTabs)).selected;
  AppLaneLines? linesOf(WidgetTester tester) =>
      tester.widget<AppTimelineView>(find.byType(AppTimelineView)).lanes;
  Finder tab(String name) => find.descendant(
    of: find.byType(AppLaneTabs),
    matching: find.byWidgetPredicate(
      (w) => w is AppPressable && (w.label ?? '').contains(name),
    ),
  );

  testWidgets('has one line with the newest message and all that is new', (
    tester,
  ) async {
    await open(tester);
    expect(line, findsNWidgets(2));
    final tile = tester.widget<AppConversationTile>(line.first);
    expect(tile.name, 'Lena Brandt');
    expect(tile.preview, 'from Signal');
    expect(tile.unread, 3);
    expect(tile.service, 'Signal, Matrix');
    expect(tile.address, isNull);
  });

  for (final size in [phone, desktop]) {
    testWidgets('is written to in the way that is open ($size)', (
      tester,
    ) async {
      final app = await open(tester, size: size);
      await app.tap(line.first);
      expect(openId(tester), 'signal');
      expect(tabs(tester), ['matrix', 'signal']);
      expect(chosen(tester), 'signal');
      // In the wide letters of a test a phone has room for the name alone.
      String field() =>
          tester.widget<AppComposer>(find.byType(AppComposer)).label;
      expect(field(), 'Message on \u2068Signal\u2069');
      // Both stand in one conversation, each beside the line of its service.
      expect(find.byType(AppBubble), findsNWidgets(2));
      final lines = linesOf(tester)!;
      expect(lines.columns, [0, 1]);
      final colors = AppColors.light;
      expect(
        lines.colorOf!(RowLane(lane: WayLane.idOf('signal'), column: 1)),
        ServiceLook.signal.color(colors),
      );
      expect(lines.symbolOf(WayLane.idOf('matrix')).icon, AppIcons.matrix);
      // Another way: only where the text goes changes.
      final list = tester.state(find.byType(AppTimelineView));
      await app.tap(tab('Matrix'));
      expect(openId(tester), 'matrix');
      expect(chosen(tester), 'matrix');
      expect(field(), 'Message on Matrix');
      expect(find.byType(AppBubble), findsNWidgets(2));
      expect(tester.state(find.byType(AppTimelineView)), same(list));
      // Once more: only this one.
      await app.tap(tab('Matrix'));
      expect(find.byType(AppBubble), findsOneWidget);
      expect(find.text('Only Matrix'), findsOneWidget);
      // And from there only the other one.
      await app.tap(tab('Signal'));
      expect(openId(tester), 'signal');
      expect(find.byType(AppBubble), findsOneWidget);
      expect(find.text('Only \u2068Signal\u2069'), findsOneWidget);
      await app.tap(tab('Signal'));
      expect(find.byType(AppBubble), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('is joined after a question, and apart again with one press', (
    tester,
  ) async {
    final app = await open(tester, isJoined: false);
    expect(line, findsNWidgets(3));
    await app.tap(line.first);
    expect(tabs(tester), isEmpty);
    await app.run(AppAction.chatDetails);
    await app.tap(find.text(en.samePerson));
    await app.tap(
      find.descendant(
        of: find.byType(AppPersonRow),
        matching: find.text('Lena Brandt'),
      ),
    );
    // Both with what tells them from everybody else.
    expect(find.textContaining('lena:example.test'), findsWidgets);
    expect(app.account.joins.now.all, isEmpty);
    await app.press(en.joinPerson);
    expect(app.account.joins.now.all.single.contacts, [there, here]);
    expect(tabs(tester), ['signal', 'matrix']);
    await app.run(AppAction.undo);
    expect(app.account.joins.now.all, isEmpty);
    expect(tabs(tester), isEmpty);
  });

  group('joined with somebody else, they are in sight', () {
    ChatBridge through(String service) => ChatBridge(
      service: service,
      name: service,
      bot: const Person('@bot:example.test', 'Bot'),
    );
    Chat blank(String id, String contact) => Chat(
      id: id,
      name: 'Lena',
      people: const ['Lena'],
      isDirect: true,
      isEncrypted: true,
      unread: 0,
      lastMessage: null,
      contactId: contact,
      bridge: through('instagram'),
    );
    Chat with_(
      String id,
      String contact, {
      int? pinOrder,
      int? endOrder,
      bool isQuiet = false,
    }) => Chat(
      id: id,
      name: 'Lena Brandt',
      people: const ['Lena Brandt'],
      isDirect: true,
      isEncrypted: true,
      unread: 0,
      lastMessage: message('hi', sender: contact),
      contactId: contact,
      pinOrder: pinOrder,
      endOrder: endOrder,
      isQuiet: isQuiet,
    );
    for (final (what, one, other) in [
      ('a blank one before the other', blank('a', here), with_('b', there)),
      ('a blank one behind it', with_('b', there), blank('a', here)),
      ('two blank ones', blank('a', here), blank('b', there)),
      (
        'two that were put aside',
        with_('a', here, isQuiet: true),
        with_('b', there, isQuiet: true),
      ),
      ('one at the top', with_('a', here), with_('b', there, pinOrder: 1)),
      ('one at the end', with_('a', here), with_('b', there, endOrder: 1)),
    ]) {
      testWidgets(what, (tester) async {
        final app = await AppTester.create(tester);
        app.hasLaneTabs = true;
        await app.createVault();
        app.account = FakeAccount(
          chats: [
            for (var i = 0; i < 20; i++)
              chat('c$i', name: 'Chat $i', last: message('$i')),
            one,
            other,
          ],
        );
        await app.start();
        await app.unlock();
        await app.settle();
        final content = inside(tester);
        await app.account.joins.join([here, there]);
        content.read(soughtChatProvider.notifier).seek('a');
        await app.settle();
        final row = find.byWidgetPredicate(
          (w) => w is ChatTile && w.chat.holds('a') && w.chat.holds('b'),
        );
        expect(row, findsOneWidget);
        final place = tester.getRect(row);
        expect(place.top, greaterThan(0));
        expect(place.bottom, lessThan(tester.view.physicalSize.height / 2));
        // It is lit up once.
        expect(
          find.ancestor(
            of: row,
            matching: find.byWidgetPredicate(
              (w) => w is AppLightUp && w.shows != null,
            ),
          ),
          findsOneWidget,
        );
        await tester.pump(const Duration(seconds: 5));
        await app.settle();
        expect(
          find.byWidgetPredicate((w) => w is AppLightUp && w.shows != null),
          findsNothing,
        );
      });
    }
  });

  testWidgets('who is probably the same stands first, with the reason', (
    tester,
  ) async {
    final app = await open(tester, isJoined: false);
    await app.tap(line.first);
    await app.run(AppAction.chatDetails);
    await app.tap(find.text(en.samePerson));
    Iterable<AppPersonRow> rows() =>
        tester.widgetList<AppPersonRow>(find.byType(AppPersonRow));
    expect(find.text(en.likelyPeople), findsOneWidget);
    expect(find.text(en.otherPeople), findsOneWidget);
    expect(find.textContaining(en.likePart), findsOneWidget);
    expect(rows().map((row) => row.title), ['Lena Brandt', 'Ben']);
    // Nobody is chosen before.
    expect(rows().map((row) => row.isChosen), everyElement(isNull));
    await tester.enterText(find.byType(AppTextInput).last, 'ben');
    await app.settle();
    expect(rows().map((row) => row.title), ['Ben']);
    expect(find.text(en.likelyPeople), findsNothing);
  });

  testWidgets('whoever was taken apart is only found by who looks', (
    tester,
  ) async {
    final app = await open(tester);
    await app.account.joins.separate(there);
    await app.settle();
    inside(tester).read(openChatProvider.notifier).open('signal');
    await app.settle();
    await app.run(AppAction.chatDetails);
    await app.tap(find.text(en.samePerson));
    expect(find.text(en.likelyPeople), findsNothing);
    expect(find.widgetWithText(AppPersonRow, 'Lena Brandt'), findsNothing);
    await tester.enterText(find.byType(AppTextInput).last, 'brandt');
    await app.settle();
    expect(find.widgetWithText(AppPersonRow, 'Lena Brandt'), findsOneWidget);
  });

  testWidgets('can be separated', (tester) async {
    final app = await open(tester);
    await app.tap(line.first);
    await app.run(AppAction.chatDetails);
    await app.tap(find.text(en.samePerson));
    await app.tap(find.widgetWithText(AppButton, en.separatePerson).first);
    expect(app.account.joins.now.all, isEmpty);
  });

  testWidgets('is read, muted and kept at the top as one', (tester) async {
    final app = await open(tester);
    await app.tap(line.first);
    await app.run(AppAction.muteChat);
    expect(
      app.account.chats
          .where((chat) => chat.id != 'ben')
          .map((chat) => chat.notices),
      everyElement(ChatNotices.none),
    );
    await app.run(AppAction.undo);
    expect(
      app.account.chats.map((chat) => chat.notices),
      everyElement(ChatNotices.all),
    );
    await app.run(AppAction.pinChat);
    expect(find.byType(AppPinnedTile), findsOneWidget);
    expect(line, findsOneWidget);
    await app.run(AppAction.pinChat);
    expect(find.byType(AppPinnedTile), findsNothing);
    expect(app.account.pins, isEmpty);
  });

  testWidgets('is found by each of the names, once', (tester) async {
    final app = await open(tester);
    await app.run(AppAction.searchList);
    await tester.enterText(find.byType(AppTextInput).first, 'Brandt');
    await app.settle();
    expect(inside(tester).read(shownChatsProvider), hasLength(1));
    expect(
      inside(tester).read(shownChatsProvider).single.holds('signal'),
      isTrue,
    );
  });

  testWidgets('is answered where they wrote, and nowhere else', (tester) async {
    final app = await open(tester);
    await app.tap(line.first);
    expect(openId(tester), 'signal');
    await app.tap(tab('Matrix'));
    expect(openId(tester), 'matrix');
    await tester.enterText(
      find.descendant(
        of: find.byType(AppComposer),
        matching: find.byType(EditableText),
      ),
      'to Matrix only',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await app.settle();
    List<Object> in_(String id) => [
      for (final m in app.account.timelines[id]!.state.messages) m.content,
    ];
    expect(in_('matrix'), contains(const TextContent('to Matrix only')));
    expect(in_('signal'), isNot(contains(const TextContent('to Matrix only'))));
  });

  testWidgets('is no news while the conversation is in sight', (tester) async {
    final app = await open(tester);
    Future<void> writes(String chatId, String sender) async {
      app.account.tell(chatId, [message('new', sender: sender)]);
      await tester.pump(NoticeKeeper.pause);
      await app.settle();
    }

    await app.tap(line.first);
    expect(openId(tester), 'signal');
    final before = app.notices.shown.length;
    await writes('matrix', here);
    expect(app.notices.shown, hasLength(before));
    // Shown apart, it is another chat again.
    await app.tap(tab('Signal'));
    await writes('matrix', here);
    expect(app.notices.shown.length, greaterThan(before));
  });
}
