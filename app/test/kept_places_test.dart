// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:math';

import 'package:app/src/chats/chat_actions.dart';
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
import 'support/fake_mail.dart';

/// Chats and mail together at the top and at the end of the list.
void main() {
  ProviderContainer content(AppTester app) => (app.phase as Unlocked).content;
  ChatActions actions(AppTester app) =>
      content(app).read(chatToastProvider.notifier);
  // The names of mails stand between signs that keep their direction apart.
  Finder named(String name) => find.byWidgetPredicate(
    (widget) =>
        widget is Text &&
        widget.data?.replaceAll(RegExp('[\u2066-\u2069]'), '') == name,
  );
  Finder tile(String name) =>
      find.ancestor(of: named(name), matching: find.byType(AppPinnedTile));
  Finder row(String name) => find.ancestor(
    of: named(name),
    matching: find.byType(AppConversationTile),
  );
  String mail(int i) => 'mail:one:$i';

  FakeMailTalk talk(int i, {int? top, int? end}) =>
      FakeMailTalk(
          mail(i),
          'p$i@example.net',
          name: 'Mail $i',
          mails: [
            FakeMailItem(
              'letter $i',
              time: DateTime(2026, 12, 1).subtract(Duration(days: i)),
            ),
          ],
        )
        ..pinOrder = top
        ..endOrder = end;

  Future<AppTester> open(
    WidgetTester tester, {
    int chats = 5,
    int mails = 3,
    Map<int, int> top = const {},
    Map<int, int> end = const {},
    Map<int, int> mailTop = const {},
    Map<int, int> mailEnd = const {},
    Set<int> quiet = const {},
    Size size = desktop,
    Locale locale = const Locale('en'),
    void Function(FakeMailDesk desk)? prepare,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        for (var i = 0; i < chats; i++)
          chat(
            'c$i',
            name: 'Chat $i',
            pinOrder: top[i],
            endOrder: end[i],
            isQuiet: quiet.contains(i),
            last: message('text $i'),
          ),
      ],
      messages: {
        for (var i = 0; i < chats; i++) 'c$i': [message('text $i')],
      },
    );
    final desk = FakeMailDesk(
      talks: [
        for (var i = 0; i < mails; i++)
          talk(i, top: mailTop[i], end: mailEnd[i]),
      ],
    );
    prepare?.call(desk);
    app.mail = desk;
    await app.start(size: size, locale: locale);
    await app.unlock();
    await app.settle();
    return app;
  }

  List<String> at(AppTester app, KeptPlace place) => [
    for (final row in content(app).read(keptRowsProvider(place))) row.id,
  ];
  List<String> top(AppTester app) => at(app, KeptPlace.top);
  List<String> end(AppTester app) => at(app, KeptPlace.end);

  ScrollPosition scroll(WidgetTester tester) => tester
      .widget<CustomScrollView>(
        find.descendant(
          of: find.byType(ChatList),
          matching: find.byWidgetPredicate((w) => w is CustomScrollView),
        ),
      )
      .controller!
      .position;

  Future<void> choose(AppTester app, Finder on, String entry) async {
    await app.tester.tap(on, buttons: kSecondaryButton);
    await app.settle();
    await app.tap(find.text(entry));
  }

  testApp('a late answer does not take the way back of what came after it', (
    tester,
  ) async {
    late FakeMailDesk desk;
    final app = await open(
      tester,
      prepare: (it) => desk = it..keeping = Completer(),
    );
    await choose(app, row('Mail 1'), 'Keep at the top');
    expect(top(app), [mail(1)]);
    expect(find.text('Stays at the top'), findsNothing);
    await choose(app, row('Mail 2'), 'Move to trash');
    expect(find.text('1 mail moved to the trash'), findsOneWidget);
    desk.keeping!.complete();
    await app.settle();
    expect(find.text('Stays at the top'), findsNothing);
    await app.tap(find.text('Undo'));
    expect(row('Mail 2'), findsOneWidget);
    // What is said late about the one before does not silence the next.
    final before = desk.keeping = Completer();
    await choose(app, row('Mail 2'), 'Keep at the top');
    final next = desk.keeping = Completer();
    await choose(app, tile('Mail 1'), 'Remove from the top');
    before.complete();
    await app.settle();
    expect(find.text('Stays at the top'), findsOneWidget);
    next.complete();
    await app.settle();
    expect(find.text('No longer at the top'), findsOneWidget);
  });

  testApp('at the top the newest comes first, whether chat or mail', (
    tester,
  ) async {
    final app = await open(tester, top: {0: 0, 1: 1 << 20}, mailTop: {2: 5});
    expect(top(app), ['c1', 'c0', mail(2)]);
    app.mail!.stored[2].mails = [
      FakeMailItem(
        'just now',
        time: DateTime.now().add(const Duration(minutes: 1)),
      ),
      ...app.mail!.stored[2].mails,
    ];
    app.mail!.tell();
    await app.settle();
    expect(top(app), [mail(2), 'c1', 'c0']);
  });

  testApp('mail stands at the end between the chats, in one order', (
    tester,
  ) async {
    final app = await open(tester, end: {0: 0, 1: 1 << 20});
    await choose(app, row('Mail 1'), 'Keep at the end');
    expect(end(app), ['c0', 'c1', mail(1)]);
    expect(find.text('Stays at the end'), findsOneWidget);
    expect(row('Mail 1'), findsNothing, reason: 'nobody is there twice');
    await choose(app, tile('Mail 1'), 'Move forward');
    expect(end(app), ['c0', mail(1), 'c1']);
    expect(find.text('Place 2 of 3'), findsOneWidget);
    // A chat finds its place beside a mail as well.
    await choose(app, tile('Chat 0'), 'Move back');
    expect(end(app), [mail(1), 'c0', 'c1']);
    await app.tap(find.text('Undo'));
    expect(end(app), ['c0', mail(1), 'c1']);
    await choose(app, tile('Mail 1'), 'Remove from the end');
    expect(end(app), ['c0', 'c1']);
    expect(row('Mail 1'), findsOneWidget);
    await app.tap(find.text('Undo'));
    expect(end(app), ['c0', mail(1), 'c1']);
    // The account of the chats never hears of a mail.
    expect(app.account.calls.where((call) => call.contains('mail')), isEmpty);
  });

  testApp('any moves of chats and mail end in the wanted order', (
    tester,
  ) async {
    final app = await open(tester, chats: 6, mails: 6);
    final random = Random(8);
    final ids = [
      for (var i = 0; i < 6; i++) ...['c$i', mail(i)],
    ];
    final newestFirst = [
      for (var i = 5; i >= 0; i--) 'c$i',
      for (var i = 0; i < 6; i++) mail(i),
    ];
    final wanted = {for (final place in KeptPlace.values) place: <String>[]};
    for (var step = 0; step < 400; step++) {
      final id = ids[random.nextInt(ids.length)];
      final now = KeptPlace.values
          .where((place) => wanted[place]!.contains(id))
          .firstOrNull;
      switch (random.nextInt(5)) {
        case 0:
          await actions(app).setKept(id, null);
          wanted[now]?.remove(id);
        case 1 when now != null:
          // Another device moves a chat, and knows nothing of the mails.
          if (MailTalk.isIdOf(id)) continue;
          final order = app.account.orderAt(now);
          await app.account.keep(now, order.place(id, after: null));
          await tester.pump();
          final after = at(app, now);
          expect(
            [...after]..remove(id),
            [...wanted[now]!]..remove(id),
            reason: 'all others stay',
          );
          wanted[now] = [...after];
        case 2 || 3 when now == KeptPlace.end:
          final others = [...wanted[KeptPlace.end]!]..remove(id);
          final to = random.nextInt(others.length + 1);
          await actions(app)
              .placePin(id, after: to == 0 ? null : others[to - 1]);
          wanted[KeptPlace.end] = others..insert(to, id);
        default:
          final place = KeptPlace.values[random.nextInt(2)];
          if (place == now || wanted[place]!.length >= mostPins) continue;
          await actions(app).setKept(id, place);
          wanted[now]?.remove(id);
          wanted[place]!.add(id);
      }
      // At the top the newest: later chats, then earlier mails.
      wanted[KeptPlace.top]!.sort(
        (a, b) => newestFirst.indexOf(a) - newestFirst.indexOf(b),
      );
      await tester.pump();
      for (final place in KeptPlace.values) {
        expect(at(app, place), wanted[place], reason: 'step $step');
      }
    }
    await app.settle();
    expect(app.account.calls.where((call) => call.contains('mail')), isEmpty);
    expect(tester.takeException(), isNull);
  });

  testApp('the row at the end comes after everything else, in one line', (
    tester,
  ) async {
    final app = await open(
      tester,
      chats: 9,
      end: {for (var i = 0; i < 6; i++) i: i},
      mailEnd: {0: 2},
      quiet: {0, 8},
    );
    expect(end(app), ['c0', 'c1', 'c2', mail(0), 'c3', 'c4', 'c5']);
    final tiles = tester.widgetList(find.byType(AppPinnedTile));
    expect(tiles, hasLength(7));
    expect({
      for (final one in tiles) tester.getTopLeft(find.byWidget(one)).dy,
    }, hasLength(1));
    // Held at the end wins over quiet.
    expect(tile('Chat 0'), findsOneWidget);
    expect(find.text('Quiet chats'), findsOneWidget);
    final line = tester.getTopLeft(tile('Chat 0')).dy;
    for (final other in [row('Mail 2'), find.text('Quiet chats')]) {
      expect(tester.getTopLeft(other).dy, lessThan(line));
    }
    // The keys to the next chat go the same way.
    final open_ = content(app).read(openChatProvider.notifier);
    final way = <String?>[];
    for (var i = 0; i < 11; i++) {
      open_.move(1);
      way.add(content(app).read(openChatProvider));
    }
    expect(way.sublist(way.length - 7), end(app));
  });

  testApp('top and end exclude each other, and undo knows the place', (
    tester,
  ) async {
    final app = await open(
      tester,
      top: {0: 0, 1: 1 << 20},
      mailTop: {0: 1 << 19},
      end: {2: 0},
    );
    for (final (name, id) in [('Chat 0', 'c0'), ('Mail 0', mail(0))]) {
      await choose(app, tile(name), 'Keep at the end');
      expect(end(app), ['c2', id]);
      expect(top(app), isNot(contains(id)));
      expect(find.text('Stays at the end'), findsOneWidget);
      await app.tap(find.text('Undo'));
      expect(top(app), ['c1', 'c0', mail(0)]);
      expect(end(app), ['c2']);
    }
    await choose(app, tile('Chat 2'), 'Remove from the end');
    expect(end(app), isEmpty);
    expect(find.text('No longer at the end'), findsOneWidget);
    await app.tap(find.text('Undo'));
    expect(end(app), ['c2']);
    // Quiet is a third place.
    await actions(app)
        .toggleQuiet(app.account.chats.firstWhere((chat) => chat.id == 'c2'));
    await app.settle();
    expect(end(app), isEmpty);
    expect(find.text('Quiet chats'), findsOneWidget);
    await app.tap(find.text('Undo'));
    expect(end(app), ['c2']);
    expect(find.text('Quiet chats'), findsNothing);
  });

  testApp('nine in all, whether chats or mail', (tester) async {
    final app = await open(
      tester,
      chats: 8,
      mails: 4,
      top: {for (var i = 0; i < 6; i++) i: i},
      mailTop: {0: 10, 1: 11, 2: 12},
      end: {6: 0},
    );
    await actions(app).setKept(mail(3), KeptPlace.top);
    await app.settle();
    expect(top(app), hasLength(9));
    expect(find.textContaining('Up to 9 chats'), findsOneWidget);
    await actions(app).setKept(mail(3), KeptPlace.end);
    await app.settle();
    expect(end(app), ['c6', mail(3)]);
  });

  testApp('if it cannot be kept, it is said', (tester) async {
    final app = await open(tester, top: {0: 0});
    await app.mail!.letGo(mail(1));
    final gone = actions(app).setKept('mail:one:99', KeptPlace.top);
    await gone;
    await app.settle();
    expect(top(app), ['c0']);
    expect(find.byType(AppToast), findsOneWidget);
  });

  testApp('conversations that were joined stand there once', (tester) async {
    final app = await open(tester, mailTop: {0: 0, 1: 5}, top: {0: 3});
    final desk = app.mail!;
    expect(top(app), ['c0', mail(0), mail(1)]);
    // The second one goes on in the first.
    desk.stored[0].mails = [...desk.stored[0].mails, ...desk.stored[1].mails];
    desk.stored.removeAt(1);
    desk.tell();
    await app.settle();
    expect(top(app), ['c0', mail(0)]);
    expect(tile('Mail 0'), findsOneWidget);
    expect(row('Mail 0'), findsNothing);
  });

  testApp('a device without mail has only chats there', (tester) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    app.account = FakeAccount(
      chats: [
        chat('a', name: 'A', endOrder: 0),
        chat('b', name: 'B'),
      ],
    );
    await app.start();
    await app.unlock();
    await actions(app).setKept('b', KeptPlace.end);
    await app.settle();
    expect(end(app), ['a', 'b']);
  });

  group('older mail', () {
    void hasMore(FakeMailDesk desk) => desk
      ..hasMoreTalks = true
      ..older = [talk(7), talk(8)];

    testApp('loads by itself while nothing is kept at the end', (tester) async {
      final app = await open(tester, prepare: hasMore);
      expect(app.mail!.said, contains('more talks'));
      expect(row('Mail 8'), findsOneWidget);
    });

    testApp('waits for a press otherwise, and comes before the row', (
      tester,
    ) async {
      final app = await open(tester, end: {0: 0}, prepare: hasMore);
      final said = app.mail!.said;
      expect(said, isNot(contains('more talks')));
      final more = find.text('Show older mails');
      expect(
        tester.getTopLeft(more).dy,
        lessThan(tester.getTopLeft(tile('Chat 0')).dy),
      );
      final before = tester.getTopLeft(row('Mail 2')).dy;
      await app.tap(more);
      expect(said, contains('more talks'));
      expect(more, findsNothing);
      expect(tester.getTopLeft(row('Mail 2')).dy, before);
      expect(
        tester.getTopLeft(row('Mail 8')).dy,
        lessThan(tester.getTopLeft(tile('Chat 0')).dy),
      );
    });
  });

  group('by keys', () {
    Future<void> press(AppTester app, LogicalKeyboardKey key) async {
      const held = [LogicalKeyboardKey.altLeft, LogicalKeyboardKey.shiftLeft];
      for (final one in held) {
        await app.tester.sendKeyDownEvent(one);
      }
      await app.tester.sendKeyEvent(key);
      for (final one in held) {
        await app.tester.sendKeyUpEvent(one);
      }
      await app.settle();
    }

    testApp('a chat and a mail go to the end, and the keyboard with them', (
      tester,
    ) async {
      final app = await open(
        tester,
        chats: 40,
        end: {for (var i = 0; i < 6; i++) i: i << 20},
      );
      for (final (name, id) in [('Chat 9', 'c9'), ('Mail 0', mail(0))]) {
        await tester.scrollUntilVisible(
          row(name),
          200,
          scrollable: find
              .descendant(
                of: find.byType(ChatList),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        Focus.of(tester.element(named(name))).requestFocus();
        await app.settle();
        String? focused() => content(app).read(focusedChatProvider);
        expect(focused(), id);
        await press(app, LogicalKeyboardKey.keyE);
        expect(end(app).last, id);
        expect(focused(), id);
        final list = tester.getRect(find.byType(ChatList));
        final at_ = tester.getRect(tile(name)).deflate(1);
        expect(list.contains(at_.topLeft), isTrue, reason: '$at_ in $list');
        expect(list.contains(at_.bottomRight), isTrue, reason: '$at_ in $list');
        await press(app, LogicalKeyboardKey.arrowUp);
        expect(end(app).indexOf(id), end(app).length - 2);
        expect(focused(), id);
        await press(app, LogicalKeyboardKey.keyE);
        expect(end(app), isNot(contains(id)));
        expect(focused(), id, reason: 'it is a row again');
      }
    });
  });

  testApp('the mouse drags along the row', (tester) async {
    final app = await open(tester, end: {0: 0, 1: 5}, mailEnd: {0: 9});
    final from = tester.getCenter(tile('Chat 0'));
    final mouse = await tester.startGesture(
      from,
      kind: PointerDeviceKind.mouse,
    );
    final to = tester.getCenter(tile('Chat 1')) + const Offset(10, 0);
    for (var i = 1; i <= 10; i++) {
      await mouse.moveTo(Offset.lerp(from, to, i / 10)!);
      await tester.pump(const Duration(milliseconds: 16));
    }
    await mouse.up();
    await app.settle();
    expect(end(app), ['c1', 'c0', mail(0)]);
  });

  testApp('a screen reader hears the row and can move in it, in German', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = await open(
      tester,
      end: {0: 0},
      mailEnd: {0: 5},
      locale: const Locale('de'),
    );
    expect(
      find.bySemanticsLabel('Am Ende gehaltene Unterhaltungen'),
      findsOneWidget,
    );
    final data = tester.getSemantics(tile('Mail 0')).getSemanticsData();
    expect(data.label, matches('^.?Mail 0.?, '));
    expect(data.label, contains('letter 0'));
    final labels = {
      for (final id in data.customSemanticsActionIds!)
        ?CustomSemanticsAction.getAction(id)!.label,
    };
    expect(
      labels,
      containsAll(['Nicht mehr am Ende halten', 'Oben halten', 'Nach vorn']),
    );
    await choose(app, tile('Chat 0'), 'Nicht mehr am Ende halten');
    expect(find.text('Nicht mehr am Ende'), findsOneWidget);
    await choose(app, row('Chat 0'), 'Am Ende halten');
    expect(find.text('Bleibt am Ende'), findsOneWidget);
    expect(end(app), [mail(0), 'c0']);
    semantics.dispose();
  });

  testApp('the list scrolls to the row and no further', (tester) async {
    final app = await open(tester, chats: 40, end: {0: 0});
    expect(tile('Chat 0'), findsNothing);
    scroll(tester).jumpTo(scroll(tester).maxScrollExtent);
    await app.settle();
    expect(tile('Chat 0'), findsOneWidget);
  });
}
