// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math' as math;

import 'package:app/src/brand.g.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/chat_list.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/home/list_lights.dart';
import 'package:app/src/shared/action_button.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart'
    show RenderBackdropFilter, debugOnProfilePaint;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_test.dart' show testApp;
import 'support/app_tester.dart';
import 'support/fake_account.dart';

/// What floats above the list and above a chat, and the lights below the list.
void main() {
  const phoneEdges = EdgeInsets.only(top: 59, bottom: 34);

  Future<AppTester> open(
    WidgetTester tester, {
    Size size = phone,
    double textScale = 1,
    EdgeInsets safe = EdgeInsets.zero,
    bool isGroup = false,
    bool movesLights = false,
    bool? hasLights,
    AccountState state = AccountState.online,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        for (var i = 0; i < 30; i++)
          chat(
            'c$i',
            name: 'Chat $i',
            people: isGroup ? ['Mira', 'Ben'] : const ['Mira'],
            last: message('text $i'),
          ),
      ],
      messages: {
        for (var i = 0; i < 30; i++)
          'c$i': [for (var j = 0; j < 30; j++) message('text $j of $i')],
      },
    );
    app.account.state = state;
    app.power.value = !movesLights;
    await app.start(size: size, textScale: textScale, safe: safe);
    await app.unlock();
    if (hasLights ?? movesLights) {
      (app.phase as Unlocked).content
          .read(listLightsProvider.notifier)
          .set(isOn: true);
      await tester.pump();
    }
    return app;
  }

  Finder inList(Type type) =>
      find.descendant(of: find.byType(ChatList), matching: find.byType(type));
  Finder inChat(Type type) => find.descendant(
    of: find.byType(ConversationView),
    matching: find.byType(type),
  );
  Finder button(AppAction action) =>
      find.byWidgetPredicate((w) => w is ActionButton && w.action == action);
  Finder row(String name) => find.widgetWithText(AppConversationTile, name);

  for (final scale in [1.0, 1.3, 1.6, 2.0]) {
    testApp('one height on a phone, text at $scale', (tester) async {
      final app = await open(
        tester,
        size: const Size(360, 780),
        textScale: scale,
        safe: phoneEdges,
        isGroup: true,
      );
      expect(tester.takeException(), isNull);
      final head = {
        for (final action in [
          AppAction.lock,
          AppAction.newConversation,
          AppAction.openAccount,
        ])
          tester.getSize(button(action)),
      };
      expect(head, hasLength(1));
      final list = head.single;
      expect(list.width, list.height);
      expect(list.height, greaterThanOrEqualTo(44));

      await app.tap(find.text('Chat 0'));
      final back = tester.getRect(
        find.ancestor(of: inChat(BackCorner), matching: find.byType(AppGlass)),
      );
      final title = tester.getRect(inChat(AppTitlePill));
      expect(back.height, title.height);
      expect(back.width, back.height);
      expect(back.top, title.top);
      // Above the list it is the same, until it would leave the name no room.
      expect(list.height, math.min(back.height, 64));
      // The layer reaches below both.
      final edge = tester.widget<AppTopEdge>(inChat(AppTopEdge));
      expect(edge.covered, greaterThanOrEqualTo(title.bottom));
      // Own bubbles are stronger than anything in the list.
      expect(edge.isOverBubbles, isTrue);
      expect(edge.covered, lessThan(title.bottom + 2));
      // The search in the chat takes the place of the title.
      await app.run(AppAction.searchChat);
      expect(tester.getSize(inChat(AppFindBar)).height, title.height);
      expect(tester.takeException(), isNull);
    }, platform: TargetPlatform.iOS);
  }

  for (final scale in [1.0, 1.3, 1.6, 2.0]) {
    testApp('the layer ends below everything in a window, text at $scale', (
      tester,
    ) async {
      final app = await open(tester, size: desktop, textScale: scale);
      final search = tester.getRect(inList(AppSearchField));
      final pane = tester.getRect(find.byType(ChatList));
      final edge = tester.widget<AppTopEdge>(inList(AppTopEdge));
      expect(pane.top + edge.covered, greaterThanOrEqualTo(search.bottom));
      expect(tester.getRect(row('Chat 0')).top, greaterThan(search.bottom));
      await app.tap(find.text('Chat 0'));
      final title = tester.getRect(inChat(AppTitlePill));
      expect(
        tester.widget<AppTopEdge>(inChat(AppTopEdge)).covered,
        inInclusiveRange(title.bottom - 0.01, title.bottom + 2),
      );
      expect(tester.takeException(), isNull);
    });
  }

  testApp('the list goes on behind the head and the search', (tester) async {
    final app = await open(tester, safe: phoneEdges);
    final edge = tester.widget<AppTopEdge>(inList(AppTopEdge));
    final head = tester.getRect(button(AppAction.lock));
    expect(edge.covered, greaterThanOrEqualTo(head.bottom));
    // At rest nothing lies on the first row.
    final first = tester.getRect(
      find.descendant(of: row('Chat 0'), matching: find.text('Chat 0')),
    );
    expect(first.top, greaterThan(edge.covered + AppTopEdge.reach - 1));
    // Nothing fades below, and there is something behind the search.
    expect(inList(AppScrollEdge), findsNothing);
    final search = tester.getRect(inList(AppSearchField));
    final all = [
      for (final e in inList(AppConversationTile).evaluate())
        tester.getRect(find.byWidget(e.widget)),
    ];
    expect(all.any((r) => r.overlaps(search)), isTrue);
    expect(all.any((r) => r.bottom > search.bottom), isTrue);

    // The last one comes out above it.
    final position = tester
        .state<ScrollableState>(inList(Scrollable).first)
        .position;
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    position.jumpTo(position.maxScrollExtent);
    await tester.pump();
    expect(tester.getRect(row('Chat 29')).bottom, lessThan(search.top));

    // What is behind the head takes no touch.
    position.jumpTo(300);
    await tester.pump();
    final hidden = inList(AppConversationTile)
        .evaluate()
        .map((e) => tester.getRect(find.byWidget(e.widget)))
        .firstWhere((r) => r.center.dy < head.bottom && r.center.dy > 0);
    await tester.tapAt(Offset(170, hidden.center.dy));
    await app.settle();
    expect(find.byType(ConversationView), findsNothing);
  }, platform: TargetPlatform.iOS);

  testApp('the head has the fox, lock, new chat and the account', (
    tester,
  ) async {
    await open(tester);
    double left(Finder finder) => tester.getRect(finder).left;
    final places = [
      left(find.byType(AppCurledFox)),
      left(find.text(Brand.shortName)),
      left(button(AppAction.lock)),
      left(button(AppAction.newConversation)),
      left(button(AppAction.openAccount)),
    ];
    expect(places, [...places]..sort());
    expect(button(AppAction.toggleBrightness), findsNothing);
  }, platform: TargetPlatform.iOS);

  testApp('the fox makes the head no higher and stays while the list moves', (
    tester,
  ) async {
    await open(tester);
    final fox = find.byType(AppCurledFox);
    final lock = tester.getRect(button(AppAction.lock));
    expect(tester.getRect(fox).height, lessThanOrEqualTo(lock.height));
    expect(tester.getCenter(fox).dy, lock.center.dy);
    final sign = tester.renderObject(
      find.descendant(of: fox, matching: find.byType(CustomPaint)),
    );
    var paints = 0, others = 0;
    debugOnProfilePaint = (object) => object == sign ? paints++ : others++;
    await tester.drag(inList(Scrollable).first, const Offset(0, -300));
    await tester.pump(const Duration(milliseconds: 50));
    expect(others, greaterThan(0));
    expect(paints, 0);
    // It would have been noticed.
    sign.markNeedsPaint();
    await tester.pump();
    debugOnProfilePaint = null;
    expect(paints, 1);
  }, platform: TargetPlatform.iOS);

  for (final (width, scale, isThere) in [
    (360.0, 1.0, true),
    (360.0, 2.0, false),
    (300.0, 1.0, false),
  ]) {
    testApp('at $width points and text at $scale the fox '
        '${isThere ? 'stands there' : 'gives way to the name'}', (
      tester,
    ) async {
      await open(tester, size: Size(width, 780), textScale: scale);
      expect(
        find.byType(AppCurledFox),
        isThere ? findsOneWidget : findsNothing,
      );
      expect(find.text(Brand.shortName), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, platform: TargetPlatform.iOS);
  }

  testApp('what stands on the lights has the colours made for them', (
    tester,
  ) async {
    final app = await open(tester, hasLights: true);
    AppColors colors(Finder at) => AppTheme.of(tester.element(at)).colors;
    expect(colors(row('Chat 0')), same(AppColors.lightOver));
    expect(colors(inList(AppSearchField)), same(AppColors.lightOver));
    await app.tap(find.text('Chat 0'));
    // There are no lights here.
    expect(colors(inChat(AppTitlePill)), same(AppColors.light));
  }, platform: TargetPlatform.iOS);

  testApp('the ground is plain until somebody wants the lights', (
    tester,
  ) async {
    final app = await open(tester);
    AppColors colors() => AppTheme.of(tester.element(row('Chat 0'))).colors;
    expect(find.byType(AppNorthernLights), findsNothing);
    expect(colors(), same(AppColors.light));
    await app.run(AppAction.openAccount);
    final wish = find.text('Northern lights behind the chats');
    await tester.ensureVisible(wish);
    await tester.pumpAndSettle();
    await app.tap(wish);
    expect(find.byType(AppNorthernLights, skipOffstage: false), findsOneWidget);
    await app.tap(wish);
    expect(find.byType(AppNorthernLights, skipOffstage: false), findsNothing);
  }, platform: TargetPlatform.iOS);

  testApp('the user chooses the ground of their own bubbles', (tester) async {
    final app = await open(tester);
    AppOwnBubbles now() =>
        AppTheme.of(tester.element(find.byType(ChatList, skipOffstage: false)))
            .ownBubbles;
    expect(now(), AppOwnBubbles.lights);
    await app.run(AppAction.openAccount);
    final line = find.text('Your bubbles');
    await tester.ensureVisible(line);
    await tester.pumpAndSettle();
    await app.tap(line);
    await app.tap(find.text('Indigo').last);
    expect(now(), AppOwnBubbles.indigo);
    final sample = find.text('See you at the hut');
    expect(AppTheme.of(tester.element(sample)).ownGrounds, [
      AppOwnColors.indigo,
    ]);
    final content = (app.phase as Unlocked).content;
    expect(content.read(localStoreProvider)['own_bubbles'], 'indigo');
  }, platform: TargetPlatform.iOS);

  testApp('light and dark still have a key', (tester) async {
    await open(tester, size: desktop);
    bool isDark() => AppTheme.of(tester.element(find.byType(ChatList))).isDark;
    expect(isDark(), isFalse);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyD);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
    await tester.pump(const Duration(milliseconds: 500));
    expect(isDark(), isTrue);
  });

  testApp('the lights move only while the list can be seen', (tester) async {
    final app = await open(tester, movesLights: true);
    bool moves() => tester
        .state<AppNorthernLightsState>(
          find.byType(AppNorthernLights, skipOffstage: false),
        )
        .isMoving;
    expect(moves(), isTrue);
    await app.tap(find.text('Chat 0'));
    expect(moves(), isFalse);
    expect(inChat(AppNorthernLights), findsNothing);
    await app.tap(find.byType(BackCorner));
    expect(moves(), isTrue);
    app.power.value = true;
    await tester.pump();
    expect(moves(), isFalse);
    app.power.value = false;
    await tester.pump();
    expect(moves(), isTrue);
    await tester.pump(AppDurations.rest * 1.2);
    expect(moves(), isFalse);
  }, platform: TargetPlatform.iOS);

  for (final (size, platform) in [
    (phone, TargetPlatform.iOS),
    (desktop, TargetPlatform.linux),
  ]) {
    testApp('the head is read aloud before the chats', (tester) async {
      await open(tester, size: size);
      final order = tester.semantics
          .simulatedAccessibilityTraversal()
          .map((node) => '${node.label}${node.tooltip}'.split(',').first)
          .toList();
      final places = [
        for (final word in [
          Brand.shortName,
          'Lock',
          'New chat',
          'Account',
          // Near the thumb on a phone, so also at the end there.
          if (platform == TargetPlatform.linux) 'Search',
          'Chats',
        ])
          order.indexWhere((said) => said.startsWith(word)),
      ];
      expect(places, isNot(contains(-1)), reason: '$order');
      expect(places, [...places]..sort(), reason: '$order');
    }, platform: platform);

    testApp('a chat that gets the keyboard is clear of the layer', (
      tester,
    ) async {
      await open(tester, size: size);
      final position = tester
          .state<ScrollableState>(inList(Scrollable).first)
          .position;
      position.jumpTo(700);
      await tester.pump();
      final least =
          tester.getTopLeft(find.byType(ChatList)).dy +
          tester.widget<AppTopEdge>(inList(AppTopEdge)).covered +
          AppTopEdge.clear;
      // From a row in the middle up to the first one.
      Focus.of(
        tester.element(
          find
              .descendant(of: row('Chat 12'), matching: find.text('Chat 12'))
              .first,
        ),
      ).requestFocus();
      await tester.pumpAndSettle();
      for (var i = 11; i >= 0; i--) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await tester.pumpAndSettle();
        final focused = FocusManager.instance.primaryFocus!;
        expect(
          focused.context!
              .findAncestorWidgetOfExactType<AppConversationTile>()
              ?.name,
          'Chat $i',
        );
        expect(focused.rect.top, greaterThanOrEqualTo(least - 0.5));
      }
      // And from there into the head.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      final head = FocusManager.instance.primaryFocus!.rect;
      expect(head.bottom, lessThan(least));
    }, platform: platform);

    testApp('a note stands clear of the head', (tester) async {
      await open(tester, size: size, state: AccountState.offline);
      final note = tester.getRect(find.textContaining('Offline'));
      final above = tester.getRect(
        platform == TargetPlatform.iOS
            ? button(AppAction.lock)
            : inList(AppSearchField),
      );
      expect(note.top - above.bottom, greaterThanOrEqualTo(8));
    }, platform: platform);

    testApp('the lights stand still below a dialog', (tester) async {
      final app = await open(tester, size: size, movesLights: true);
      bool moves() => tester
          .state<AppNorthernLightsState>(
            find.byType(AppNorthernLights, skipOffstage: false),
          )
          .isMoving;
      expect(moves(), isTrue);
      await app.run(AppAction.openAccount);
      expect(moves(), isFalse);
      await tester.tapAt(const Offset(5, 5));
      await app.settle();
      await app.settle();
      expect(moves(), isTrue);
    }, platform: platform);
  }

  testApp('a chat comes out from below a note that fills half the screen', (
    tester,
  ) async {
    await open(
      tester,
      // The letters of a test are as wide as high.
      size: const Size(320, 900),
      textScale: 2,
      state: AccountState.passwordNeeded,
    );
    final covered = tester.widget<AppTopEdge>(inList(AppTopEdge)).covered;
    expect(covered, greaterThan(900 / 2));
    final position = tester
        .state<ScrollableState>(inList(Scrollable).first)
        .position;
    position.jumpTo(700);
    await tester.pump();
    final hidden = inList(AppConversationTile)
        .evaluate()
        .firstWhere((e) => tester.getRect(find.byWidget(e.widget)).top > 0);
    hidden.renderObject!.showOnScreen();
    await tester.pumpAndSettle();
    expect(
      tester.getRect(find.byWidget(hidden.widget)).top,
      greaterThanOrEqualTo(covered - 0.5),
    );
  }, platform: TargetPlatform.iOS);

  testApp('news that come while the lights rest do not wake them', (
    tester,
  ) async {
    final app = await open(tester, movesLights: true);
    await tester.pump(AppDurations.rest * 1.2);
    for (var i = 0; i < 5; i++) {
      app.account.chats = [
        for (final old in app.account.chats)
          old.id == 'c7'
              ? chat('c7', name: 'Chat 7', last: message('news $i'))
              : old,
      ];
      await tester.binding.delayed(const Duration(seconds: 1));
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pump();
      await tester.binding.delayed(const Duration(milliseconds: 900));
      expect(tester.binding.hasScheduledFrame, isFalse);
    }
  }, platform: TargetPlatform.iOS);

  testApp('two blurs are enough, and they share one look behind them', (
    tester,
  ) async {
    final app = await open(tester);
    void check(Type place) {
      final blurs = tester
          .renderObjectList<RenderBackdropFilter>(
            find.descendant(
              of: find.byType(place),
              matching: find.byType(BackdropFilter),
            ),
          )
          .toList();
      // The layer at the top and the field at the bottom.
      expect(blurs, hasLength(2));
      expect(blurs.map((blur) => blur.backdropKey).toSet(), hasLength(1));
      expect(blurs.first.backdropKey, isNotNull);
    }

    check(ChatList);
    await app.tap(find.text('Chat 0'));
    check(ConversationView);
  }, platform: TargetPlatform.iOS);

  testApp('from right to left the head and the title are mirrored', (
    tester,
  ) async {
    final app = await open(tester, textScale: 1.6);
    Future<void> show(Widget child) => app.showMirrored(
      UncontrolledProviderScope(
        container: (app.phase as Unlocked).content,
        child: ActionScope(
          registry: ActionRegistry(),
          keymap: Keymap.defaults,
          child: child,
        ),
      ),
    );
    final focus = FocusNode();
    addTearDown(focus.dispose);
    await show(ChatList(searchFocus: focus));
    expect(tester.takeException(), isNull);
    final places = [
      for (final finder in [
        find.text(Brand.shortName),
        button(AppAction.lock),
        button(AppAction.newConversation),
        button(AppAction.openAccount),
      ])
        -tester.getRect(finder).right,
    ];
    expect(places, [...places]..sort());

    await show(const ConversationView(chatId: 'c0'));
    expect(tester.takeException(), isNull);
    final back = tester.getRect(inChat(BackCorner));
    final title = tester.getRect(inChat(AppTitlePill));
    expect(back.left, greaterThan(title.right));
    expect(back.height, title.height);
  }, platform: TargetPlatform.iOS);

  testApp('what is hidden behind the title of a chat takes no touch', (
    tester,
  ) async {
    final app = await open(tester, safe: phoneEdges);
    await app.tap(find.text('Chat 0'));
    await tester.drag(find.byType(AppTimelineView), const Offset(0, 200));
    await tester.pumpAndSettle();
    final covered = tester.widget<AppTopEdge>(inChat(AppTopEdge)).covered;
    final bubbles = {
      for (final e in inChat(AppBubble).evaluate()) e.renderObject,
    };
    final behind = <Offset>[];
    var seen = 0;
    for (var y = 1.0; y < phone.height; y += 6) {
      for (var x = 5.0; x < phone.width; x += 10) {
        final hit = tester
            .hitTestOnBinding(Offset(x, y))
            .path
            .any((entry) => bubbles.contains(entry.target));
        if (!hit) continue;
        y < covered ? behind.add(Offset(x, y)) : seen++;
      }
    }
    expect(behind, isEmpty);
    expect(seen, greaterThan(0));
  }, platform: TargetPlatform.iOS);

  testApp('the lights reach the edge of a phone on its side', (tester) async {
    await open(tester, size: const Size(700, 393), hasLights: true);
    const side = FakeViewPadding(left: 118, right: 118);
    tester.view
      ..padding = side
      ..viewPadding = side;
    await tester.pump();
    expect(
      tester.getRect(find.byType(AppNorthernLights)),
      tester.getRect(find.byType(ChatList)),
    );
    expect(tester.getRect(row('Chat 0')).left, greaterThanOrEqualTo(59));
    expect(tester.getRect(button(AppAction.lock)).left, greaterThan(59));
  }, platform: TargetPlatform.iOS);
}
