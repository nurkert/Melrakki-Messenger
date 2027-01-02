// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/l10n/generated/app_localizations.dart';
import 'package:app/l10n/generated/app_localizations_de.dart';
import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/chat_list.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

/// The chats at the top of the list.
void main() {
  ProviderContainer content(AppTester app) => (app.phase as Unlocked).content;
  Finder tile(String name) => find.widgetWithText(AppPinnedTile, name);
  Finder row(String name) => find.widgetWithText(AppConversationTile, name);

  Future<AppTester> open(
    WidgetTester tester, {
    int count = 5,
    List<String> pins = const [],
    List<String> ends = const [],
    Size size = desktop,
    Locale locale = const Locale('en'),
    double textScale = 1,
    void Function(FakeAccount account)? prepare,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        for (var i = 0; i < count; i++)
          chat(
            'c$i',
            name: 'Chat $i',
            pinOrder: pins.contains('c$i') ? pins.indexOf('c$i') << 20 : null,
            endOrder: ends.contains('c$i') ? ends.indexOf('c$i') << 20 : null,
            last: message('text $i'),
          ),
      ],
      messages: {
        for (var i = 0; i < count; i++) 'c$i': [message('text $i')],
      },
    );
    prepare?.call(app.account);
    await app.start(size: size, locale: locale, textScale: textScale);
    await app.unlock();
    return app;
  }

  /// Another device keeps [id] at the end, behind [after].
  Future<void> toEnd(AppTester app, String id, {required String? after}) =>
      app.account.keep(
        KeptPlace.end,
        app.account.orderAt(KeptPlace.end).place(id, after: after),
      );

  /// The IDs at the top or the end, as they are seen: from the start to the end of a line,
  /// and then down.
  List<String> seen(WidgetTester tester) {
    final tiles = [
      for (final tile in tester.widgetList<AppPinnedTile>(
        find.byType(AppPinnedTile),
      ))
        (
          name: 'c${tile.name.split(' ').last}',
          at: tester.getTopLeft(find.byWidget(tile)),
        ),
    ];
    tiles.sort(
      (a, b) => (a.at.dy - b.at.dy).abs() > 1
          ? a.at.dy.compareTo(b.at.dy)
          : a.at.dx.compareTo(b.at.dx),
    );
    return [for (final tile in tiles) tile.name];
  }

  Future<void> press(
    AppTester app,
    AppAction action, {
    KeySystem system = KeySystem.linux,
  }) async {
    final combo = action.defaultCombo(isApple: system.isApple)!;
    final held = [
      for (final modifier in combo.modifiers)
        switch (modifier) {
          KeyModifier.alt => LogicalKeyboardKey.altLeft,
          KeyModifier.shift => LogicalKeyboardKey.shiftLeft,
          KeyModifier.control => LogicalKeyboardKey.controlLeft,
          KeyModifier.primary =>
            system.isApple
                ? LogicalKeyboardKey.metaLeft
                : LogicalKeyboardKey.controlLeft,
        },
    ];
    for (final key in held) {
      await app.tester.sendKeyDownEvent(key);
    }
    await app.tester.sendKeyEvent(switch (combo.key) {
      'ArrowUp' => LogicalKeyboardKey.arrowUp,
      'ArrowDown' => LogicalKeyboardKey.arrowDown,
      'U' => LogicalKeyboardKey.keyU,
      'Z' => LogicalKeyboardKey.keyZ,
      'K' => LogicalKeyboardKey.keyK,
      final key => throw ArgumentError(key),
    });
    for (final key in held.reversed) {
      await app.tester.sendKeyUpEvent(key);
    }
    await app.settle();
  }

  /// Tab, until the keyboard is at [chatId] in the list.
  Future<void> tabTo(AppTester app, String chatId) async {
    for (var i = 0; i < 40; i++) {
      if (content(app).read(focusedChatProvider) == chatId) return;
      await app.tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await app.tester.pump();
    }
    fail('the keyboard does not get to $chatId');
  }

  String? focused(AppTester app) => content(app).read(focusedChatProvider);

  Finder chats() => find.descendant(
    of: find.byType(ChatList),
    matching: find.byWidgetPredicate((w) => w is CustomScrollView),
  );

  ScrollPosition scroll(WidgetTester tester) =>
      tester.widget<CustomScrollView>(chats()).controller!.position;

  testApp('stand first, and the one with the newest message before all', (
    tester,
  ) async {
    // The later ones have the newer messages.
    final app = await open(tester, pins: ['c0', 'c2', 'c1']);
    expect(seen(tester), ['c2', 'c1', 'c0']);
    app.account.chats = [
      chat('c0', name: 'Chat 0', last: message('now')),
      ...app.account.chats.where((c) => c.id != 'c0'),
    ];
    await app.settle();
    expect(seen(tester), ['c0', 'c2', 'c1']);
    // Nobody moves them by hand.
    await tester.tap(tile('Chat 2'), buttons: kSecondaryButton);
    await app.settle();
    expect(find.text('Remove from the top'), findsOneWidget);
    expect(find.textContaining('Move forward'), findsNothing);
    expect(find.textContaining('Move back'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    final mouse = await tester.startGesture(
      tester.getCenter(tile('Chat 0')),
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 0; i < 10; i++) {
      await mouse.moveBy(const Offset(15, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await mouse.up();
    await app.settle();
    expect(seen(tester), ['c0', 'c2', 'c1']);
    expect(app.account.calls.where((c) => c.startsWith('pin')), isEmpty);
  });

  testApp('the line begins with the newest when the app comes back', (
    tester,
  ) async {
    final app = await open(
      tester,
      count: 12,
      size: phone,
      pins: [for (var i = 0; i < 8; i++) 'c$i'],
    );
    expect(tester.getTopLeft(tile('Chat 7')).dx, lessThan(20));
    await tester.drag(tile('Chat 6'), const Offset(-500, 0));
    await app.settle();
    expect(tester.getTopLeft(tile('Chat 7')).dx, lessThan(-100));
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await app.settle();
    expect(tester.getTopLeft(tile('Chat 7')).dx, inInclusiveRange(0, 20));
  }, platform: TargetPlatform.linux);

  testApp('stand there whatever else happens in them', (tester) async {
    final app = await open(tester, pins: ['c3', 'c1']);
    expect(seen(tester), ['c3', 'c1']);
    expect(row('Chat 1'), findsNothing, reason: 'nobody is there twice');
    expect(row('Chat 0'), findsOneWidget);
    app.account.changeChat('c1', unread: 4);
    app.account.chats = [...app.account.chats.reversed];
    await app.settle();
    expect(seen(tester), ['c3', 'c1']);
    expect(find.text('4'), findsOneWidget);
    // One that is gone leaves no gap, and one that comes takes its place.
    final gone = app.account.chats.firstWhere((c) => c.id == 'c3');
    app.account.chats = [...app.account.chats.where((c) => c.id != 'c3')];
    await app.settle();
    expect(seen(tester), ['c1']);
    app.account.chats = [...app.account.chats, gone];
    await app.settle();
    expect(seen(tester), ['c3', 'c1']);
  });

  testApp('the keys to the next chat follow what is seen', (tester) async {
    final app = await open(tester, pins: ['c3', 'c1']);
    final open_ = content(app).read(openChatProvider.notifier);
    final way = <String?>[];
    for (var i = 0; i < 5; i++) {
      open_.move(1);
      way.add(content(app).read(openChatProvider));
    }
    expect(way, ['c3', 'c1', 'c0', 'c2', 'c4']);
    await app.settle();
  });

  testApp('the menu keeps one at the end and moves it, with undo', (
    tester,
  ) async {
    final app = await open(tester, ends: ['c0']);
    Future<void> choose(Finder on, String entry) async {
      await tester.tap(on, buttons: kSecondaryButton);
      await app.settle();
      await app.tap(find.text(entry));
    }

    await choose(row('Chat 2'), 'Keep at the end');
    expect(seen(tester), ['c0', 'c2']);
    expect(find.text('Stays at the end'), findsOneWidget);
    await tester.tap(tile('Chat 2'), buttons: kSecondaryButton);
    await app.settle();
    expect(find.text('Move back'), findsNothing);
    await app.tap(find.text('Move forward'));
    expect(seen(tester), ['c2', 'c0']);
    expect(find.text('Place 1 of 2'), findsOneWidget);
    await app.tap(find.text('Undo'));
    expect(seen(tester), ['c0', 'c2']);
    await choose(tile('Chat 0'), 'Remove from the end');
    expect(seen(tester), ['c2']);
    expect(row('Chat 0'), findsOneWidget);
    await app.tap(find.text('Undo'));
    expect(seen(tester), ['c0', 'c2']);
  });

  testApp('the page about a chat has it too', (tester) async {
    final app = await open(tester, pins: ['c0']);
    for (final entry in ['Keep at the top', 'Remove from the top']) {
      final on = entry.startsWith('Keep') ? row('Chat 2') : tile('Chat 2');
      await tester.tap(on, buttons: kSecondaryButton);
      await app.settle();
      await app.tap(find.text('About this chat'));
      await app.tap(find.widgetWithText(AppRow, entry));
      expect(find.byType(AppDialog), findsNothing);
    }
    expect(app.account.calls.where((c) => c.contains('pin')), [
      'pin c2 c0',
      'unpin c2',
    ]);
  });

  testApp('works by keys alone, and the keyboard goes along', (tester) async {
    final app = await open(tester, ends: ['c0', 'c1']);
    await tabTo(app, 'c3');
    await app.run(AppAction.endChat);
    expect(seen(tester), ['c0', 'c1', 'c3']);
    expect(focused(app), 'c3');
    await press(app, AppAction.pinnedChatForward);
    await press(app, AppAction.pinnedChatForward);
    expect(seen(tester), ['c3', 'c0', 'c1']);
    // There is nothing before the first.
    await press(app, AppAction.pinnedChatForward);
    expect(seen(tester), ['c3', 'c0', 'c1']);
    expect(focused(app), 'c3');
    // Several steps are one way back.
    await press(app, AppAction.undo);
    expect(seen(tester), ['c0', 'c1', 'c3']);
    await press(app, AppAction.pinnedChatForward);
    await press(app, AppAction.pinnedChatBack);
    expect(seen(tester), ['c0', 'c1', 'c3']);
    await app.run(AppAction.endChat);
    expect(seen(tester), ['c0', 'c1']);
    expect(focused(app), 'c3', reason: 'it is a row again');
    expect(row('Chat 3'), findsOneWidget);
  });

  testApp(
    'works by the keys of a Mac as well',
    platform: TargetPlatform.macOS,
    (tester) async {
      final app = await open(tester, ends: ['c0']);
      await tabTo(app, 'c3');
      await app.run(AppAction.endChat);
      await press(app, AppAction.pinnedChatForward, system: KeySystem.apple);
      expect(seen(tester), ['c3', 'c0']);
    },
  );

  testApp('the menu gives the keyboard back to the chat', (tester) async {
    final app = await open(tester, ends: ['c0', 'c1']);
    await tabTo(app, 'c3');
    Future<void> choose(Finder on, String entry) async {
      await tester.tap(on, buttons: kSecondaryButton);
      await app.settle();
      await app.tap(find.text(entry));
    }

    await choose(row('Chat 3'), 'Keep at the end');
    expect(focused(app), 'c3');
    await choose(tile('Chat 3'), 'Move forward');
    expect(focused(app), 'c3');
    await choose(tile('Chat 3'), 'Remove from the end');
    expect(focused(app), 'c3');
  });

  testApp('a menu does what it says, whatever comes in meanwhile', (
    tester,
  ) async {
    final app = await open(tester, ends: ['c0', 'c1']);
    Future<void> menu(Finder on) async {
      await tester.tap(on, buttons: kSecondaryButton);
      await app.settle();
    }

    // Another device was first.
    await menu(row('Chat 2'));
    await toEnd(app, 'c2', after: 'c0');
    await app.settle();
    await app.tap(find.text('Keep at the end'));
    expect(seen(tester), ['c0', 'c2', 'c1']);
    await menu(tile('Chat 2'));
    await app.account.unpin('c2');
    await app.settle();
    await app.tap(find.text('Remove from the end'));
    expect(seen(tester), ['c0', 'c1']);
    // Its row went, and its place in the list with it.
    await menu(row('Chat 3'));
    await toEnd(app, 'c3', after: null);
    await app.settle();
    await app.tap(find.text('About this chat'));
    expect(find.byType(AppDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await app.settle();
    // The chat itself went.
    for (final entry in ['Move back', 'Remove from the end']) {
      final chats = app.account.chats;
      await menu(tile('Chat 3'));
      app.account.chats = [...chats.where((c) => c.id != 'c3')];
      await app.settle();
      await app.tap(find.text(entry));
      expect(tester.takeException(), isNull);
      expect(seen(tester), ['c0', 'c1']);
      app.account.chats = chats;
      await app.settle();
    }
  });

  testApp('undo brings none back that another device has let go', (
    tester,
  ) async {
    final app = await open(tester, ends: ['c0', 'c1', 'c2']);
    await tabTo(app, 'c2');
    await press(app, AppAction.pinnedChatForward);
    expect(seen(tester), ['c0', 'c2', 'c1']);
    await app.account.unpin('c2');
    await app.settle();
    await press(app, AppAction.undo);
    expect(seen(tester), ['c0', 'c1']);
    // One that stood before it is gone: behind the one before that.
    await tabTo(app, 'c1');
    await press(app, AppAction.pinnedChatForward);
    await app.account.unpin('c0');
    await toEnd(app, 'c4', after: 'c1');
    await app.settle();
    await press(app, AppAction.undo);
    expect(seen(tester), ['c1', 'c4']);
  });

  testApp('without the keyboard in the list the open chat is meant', (
    tester,
  ) async {
    final app = await open(tester);
    await app.tap(row('Chat 2'));
    expect(focused(app), isNull);
    await press(app, AppAction.pinChat);
    expect(seen(tester), ['c2']);
  });

  testApp('a chat far down is followed to the top and back', (tester) async {
    final app = await open(tester, count: 60, pins: ['c0', 'c1', 'c2']);
    scroll(tester).jumpTo(2000);
    await app.settle();
    final name = tester
        .widgetList<AppConversationTile>(find.byType(AppConversationTile))
        .elementAt(6)
        .name;
    final id = 'c${name.split(' ').last}';
    Focus.of(tester.element(find.text(name))).requestFocus();
    await app.settle();
    expect(focused(app), id);
    await press(app, AppAction.pinChat);
    expect(focused(app), id);
    final list = tester.getRect(chats());
    expect(list.contains(tester.getCenter(tile(name))), isTrue);
    await press(app, AppAction.pinChat);
    expect(focused(app), id);
    expect(list.contains(tester.getCenter(row(name))), isTrue);
  });

  testApp('the list stays where it is', (tester) async {
    final app = await open(tester, count: 60, pins: ['c0', 'c1', 'c2']);
    double top(String name) => tester.getTopLeft(row(name)).dy;
    for (final offset in [60.0, 700.0]) {
      scroll(tester).jumpTo(offset);
      await app.settle();
      final names = [
        for (final tile in tester.widgetList<AppConversationTile>(
          find.byType(AppConversationTile),
        ))
          tile.name,
      ];
      final name = names[names.length ~/ 2];
      final before = top(name);
      // A fourth one begins a line of its own.
      await app.account.pin('c50', after: 'c2');
      await tester.pump();
      expect(top(name), moreOrLessEquals(before), reason: 'at $offset');
      // It got a message, and goes to the front of the others.
      app.account.addChat(app.account.chats.firstWhere((c) => c.id == 'c55'));
      await tester.pump();
      // Where the others begin in view, that is seen.
      final by = offset < 300 ? tester.getSize(row(name)).height + 2 : 0;
      expect(top(name), moreOrLessEquals(before + by));
      await app.account.unpin('c50');
      await tester.pump();
      // The line above it is gone, and there is not always enough above.
      if (offset > 300) expect(top(name), moreOrLessEquals(before));
      await app.settle();
    }
    // At the very top what is new is seen.
    scroll(tester).jumpTo(0);
    await app.settle();
    await app.account.pin('c50', after: null);
    await app.settle();
    expect(scroll(tester).pixels, 0);
  });

  group('the mouse', () {
    Future<TestGesture> drag(
      WidgetTester tester,
      String from,
      Offset to,
    ) async {
      final start = tester.getCenter(tile(from));
      final mouse = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      for (var i = 1; i <= 10; i++) {
        await mouse.moveTo(Offset.lerp(start, to, i / 10)!);
        await tester.pump(const Duration(milliseconds: 16));
      }
      return mouse;
    }

    testApp('drags one to another place, and the others make room', (
      tester,
    ) async {
      final app = await open(tester, ends: ['c0', 'c1', 'c2', 'c3']);
      final mouse = await drag(
        tester,
        'Chat 0',
        tester.getCenter(tile('Chat 1')),
      );
      await app.settle();
      expect(seen(tester), ['c1', 'c0', 'c2', 'c3']);
      expect(app.account.calls.where((c) => c.startsWith('end')), isEmpty);
      await mouse.up();
      await app.settle();
      expect(app.account.calls.last, 'end c0 c1');
      expect(seen(tester), ['c1', 'c0', 'c2', 'c3']);
      expect(content(app).read(openChatProvider), isNull, reason: 'no press');
      await app.tap(find.text('Undo'));
      expect(seen(tester), ['c0', 'c1', 'c2', 'c3']);
    });

    testApp('lets go where it was, and nothing is done', (tester) async {
      final app = await open(tester, ends: ['c0', 'c1']);
      final at = tester.getCenter(tile('Chat 0'));
      final mouse = await drag(tester, 'Chat 0', at + const Offset(0, 30));
      await mouse.up();
      await app.settle();
      expect(app.account.calls.where((c) => c.startsWith('end')), isEmpty);
      expect(tester.getCenter(tile('Chat 0')), at);
    });

    testApp('loses one that goes meanwhile, and keeps one that stays', (
      tester,
    ) async {
      final app = await open(tester, ends: ['c0', 'c1', 'c2']);
      final to = tester.getCenter(tile('Chat 2'));
      var mouse = await drag(tester, 'Chat 0', to);
      await app.account.unpin('c0');
      await app.settle();
      await mouse.moveBy(const Offset(5, 5));
      await mouse.up();
      await app.settle();
      expect(seen(tester), ['c1', 'c2']);
      mouse = await drag(tester, 'Chat 1', to);
      await toEnd(app, 'c4', after: 'c2');
      await app.settle();
      await mouse.up();
      await app.settle();
      expect(seen(tester).toSet(), {'c1', 'c2', 'c4'});
      expect(tester.takeException(), isNull);
    });

    testApp('ends with the lock', (tester) async {
      final app = await open(tester, ends: ['c0', 'c1', 'c2']);
      final mouse = await drag(
        tester,
        'Chat 0',
        tester.getCenter(tile('Chat 2')),
      );
      await app.lock();
      await mouse.moveBy(const Offset(5, 5));
      await mouse.up();
      await app.settle();
      expect(app.account.calls.where((c) => c.startsWith('end')), isEmpty);
    });
  });

  group('a finger', () {
    testApp('rests for the menu, and drags when it moves', (tester) async {
      final app = await open(tester, size: phone, ends: ['c0', 'c1', 'c2']);
      await tester.longPress(tile('Chat 1'));
      await app.settle();
      expect(find.text('Remove from the end'), findsOneWidget);
      await tester.tapAt(const Offset(5, 300));
      await app.settle();

      final to = tester.getCenter(tile('Chat 0'));
      final finger = await tester.startGesture(
        tester.getCenter(tile('Chat 2')),
      );
      await tester.pump(const Duration(milliseconds: 600));
      for (var i = 0; i < 10; i++) {
        await finger.moveTo(
          Offset.lerp(tester.getCenter(tile('Chat 2')), to, 0.4)!,
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      await finger.moveTo(to);
      await tester.pump(const Duration(milliseconds: 16));
      await finger.up();
      await app.settle();
      expect(seen(tester), ['c2', 'c0', 'c1']);
      expect(find.text('Remove from the end'), findsNothing);
    }, platform: TargetPlatform.iOS);

    testApp('that moves at once scrolls', (tester) async {
      final app = await open(
        tester,
        size: phone,
        count: 40,
        pins: ['c0', 'c1', 'c2'],
      );
      await tester.drag(tile('Chat 1'), const Offset(0, -200));
      await app.settle();
      expect(scroll(tester).pixels, greaterThan(100));
      expect(app.account.calls.where((c) => c.startsWith('pin')), isEmpty);
    }, platform: TargetPlatform.iOS);

    testApp('swipes further than for "read"', (tester) async {
      final app = await open(tester, size: phone);
      Future<void> swipe(double by) async {
        final finger = await tester.startGesture(
          tester.getCenter(row('Chat 3')) - const Offset(60, 0),
        );
        for (var i = 0; i < 20; i++) {
          await finger.moveBy(Offset(by / 20, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.pump(const Duration(milliseconds: 100));
        await finger.up();
        await app.settle();
      }

      await swipe(120);
      expect(app.account.calls.last, startsWith('markUnread'));
      expect(seen(tester), isEmpty);
      // Long out of habit, but not across half of the row.
      await swipe(175);
      expect(app.account.calls.last, startsWith('markRead'));
      expect(seen(tester), isEmpty);
      await swipe(200);
      expect(seen(tester), ['c3']);
    }, platform: TargetPlatform.iOS);
  });

  testApp('no more than $mostPins, and that is said', (tester) async {
    final app = await open(
      tester,
      count: 12,
      pins: [for (var i = 0; i < mostPins; i++) 'c$i'],
    );
    await tabTo(app, 'c10');
    await press(app, AppAction.pinChat);
    expect(find.textContaining('Up to 9 chats can stay'), findsOneWidget);
    expect(seen(tester), hasLength(mostPins));
    // More can come from another device. All are shown, and can go.
    app.account.pins = [...app.account.pins, 'c10', 'c11'];
    app.account.chats = app.account.chats;
    await app.settle();
    expect(seen(tester), hasLength(mostPins + 2));
    await tabTo(app, 'c10');
    await press(app, AppAction.pinChat);
    expect(seen(tester), hasLength(mostPins + 1));
  });

  testApp('what fails is said, and nothing moves', (tester) async {
    final app = await open(tester, ends: ['c0', 'c1']);
    await tabTo(app, 'c1');
    app.account.failure = AccountFailure.unexpected;
    await press(app, AppAction.pinnedChatForward);
    expect(seen(tester), ['c0', 'c1']);
    expect(find.widgetWithText(AppToast, 'Close'), findsOneWidget);
  });

  for (final (locale, words) in [
    (const Locale('en'), ['pin chat', 'pin']),
    (const Locale('de'), ['anheften', 'anpinnen', 'angeheftet']),
  ]) {
    testApp('who looks for $words finds them', (tester) async {
      final app = await open(tester, locale: locale, pins: ['c0', 'c1']);
      await tabTo(app, 'c1');
      final texts = AppLocalizations.of(tester.element(find.byType(ChatList)));
      for (final word in words) {
        await press(app, AppAction.openPalette);
        await tester.enterText(
          find.descendant(
            of: find.byType(AppDialog),
            matching: find.byType(EditableText),
          ),
          word,
        );
        await app.settle();
        expect(find.text(texts.actionPinChat), findsOneWidget, reason: word);
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await app.settle();
      }
    });
  }

  testApp('are rows like all others in the search', (tester) async {
    final app = await open(tester, pins: ['c3']);
    await tester.enterText(find.byType(EditableText).first, 'Chat');
    await app.settle();
    expect(tile('Chat 3'), findsNothing);
    final names = [
      for (final tile in tester.widgetList<AppConversationTile>(
        find.byType(AppConversationTile),
      ))
        tile.name,
    ];
    expect(names.first, 'Chat 0', reason: 'by activity');
    expect(names, contains('Chat 3'));
    await tester.tap(row('Chat 3'), buttons: kSecondaryButton);
    await app.settle();
    expect(find.text('Remove from the top'), findsOneWidget);
  });

  testApp('a screen reader hears everything, and can move them', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = await open(
      tester,
      ends: ['c0', 'c1'],
      prepare: (account) => account
        ..changeChat('c1', unread: 2, notices: ChatNotices.none)
        ..storedDrafts[anna] = {'c0': const Draft('half a thought')},
    );
    expect(find.bySemanticsLabel('Chats at the end'), findsOneWidget);
    final node = tester.getSemantics(tile('Chat 1'));
    final data = node.getSemanticsData();
    expect(
      data.label,
      matches(RegExp('^Chat 1, Muted, 2 unread messages, .*text 1')),
    );
    expect(
      tester.getSemantics(tile('Chat 0')).getSemanticsData().label,
      matches(RegExp('^Chat 0, .*half a thought')),
    );
    int action(String label) => CustomSemanticsAction.getIdentifier(
      CustomSemanticsAction(label: label),
    );
    // Without the words for the long press, which are no action of their own.
    final labels = {
      for (final id in data.customSemanticsActionIds!)
        ?CustomSemanticsAction.getAction(id)!.label,
    };
    expect(labels, {
      'Delete',
      'Mark as read', 'Unmute', 'Remove from the end', 'Move forward', //
      'Keep at the top', 'Rename', 'About this chat',
    });
    tester.binding.performSemanticsAction(
      SemanticsActionEvent(
        type: SemanticsAction.customAction,
        arguments: action('Move forward'),
        nodeId: node.id,
        viewId: tester.view.viewId,
      ),
    );
    await app.settle();
    expect(seen(tester), ['c1', 'c0']);
    expect(
      tester.getSemantics(tile('Chat 1')).id,
      node.id,
      reason: 'the reader stays at it',
    );
    final said = find.ancestor(
      of: find.text('Place 1 of 2'),
      matching: find.byWidgetPredicate(
        (w) => w is Semantics && (w.properties.liveRegion ?? false),
      ),
    );
    expect(said, findsOneWidget);
    semantics.dispose();
  });

  testApp('a name that is cut is shown whole under the pointer', (
    tester,
  ) async {
    const name = 'Community garden behind the old railway station';
    final app = await open(
      tester,
      pins: ['c0', 'c1'],
      prepare: (account) => account.chats = [
        for (final c in account.chats)
          c.id == 'c0' ? chat('c0', name: name, pinOrder: 0) : c,
      ],
    );
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    Future<void> rest(Finder on) async {
      await mouse.moveTo(tester.getCenter(on) - const Offset(5, 0));
      await tester.pump();
      await mouse.moveTo(tester.getCenter(on));
      await tester.pump(AppDurations.hint);
      await app.settle();
    }

    Finder shown(String name) => find.descendant(
      of: find.byType(AppTooltip),
      matching: find.text(name),
      skipOffstage: false,
    );
    final texts = find.text(name).evaluate().length;
    await rest(tile(name));
    expect(find.text(name), findsNWidgets(texts + 1));
    // A whole one needs no help.
    expect(shown('Chat 1'), findsOneWidget);
    await rest(tile('Chat 1'));
    expect(find.text(name), findsNWidgets(texts));
    expect(find.text('Chat 1'), findsOneWidget);
    await mouse.removePointer();
  });

  testApp('hold over a lock', (tester) async {
    final app = await open(tester);
    await tabTo(app, 'c3');
    await press(app, AppAction.pinChat);
    await tabTo(app, 'c1');
    await press(app, AppAction.pinChat);
    await app.lock();
    // The next one finds what the last one has stored.
    final FakeAccount(:chats, :pins) = app.account;
    app.account = FakeAccount(chats: chats);
    expect(app.account.pins, pins);
    await app.unlock();
    expect(seen(tester), ['c3', 'c1']);
  });

  testApp('names with twice the size on the smallest phone', (tester) async {
    final app = await open(
      tester,
      size: const Size(360, 640),
      textScale: 2,
      pins: ['c0', 'c1', 'c2'],
    );
    final style = tester.getSize(tile('Chat 0'));
    expect(style.width, greaterThan(150), reason: 'two beside each other');
    app.account.chats = [
      for (final c in app.account.chats)
        chat(
          c.id,
          name: 'A name that never ends and goes on and on',
          contactId: '@somebody.with.a.long.name${c.id}:some.example.org',
          unread: 1200,
          notices: ChatNotices.none,
          last: c.lastMessage,
        ),
    ];
    await app.settle();
    expect(tester.takeException(), isNull);
    expect(find.byType(AppPinnedTile), findsNWidgets(3));
  }, platform: TargetPlatform.android);

  test('one word for messages and another for chats, in both languages', () {
    for (final (texts, word) in [
      (AppLocalizationsEn(), RegExp('pin', caseSensitive: false)),
      (AppLocalizationsDe(), RegExp('heft|lös', caseSensitive: false)),
    ]) {
      for (final text in [
        texts.menuPin,
        texts.menuUnpin,
        texts.actionPinMessage,
        texts.actionOpenPins,
      ]) {
        expect(text, matches(word));
      }
      for (final text in [
        texts.pinnedChats,
        texts.actionPinChat,
        texts.actionPinnedChatForward,
        texts.actionPinnedChatBack,
        texts.menuPinChat,
        texts.menuUnpinChat,
        texts.swipePinChat,
        texts.swipeUnpinChat,
        texts.toastPinned,
        texts.toastUnpinned,
        texts.toastPinsFull(9),
      ]) {
        expect(text, isNot(matches(word)));
      }
    }
  });
}
