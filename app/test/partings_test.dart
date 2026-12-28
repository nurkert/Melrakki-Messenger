// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app/src/chats/partings.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/account_dialog.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/home/full_swipe.dart';
import 'package:app/src/people/chat_dialog.dart';
import 'package:app/src/shared/action_button.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

/// Deleting and leaving chats of the list, by a swipe, the menu and a key.
void main() {
  final now = DateTime.now();

  Future<AppTester> open(
    WidgetTester tester, {
    Size size = phone,
    double textScale = 1,
    Set<String> fromBridge = const {},
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        for (final (i, (id, name, isDirect)) in const [
          ('b', 'Ben', true),
          ('h', 'Hut', false),
          ('m', 'Mira', true),
          ('g', 'Garden', false),
        ].indexed)
          chat(
            id,
            name: name,
            isDirect: isDirect,
            contactId: id == 'b' ? ben : null,
            last: message('hello', time: now.subtract(Duration(minutes: i))),
          ),
      ],
    );
    app.account.fromBridge.addAll(fromBridge);
    await app.start(size: size, textScale: textScale);
    await app.unlock();
    return app;
  }

  ProviderContainer content(AppTester app) => (app.phase as Unlocked).content;
  Finder tile(String name) => find.widgetWithText(AppConversationTile, name);
  Finder inToast(String text) => find.descendant(
    of: find.byType(AppToast),
    matching: find.textContaining(text),
  );
  Iterable<String> left(AppTester app) =>
      app.account.calls.where((c) => c.startsWith('leave'));

  Future<void> swipe(WidgetTester tester, String name, double by) async {
    final finger = await tester.startGesture(
      tester.getCenter(tile(name)) + const Offset(150, 0),
    );
    for (var i = 0; i < 20; i++) {
      await finger.moveBy(Offset(by / 20, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(Offset.zero);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await tester.pump();
    await tester.pump(AppDurations.base);
    await tester.pump(AppDurations.base);
    await tester.pump();
  }

  Future<void> away(WidgetTester tester) async {
    for (final state in const [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
  }

  Future<void> back(WidgetTester tester) async {
    for (final state in const [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    await tester.pump();
  }

  testApp('all the way deletes, and nothing is sent before', (tester) async {
    final app = await open(tester);
    await swipe(tester, 'Ben', -300);
    expect(tile('Ben'), findsNothing);
    expect(inToast('Ben'), findsOneWidget);
    await tester.pump(AppDurations.undo - const Duration(seconds: 1));
    expect(left(app), isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(left(app), ['leave b']);
    await app.settle();
    expect(tile('Ben'), findsNothing);
    expect(find.byType(AppToast), findsNothing);
  }, platform: TargetPlatform.iOS);

  testApp('undo brings it back, and the server never hears of it', (
    tester,
  ) async {
    final app = await open(tester);
    await swipe(tester, 'Ben', -300);
    await app.tap(find.text('Undo'));
    expect(tile('Ben'), findsOneWidget);
    expect(tester.getRect(tile('Ben')).left, greaterThanOrEqualTo(0));
    await tester.pump(AppDurations.undo * 2);
    await tester.pump();
    expect(left(app), isEmpty);
  }, platform: TargetPlatform.iOS);

  testApp('several have one time, and one press brings all back', (
    tester,
  ) async {
    final app = await open(tester);
    await swipe(tester, 'Ben', -300);
    await tester.pump(const Duration(seconds: 3));
    await swipe(tester, 'Mira', -300);
    expect(inToast('2 chats'), findsOneWidget);
    // The time of the first one began anew.
    await tester.pump(const Duration(seconds: 3));
    expect(left(app), isEmpty);
    await app.tap(find.text('Undo'));
    expect(tile('Ben'), findsOneWidget);
    expect(tile('Mira'), findsOneWidget);
    await tester.pump(AppDurations.undo * 2);
    expect(left(app), isEmpty);
  }, platform: TargetPlatform.iOS);

  testApp('half the way shows both, and a press does it', (tester) async {
    final app = await open(tester);
    await swipe(tester, 'Hut', -130);
    expect(find.text('Mute'), findsOneWidget);
    await app.tap(find.text('Leave'));
    expect(tile('Hut'), findsNothing);
    expect(inToast('You are leaving “Hut”'), findsOneWidget);
    await app.tap(find.text('Undo'));
    expect(tile('Hut'), findsOneWidget);
    expect(left(app), isEmpty);
  }, platform: TargetPlatform.iOS);

  testApp('the setting decides what all the way does', (tester) async {
    final app = await open(tester);
    await app.run(AppAction.openAccount);
    await app.tap(
      find.descendant(
        of: find.byType(AccountDialog),
        matching: find.text('Swiping all the way'),
      ),
    );
    await app.tap(
      find.descendant(
        of: find.byType(FullSwipeDialog),
        matching: find.text('Mute'),
      ),
    );
    await app.tap(find.bySemanticsLabel('Close').last);
    await app.tap(find.bySemanticsLabel('Close').last);
    await swipe(tester, 'Ben', -300);
    expect(tile('Ben'), findsOneWidget);
    expect(app.account.calls.last, 'setNotices b none');
    content(app).read(fullSwipeProvider.notifier).set(FullSwipe.nothing);
    await tester.pump();
    await swipe(tester, 'Mira', -300);
    expect(find.text('Delete'), findsOneWidget);
    expect(tile('Mira'), findsOneWidget);
    expect(left(app), isEmpty);
  }, platform: TargetPlatform.iOS);

  testApp('says that nobody else can manage it, and gives its time again', (
    tester,
  ) async {
    final app = await open(tester);
    final chat = app.account.chats.firstWhere((c) => c.id == 'h');
    final settings = FakeSettings(app.account, chat);
    app.account.settings['h'] = settings;
    final server = Completer<void>();
    settings.delay = server.future;
    await swipe(tester, 'Hut', -300);
    expect(inToast('Checking who else'), findsOneWidget);
    // As long as nobody knows, no time runs.
    await tester.pump(AppDurations.undo * 3);
    expect(left(app), isEmpty);
    server.complete();
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(inToast('Nobody else can manage it'), findsOneWidget);
    expect(inToast('you need somebody who lets you in'), findsOneWidget);
    await tester.pump(AppDurations.undo - const Duration(seconds: 1));
    expect(left(app), isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(left(app), ['leave h']);
  }, platform: TargetPlatform.iOS);

  testApp('one that is still checked holds back the time of the others', (
    tester,
  ) async {
    final app = await open(tester);
    final chat = app.account.chats.firstWhere((c) => c.id == 'h');
    final server = Completer<void>();
    app.account.settings['h'] = FakeSettings(app.account, chat)
      ..delay = server.future;
    await swipe(tester, 'Hut', -300);
    await swipe(tester, 'Ben', -300);
    await tester.pump(AppDurations.undo * 3);
    expect(left(app), isEmpty);
    server.complete();
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(inToast('Nobody else can manage one of them'), findsOneWidget);
    await tester.pump(AppDurations.undo);
    await app.settle();
    expect(left(app), unorderedEquals(['leave h', 'leave b']));
  }, platform: TargetPlatform.iOS);

  testApp('an answer while the app is away starts no time', (tester) async {
    final app = await open(tester);
    final chat = app.account.chats.firstWhere((c) => c.id == 'h');
    final server = Completer<void>();
    app.account.settings['h'] = FakeSettings(app.account, chat)
      ..delay = server.future;
    await swipe(tester, 'Hut', -300);
    await away(tester);
    server.complete();
    await tester.pump(const Duration(minutes: 1));
    await tester.pump(AppDurations.undo * 3);
    expect(left(app), isEmpty);
    await back(tester);
    expect(inToast('Nobody else can manage it'), findsOneWidget);
    await tester.pump(AppDurations.undo);
    await tester.pump();
    expect(left(app), ['leave h']);
  });

  testApp('says if that could not be checked', (tester) async {
    final app = await open(tester);
    final chat = app.account.chats.firstWhere((c) => c.id == 'h');
    app.account.settings['h'] = FakeSettings(app.account, chat)
      ..failure = AccountFailure.unreachable;
    await swipe(tester, 'Hut', -300);
    expect(inToast('could not be checked'), findsOneWidget);
  }, platform: TargetPlatform.iOS);

  testApp('says nothing of a way back where the door is open', (tester) async {
    final app = await open(tester);
    final chat = app.account.chats.firstWhere((c) => c.id == 'g');
    app.account.settings['g'] = FakeSettings(app.account, chat)
      ..state = ChatSettingsState(access: ChatAccess.everybody);
    await swipe(tester, 'Garden', -300);
    expect(find.text('You are leaving “Garden”.'), findsOneWidget);
  }, platform: TargetPlatform.iOS);

  testApp('one of a bridge is only hidden, until somebody writes', (
    tester,
  ) async {
    final app = await open(tester);
    app.account.fromBridge.add('h');
    await swipe(tester, 'Hut', -300);
    expect(tile('Hut'), findsNothing);
    expect(inToast('hidden until somebody writes'), findsOneWidget);
    expect(inToast('You are still in it'), findsOneWidget);
    await tester.pump(AppDurations.undo * 2);
    await tester.pump();
    expect(left(app), isEmpty);
    expect(tile('Hut'), findsNothing);
    // Also after a lock.
    final chats = app.account.chats;
    app.newAccount = () => FakeAccount(chats: chats);
    await app.lock();
    await app.unlock();
    expect(tile('Hut'), findsNothing);
    app.account.addChat(
      chat(
        'h',
        name: 'Hut',
        isDirect: false,
        last: message('news', time: now.add(const Duration(minutes: 1))),
      ),
    );
    await app.settle();
    expect(tile('Hut'), findsOneWidget);
  }, platform: TargetPlatform.iOS);

  testApp('a hidden one can be found and opened', (tester) async {
    final app = await open(tester);
    app.account.fromBridge.add('h');
    await swipe(tester, 'Hut', -300);
    await tester.enterText(find.byType(EditableText), 'Hut');
    await app.settle();
    await app.tap(tile('Hut').hitTestable());
    await app.tap(find.byType(BackCorner));
    expect(tile('Hut'), findsOneWidget);
  }, platform: TargetPlatform.iOS);

  testApp('if nobody can tell, nothing final is done', (tester) async {
    final app = await open(tester);
    app.account.failure = AccountFailure.unexpected;
    await swipe(tester, 'Hut', -300);
    expect(inToast('hidden until somebody writes'), findsOneWidget);
    await tester.pump(AppDurations.undo * 2);
    expect(left(app), isEmpty);
  }, platform: TargetPlatform.iOS);

  testApp('no time runs while the app is not in front', (tester) async {
    final app = await open(tester);
    await swipe(tester, 'Ben', -300);
    await tester.pump(const Duration(seconds: 3));
    await away(tester);
    await tester.pump(const Duration(minutes: 10));
    expect(left(app), isEmpty);
    await back(tester);
    expect(inToast('Ben'), findsOneWidget);
    expect(tile('Ben'), findsNothing);
    await tester.pump(AppDurations.undo - const Duration(seconds: 1));
    expect(left(app), isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(left(app), ['leave b']);
  });

  testApp('a lock or the end of the app asks again', (tester) async {
    final app = await open(tester);
    await swipe(tester, 'Ben', -300);
    final (chats, before) = (app.account.chats, app.account);
    app.newAccount = () => FakeAccount(chats: chats);
    await app.lock();
    expect(before.calls.where((c) => c.startsWith('leave')), isEmpty);
    await tester.pump(const Duration(minutes: 1));
    await app.unlock();
    expect(tile('Ben'), findsNothing);
    expect(inToast('Ben'), findsOneWidget);
    expect(left(app), isEmpty);
    await app.tap(find.text('Undo'));
    expect(tile('Ben'), findsOneWidget);
    // It is settled for good.
    await app.lock();
    await app.unlock();
    expect(tile('Ben'), findsOneWidget);
    expect(find.byType(AppToast), findsNothing);
  }, platform: TargetPlatform.iOS);

  testApp('without a connection the chat is there again, and why', (
    tester,
  ) async {
    final app = await open(tester);
    await swipe(tester, 'Ben', -300);
    app.account
      ..state = AccountState.offline
      ..failure = AccountFailure.unreachable;
    await tester.pump(AppDurations.undo);
    await app.settle();
    expect(left(app), ['leave b']);
    expect(tile('Ben'), findsOneWidget);
    expect(inToast('“Ben” is still there'), findsOneWidget);
    expect(find.text('Undo'), findsNothing);
    // It does not go on by itself later.
    app.account.state = AccountState.online;
    await tester.pump(AppDurations.undo * 3);
    expect(left(app), ['leave b']);
  }, platform: TargetPlatform.iOS);

  testApp('the end of the session takes nothing with it', (tester) async {
    final app = await open(tester);
    await swipe(tester, 'Ben', -300);
    app.account.state = AccountState.ended;
    await app.settle();
    await tester.pump(AppDurations.undo * 2);
    expect(left(app), isEmpty);
    expect(content(app).read(partingsProvider), isEmpty);
  }, platform: TargetPlatform.iOS);

  testApp('left on another device meanwhile, nothing is asked', (tester) async {
    final app = await open(tester);
    await swipe(tester, 'Ben', -300);
    await app.account.removeChat('b');
    await app.settle();
    expect(find.byType(AppToast), findsNothing);
    await tester.pump(AppDurations.undo * 2);
    expect(left(app), isEmpty);
  }, platform: TargetPlatform.iOS);

  testApp('whoever opens it meanwhile keeps it', (tester) async {
    final app = await open(tester);
    await swipe(tester, 'Ben', -300);
    content(app).read(openChatProvider.notifier).open('b');
    await app.settle();
    await tester.pump(AppDurations.undo * 2);
    expect(left(app), isEmpty);
    expect(content(app).read(partingsProvider), isEmpty);
  }, platform: TargetPlatform.iOS);

  testApp('another toast does not take the way back away', (tester) async {
    final app = await open(tester);
    await swipe(tester, 'Ben', -300);
    await tester.pump(const Duration(seconds: 2));
    await swipe(tester, 'Mira', 130);
    expect(inToast('unread'), findsOneWidget);
    await tester.pump(AppDurations.undo);
    await tester.pump();
    // Nothing went while nobody could take it back.
    expect(left(app), isEmpty);
    expect(inToast('Ben'), findsOneWidget);
    await tester.pump(AppDurations.undo - const Duration(seconds: 1));
    expect(left(app), isEmpty);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(left(app), ['leave b']);
  }, platform: TargetPlatform.iOS);

  testApp('one that is hidden meanwhile says so, and both can come back', (
    tester,
  ) async {
    final app = await open(tester);
    app.account.fromBridge.add('h');
    await swipe(tester, 'Ben', -300);
    await swipe(tester, 'Hut', -300);
    expect(inToast('“Hut” is hidden'), findsOneWidget);
    await app.tap(find.text('Undo'));
    expect(tile('Hut'), findsOneWidget);
    expect(inToast('Ben'), findsOneWidget);
    expect(left(app), isEmpty);
    await app.tap(find.text('Undo'));
    expect(tile('Ben'), findsOneWidget);
    await tester.pump(AppDurations.undo * 2);
    expect(left(app), isEmpty);
  }, platform: TargetPlatform.iOS);

  testApp('a new message of the other person keeps the chat', (tester) async {
    final app = await open(tester);
    final after = now.add(const Duration(minutes: 1));
    Chat written(String id, String name, {required bool isDirect}) => chat(
      id,
      name: name,
      isDirect: isDirect,
      contactId: isDirect ? ben : null,
      unread: 1,
      last: message('wait!', id: 'new', time: after),
    );
    await swipe(tester, 'Ben', -300);
    await swipe(tester, 'Hut', -300);
    app.account.addChat(written('b', 'Ben', isDirect: true));
    app.account.addChat(written('h', 'Hut', isDirect: false));
    await app.settle();
    expect(tile('Ben'), findsOneWidget);
    expect(inToast('“Ben” stays'), findsOneWidget);
    // A group is never silent for long.
    expect(tile('Hut'), findsNothing);
    await tester.pump(AppDurations.undo);
    await tester.pump();
    await tester.pump(AppDurations.undo);
    await tester.pump();
    expect(left(app), ['leave h']);
  }, platform: TargetPlatform.iOS);

  testApp('also one that came while the app was locked', (tester) async {
    final app = await open(tester);
    await swipe(tester, 'Ben', -300);
    final chats = [
      chat(
        'b',
        name: 'Ben',
        contactId: ben,
        last: message('wait!', time: now.add(const Duration(minutes: 1))),
      ),
      ...app.account.chats.where((c) => c.id != 'b'),
    ];
    app.newAccount = () => FakeAccount(chats: chats);
    await app.lock();
    await app.unlock();
    await app.settle();
    expect(tile('Ben'), findsOneWidget);
    await tester.pump(AppDurations.undo * 2);
    expect(left(app), isEmpty);
  }, platform: TargetPlatform.iOS);

  testApp('an old note does not leave a chat that one comes back into', (
    tester,
  ) async {
    final app = await open(tester);
    await swipe(tester, 'Hut', -300);
    app.account.fromBridge.add('m');
    await swipe(tester, 'Mira', -300);
    final all = app.account.chats;
    // Left by another device while this one was locked.
    app.newAccount = () => FakeAccount(
      chats: [
        for (final chat in all)
          if (chat.id != 'h' && chat.id != 'm') chat,
      ],
    );
    await app.lock();
    await app.unlock();
    await app.settle();
    for (final id in ['h', 'm']) {
      app.account.addChat(all.firstWhere((c) => c.id == id));
    }
    await app.settle();
    expect(tile('Hut'), findsOneWidget);
    expect(tile('Mira'), findsOneWidget);
    await tester.pump(AppDurations.undo * 2);
    expect(left(app), isEmpty);
  }, platform: TargetPlatform.iOS);

  testApp('says that something unsent goes too', (tester) async {
    final app = await open(tester);
    app.account.storedDrafts[app.account.userId] = {
      'b': const Draft('Dear Ben'),
    };
    await swipe(tester, 'Mira', -300);
    expect(inToast('not sent'), findsNothing);
    await swipe(tester, 'Ben', -300);
    expect(inToast('not sent there goes too'), findsOneWidget);
    await app.tap(find.text('Undo'));
    expect(app.account.draftOf('b')!.text, 'Dear Ben');
  }, platform: TargetPlatform.iOS);

  testApp('the finger keeps its chat when another moves up', (tester) async {
    final app = await open(tester);
    final finger = await tester.startGesture(
      tester.getCenter(tile('Mira')) + const Offset(150, 0),
    );
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(-15, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    app.account.addChat(
      chat(
        'g',
        name: 'Garden',
        isDirect: false,
        last: message('news', time: now.add(const Duration(minutes: 1))),
      ),
    );
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await finger.moveBy(const Offset(-15, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await finger.up();
    await app.settle();
    expect(tile('Mira'), findsNothing);
    for (final name in ['Garden', 'Ben', 'Hut']) {
      expect(tile(name), findsOneWidget);
    }
    await tester.pump(AppDurations.undo);
    await tester.pump();
    expect(left(app), ['leave m']);
  }, platform: TargetPlatform.iOS);

  testApp('the words fit what happens, before and after', (tester) async {
    final app = await open(tester, fromBridge: {'b'});
    expect(
      tester.widget<AppConversationTile>(tile('Ben')).spokenActions.keys,
      contains('Hide until somebody writes'),
    );
    await swipe(tester, 'Ben', -130);
    expect(find.text('Hide'), findsOneWidget);
    expect(find.text('Delete'), findsNothing);
    await app.tap(find.text('Hide'));
    expect(inToast('hidden until somebody writes'), findsOneWidget);
  }, platform: TargetPlatform.iOS);

  testApp('a message with an older time brings a hidden one back', (
    tester,
  ) async {
    final app = await open(tester, fromBridge: {'b'});
    await swipe(tester, 'Ben', -300);
    final last = app.account.chats.firstWhere((c) => c.id == 'b').lastMessage!;
    // The bridge gives it the time of the other service.
    app.account.addChat(
      chat(
        'b',
        name: 'Ben',
        contactId: ben,
        unread: 1,
        last: message(
          'late',
          time: last.time.subtract(const Duration(minutes: 5)),
        ),
      ),
    );
    await app.settle();
    expect(tile('Ben'), findsOneWidget);
  }, platform: TargetPlatform.iOS);

  testApp('by the menu and by a key, with undo by a key', (tester) async {
    final app = await open(tester, size: desktop);
    await app.tap(tile('Hut'));
    expect(find.byType(ConversationView), findsOneWidget);
    Future<void> keys(LogicalKeyboardKey key, {bool shift = false}) async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      if (shift) await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(key);
      if (shift) await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await app.settle();
    }

    await keys(LogicalKeyboardKey.keyG, shift: true);
    expect(tile('Hut'), findsNothing);
    expect(find.byType(ConversationView), findsNothing);
    await keys(LogicalKeyboardKey.keyZ);
    expect(tile('Hut'), findsOneWidget);
    // It was open, and is again.
    expect(find.byType(ConversationView), findsOneWidget);

    await tester.tap(tile('Mira'), buttons: kSecondaryButton);
    await app.settle();
    await app.tap(find.widgetWithText(AppPressable, 'Delete').last);
    expect(tile('Mira'), findsNothing);
    await tester.pump(AppDurations.undo);
    await tester.pump();
    expect(left(app), ['leave m']);
  });

  testApp('the keyboard stays at its place in the list', (tester) async {
    final app = await open(tester, size: desktop);
    tester.widget<AppConversationTile>(tile('Hut')).focusNode!.requestFocus();
    await app.settle();
    await app.run(AppAction.leaveChat);
    expect(tile('Hut'), findsNothing);
    expect(
      tester.widget<AppConversationTile>(tile('Mira')).focusNode!.hasFocus,
      isTrue,
    );
  });

  testApp('a screen reader has it among the actions of a chat', (tester) async {
    final app = await open(tester);
    final actions = tester
        .widget<AppConversationTile>(tile('Hut'))
        .spokenActions;
    expect(actions.keys, containsAll(['Mute', 'Leave']));
    actions['Leave']!();
    await app.settle();
    expect(tile('Hut'), findsNothing);
    final toast = tester.getSemantics(find.byType(AppToast));
    expect(toast.getSemanticsData().flagsCollection.isLiveRegion, isTrue);
  }, platform: TargetPlatform.iOS);

  testApp('the details of a chat still leave as before', (tester) async {
    final app = await open(tester);
    await app.tap(tile('Garden'));
    await app.run(AppAction.chatDetails);
    expect(find.byType(ChatDialog), findsOneWidget);
    await app.tap(find.widgetWithText(AppRow, 'Leave'));
    await app.press('Leave');
    await app.settle();
    expect(left(app), ['leave g']);
  }, platform: TargetPlatform.iOS);
}
