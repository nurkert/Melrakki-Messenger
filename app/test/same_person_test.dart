// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/chats/session_providers.dart';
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
      final ways = tester.widget<AppWays>(find.byType(AppWays));
      expect(ways.ways.map((way) => way.id), ['matrix', 'signal']);
      expect(ways.open, 'signal');
      // Both stand in one conversation, and each says through what it came.
      expect(find.byType(AppBubble), findsNWidgets(2));
      expect(find.byType(AppWayLabel), findsNWidgets(2));
      await app.tap(
        find.descendant(
          of: find.byType(AppWays),
          matching: find.text('Matrix'),
        ),
      );
      expect(openId(tester), 'matrix');
      expect(find.byType(AppBubble), findsNWidgets(2));
      await app.tap(find.bySemanticsLabel(en.waysTogether));
      expect(find.byType(AppBubble), findsOneWidget);
      expect(find.byType(AppWayLabel), findsNothing);
      await app.tap(find.bySemanticsLabel(en.waysTogether));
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
    expect(find.byType(AppWays), findsNothing);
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
    expect(find.byType(AppWays), findsOneWidget);
    await app.run(AppAction.undo);
    expect(app.account.joins.now.all, isEmpty);
    expect(find.byType(AppWays), findsNothing);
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
    // The line above the message of the other way leads there.
    await app.tap(
      find.descendant(
        of: find.byType(AppWayLabel),
        matching: find.text('Matrix'),
      ),
    );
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
    await app.tap(find.bySemanticsLabel(en.waysTogether));
    await writes('matrix', here);
    expect(app.notices.shown.length, greaterThan(before));
  });
}
