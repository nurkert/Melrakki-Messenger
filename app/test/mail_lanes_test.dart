// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A company that writes from several addresses, as lanes of one conversation.

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/mail/mail_item_view.dart';
import 'package:app/src/mail/mail_talk_view.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';

const _hut = 'mail:one:1';
final _now = DateTime(2026, 1, 8, 12);
const _small = Size(360, 740);

/// 'n' is a mail from `news`, 'o' one from `orders`, and so on. A capital is
/// unread, and the newest is the first.
const _locals = {
  'n': 'news', 'o': 'orders', 'b': 'billing', 's': 'security', //
  'd': 'no-reply', 'p': 'post', 'i': 'info', 'v': 'versand',
};

FakeMailItem _mail(
  String letter,
  int number, {
  Map<String, String> names = const {},
  bool isOwn = false,
  String? lane,
  List<UnsubscribeWay> ways = const [],
}) {
  final local = _locals[letter.toLowerCase()]!;
  return FakeMailItem(
    'Text $number',
    subject: '$local $number',
    lane: lane ?? '$local $number',
    time: _now.add(Duration(minutes: number)),
    isUnread: letter != letter.toLowerCase(),
    isOwn: isOwn,
    from: MailContact('$local@hut.example.org', names[local] ?? 'Hut'),
    answersTo: MailContact('$local@hut.example.org', names[local] ?? 'Hut'),
    ways: ways,
  );
}

List<FakeMailItem> _mails(
  String newestFirst, {
  int from = 0,
  Map<String, String> names = const {},
}) => [
  for (final (i, letter) in newestFirst.split('').indexed)
    _mail(letter, from + newestFirst.length - 1 - i, names: names),
];

FakeMailTalk _talk(
  List<FakeMailItem> mails, {
  List<FakeMailItem> older = const [],
}) => FakeMailTalk(
  _hut,
  'news@hut.example.org',
  name: 'Hut',
  addresses: [for (final local in _locals.values) '$local@hut.example.org'],
  mails: mails,
  older: older,
);

Future<AppTester> _open(
  WidgetTester tester,
  FakeMailTalk talk, {
  Size size = desktop,
  double textScale = 1,
  Locale locale = const Locale('en'),
  Brightness brightness = Brightness.light,
}) async {
  final app = await AppTester.create(tester);
  app.mail = FakeMailDesk(talks: [talk], now: () => _now);
  await app.createVault();
  await app.start(
    size: size,
    textScale: textScale,
    locale: locale,
    brightness: brightness,
  );
  await app.unlock();
  await app.settle();
  (app.phase as Unlocked).content.read(openChatProvider.notifier).open(_hut);
  await app.settle();
  return app;
}

AppLaneTabs _tabs(WidgetTester tester) =>
    tester.widget<AppLaneTabs>(find.byType(AppLaneTabs));
List<String> _names(WidgetTester tester) => [
  for (final tab in _tabs(tester).tabs) tab.name,
];
AppLaneLines? _lines(WidgetTester tester) =>
    tester.widget<AppTimelineView>(find.byType(AppTimelineView)).lanes;
List<String> _shown(WidgetTester tester) =>
    tester.widget<AppTimelineView>(find.byType(AppTimelineView)).ids;

Finder _tab(String address) => find.descendant(
  of: find.byType(AppLaneTabs),
  matching: find.byWidgetPredicate(
    (w) => w is AppPressable && (w.label ?? '').contains(address),
  ),
);

Future<void> _press(AppTester app, String address) async {
  await app.tester.tap(_tab('$address@'));
  await app.settle();
}

Finder get _composer => find.descendant(
  of: find.byType(AppComposer),
  matching: find.byType(EditableText),
);

void main() {
  group('nothing of it is there', () {
    for (final (what, mails) in [
      ('with one address', 'nnnn'),
      ('where another one wrote once', 'nnonn'),
      ('where each wrote once', 'no'),
    ]) {
      testWidgets(what, (tester) async {
        await _open(tester, _talk(_mails(mails)));
        expect(_lines(tester), isNull);
        expect(_tabs(tester).tabs, isEmpty);
        expect(tester.getSize(find.byType(AppLaneTabs)).height, 0);
        // As far to the side as ever.
        final view = tester.getRect(find.byType(AppTimelineView));
        final card = tester.getRect(find.byType(MailItemView).first);
        expect((card.left - view.left, view.right - card.right), (14, 14));
      });
    }

    testWidgets('on a list, where many write', (tester) async {
      await _open(
        tester,
        FakeMailTalk(
          _hut,
          'choir@lists.example.net',
          name: 'Choir',
          kind: ConversationKind.list,
          mails: _mails('nono'),
        ),
      );
      expect(_lines(tester), isNull);
    });
  });

  testWidgets('one mail of another address says from where it is', (
    tester,
  ) async {
    await _open(tester, _talk(_mails('nnonn')));
    expect(find.text('orders@hut.example.org'), findsOneWidget);
    expect(find.text('news@hut.example.org'), findsNothing);
  });

  group('a tab is called', () {
    testWidgets('by what its address is for', (tester) async {
      await _open(tester, _talk(_mails('nnnoossdd')));
      expect(
        _names(tester),
        unorderedEquals(['Newsletter', 'Orders', 'Security', 'Notifications']),
      );
      expect(_names(tester).first, 'Newsletter');
      for (final tab in _tabs(tester).tabs) {
        expect(tab.label, contains('@hut.example.org'));
      }
    });

    testWidgets('in German too', (tester) async {
      await _open(
        tester,
        _talk(_mails('nnnbbvvss')),
        locale: const Locale('de'),
      );
      expect(
        _names(tester),
        unorderedEquals(['Newsletter', 'Rechnungen', 'Versand', 'Sicherheit']),
      );
    });

    testWidgets('by its sender, or else by its address', (tester) async {
      await _open(
        tester,
        _talk(_mails('nnnooppii', names: {'orders': 'Hut Shop'})),
      );
      expect(
        _names(tester),
        unorderedEquals([
          'Newsletter', 'Hut Shop', //
          'post@hut.example.org', 'info@hut.example.org',
        ]),
      );
    });
  });

  testWidgets('a press shows only that lane, and again all', (tester) async {
    final app = await _open(tester, _talk(_mails('nonoonn')));
    final all = _shown(tester);
    await _press(app, 'orders');
    expect(_shown(tester), hasLength(3));
    expect(_lines(tester)!.columns, [1]);
    expect(find.text('Only \u2068Orders\u2069'), findsOneWidget);
    expect(_tabs(tester).selected, 'orders@hut.example.org');
    expect(_tabs(tester).tabs.first.isHidden, isTrue);
    // From one to the other.
    await _press(app, 'news');
    expect(_shown(tester), hasLength(4));
    await _press(app, 'news');
    expect(_shown(tester), all);
    expect(_tabs(tester).selected, isNull);
    await _press(app, 'orders');
    await tester.tap(find.text('Show all'));
    await app.settle();
    expect(_shown(tester), all);
    // The next time all are there.
    await _press(app, 'orders');
    final chats = (app.phase as Unlocked).content.read(
      openChatProvider.notifier,
    );
    chats.open(null);
    await app.settle();
    chats.open(_hut);
    await app.settle();
    expect(_shown(tester), all);
  });

  testWidgets('going back leads to exactly the same place', (tester) async {
    final app = await _open(tester, _talk(_mails('no' * 30)));
    await tester.drag(find.byType(AppTimelineView), const Offset(0, 900));
    await app.settle();
    Map<String, double> places() => {
      for (final card in find.byType(MailItemView).evaluate())
        (card.widget as MailItemView).mail.id: tester
            .getTopLeft(find.byWidget(card.widget))
            .dy,
    };
    final before = places();
    await _press(app, 'orders');
    expect(places(), isNot(before));
    await _press(app, 'orders');
    final after = places();
    for (final MapEntry(:key, :value) in after.entries) {
      if (before[key] case final place?) {
        expect(value, closeTo(place, 0.5), reason: key);
      }
    }
    expect(after.keys.toSet().intersection(before.keys.toSet()), isNotEmpty);
  });

  testWidgets('what arrives in a hidden lane is not read', (tester) async {
    final talk = _talk(_mails('nonono'));
    final app = await _open(tester, talk);
    await _press(app, 'news');
    app.mail!.arrive(talk, _mail('O', 20));
    await app.settle();
    expect(_shown(tester), hasLength(3));
    expect(talk.mails.first.isUnread, isTrue);
    expect(_tabs(tester).tabs.last.count, 1);
    expect(find.textContaining('1 unread'), findsWidgets);
    // One of the lane that is shown is seen at once.
    app.mail!.arrive(talk, _mail('N', 21));
    await app.settle();
    expect(talk.mails.first.isUnread, isFalse);
    expect(talk.mails[1].isUnread, isTrue);
    await _press(app, 'news');
    expect(find.text('New mails'), findsOneWidget);
    expect(talk.mails[1].isUnread, isFalse);
  });

  testWidgets('the first lane stays, whoever writes now', (tester) async {
    final talk = _talk(_mails('nnoo'));
    final app = await _open(tester, talk);
    for (var i = 0; i < 12; i++) {
      app.mail!.arrive(talk, _mail('o', 20 + i));
    }
    await app.settle();
    expect(_names(tester), ['Newsletter', 'Orders']);
    // A new address is a lane from its second mail on.
    app.mail!.arrive(talk, _mail('s', 40));
    await app.settle();
    expect(_names(tester), hasLength(2));
    app.mail!.arrive(talk, _mail('s', 41));
    await app.settle();
    expect(_names(tester), ['Newsletter', 'Orders', 'Security']);
    expect(_lines(tester)!.columns, [0, 1, 2]);
  });

  testWidgets('older mails from above change nothing that is there', (
    tester,
  ) async {
    final talk = _talk(
      _mails('nononononsnononon', from: 30),
      older: _mails('snsnobb', from: 10),
    );
    final app = await _open(tester, talk);
    final ids = _shown(tester);
    expect(ids, hasLength(17));
    final lines = _lines(tester)!;
    final before = [for (var i = 0; i < ids.length; i++) lines.rowAt(i).graph!];
    for (var i = 0; i < 20 && talk.older.isNotEmpty; i++) {
      await tester.drag(find.byType(AppTimelineView), const Offset(0, 300));
      await tester.pump();
    }
    await app.settle();
    expect(_shown(tester), hasLength(24));
    expect(_names(tester), containsAll(['Security', 'Bills']));
    final after = _lines(tester)!;
    for (var i = 0; i < ids.length; i++) {
      final graph = after.rowAt(i).graph!;
      expect(graph.own, before[i].own);
      expect(
        [for (final lane in graph.lanes) lane.column],
        [for (final lane in before[i].lanes) lane.column],
      );
    }
    // No room is taken while somebody reads further up.
    expect(after.columns, [0, 1]);
    await app.run(AppAction.toNewest);
    await app.settle();
    expect(_lines(tester)!.columns, [0, 1, 2, 3]);
  });

  testWidgets('one lane alone does not load the whole conversation', (
    tester,
  ) async {
    var (pages, next) = (0, 80);
    final talk = _talk(_mails('nnnoo', from: 90))
      ..endless = () {
        pages++;
        return [for (var i = 0; i < 3; i++) _mail('n', next--)];
      };
    final app = await _open(tester, talk);
    await _press(app, 'orders');
    await app.settle();
    final before = pages;
    await app.settle();
    expect(pages, before);
    expect(before, lessThan(15));
    await tester.tap(find.text('Load older messages'));
    await app.settle();
    expect(pages, greaterThan(before));
  });

  testWidgets('an answer goes to the lane that is chosen', (tester) async {
    final talk = _talk([
      ..._mails('nnnnnonob', from: 10),
      _mail('o', 2, isOwn: true, lane: 'orders 1'),
      _mail('o', 1),
    ]);
    final app = await _open(tester, talk);
    // Of the newest mail, as without lanes.
    expect(find.textContaining('Mail to'), findsOneWidget);
    expect(find.textContaining('news@hut.example.org'), findsWidgets);
    expect(_tabs(tester).selected, 'news@hut.example.org');
    await _press(app, 'orders');
    // The own one stands with the mail that it answers.
    expect(_shown(tester), hasLength(4));
    await tester.enterText(_composer, 'Thank you');
    await app.settle();
    expect(
      find.descendant(
        of: find.byType(AppMailBar),
        matching: find.textContaining('orders@hut.example.org'),
      ),
      findsOneWidget,
    );
    // What was begun goes along to the next lane only with a press.
    app.mail!.arrive(talk, _mail('o', 30));
    await app.settle();
    await app.tap(find.bySemanticsLabel('Send mail').last);
    await app.settle();
    expect(app.mail!.said.last, 'answer "orders 13" "Thank you"');
    expect(_shown(tester), hasLength(6));
  });

  testWidgets('the menu of a tab is about its address alone', (tester) async {
    final talk = _talk([
      ..._mails('NONOn', from: 10),
      _mail(
        'n',
        1,
        ways: [UnsubscribeByClick(Uri.https('hut.example.org', '/leave'))],
      ),
    ]);
    talk.mails.first = _mail(
      'N',
      14,
      ways: [UnsubscribeByClick(Uri.https('hut.example.org', '/leave'))],
    );
    final app = await _open(tester, talk);
    // All were seen when it was opened.
    for (final mail in talk.mails) {
      mail.isUnread = true;
    }
    await _press(app, 'news');
    app.mail!.tell();
    await app.settle();
    await tester.tap(_tab('orders@'), buttons: 2);
    await app.settle();
    expect(find.text('Only this address'), findsOneWidget);
    expect(find.textContaining('orders@hut.example.org'), findsWidgets);
    expect(find.text('Unsubscribe'), findsNothing);
    await tester.tap(find.text('Mark as read'));
    await app.settle();
    expect(
      {
        for (final mail in talk.mails)
          if (mail.from!.address.startsWith('o')) mail.isUnread,
      },
      {false},
    );
    await tester.tap(_tab('news@'), buttons: 2);
    await app.settle();
    expect(find.text('Show all'), findsNWidgets(2));
    expect(find.text('Unsubscribe'), findsOneWidget);
  });

  testWidgets('more than four share a place', (tester) async {
    final app = await _open(tester, _talk(_mails('nnnnooooobbsspp')));
    expect(_tabs(tester).tabs, hasLength(3));
    expect(_tabs(tester).rest!.text, '+2');
    expect(_lines(tester)!.columns, [0, 1, 2, 3]);
    await tester.tap(find.text('+2'));
    await app.settle();
    await tester.tap(find.textContaining('post@').last);
    await app.settle();
    expect(_shown(tester), hasLength(2));
    expect(_tabs(tester).tabs, hasLength(4));
    expect(_tabs(tester).rest!.text, '+1');
  });

  testWidgets('tabs stand alone where nobody reads answers', (tester) async {
    await _open(tester, _talk(_mails('dndndd')));
    expect(find.text('Answer'), findsNothing);
    expect(find.byType(AppComposer), findsNothing);
    final tabs = tester.getRect(find.byType(AppLaneTabs));
    expect(tabs.width, greaterThan(600));
  });

  for (final direction in TextDirection.values) {
    for (final mails in ['nonono', 'nosbnnoossbb', 'nosbpinnoossbbppii']) {
      testWidgets(
        '$mails has room at 360 and 200 %, ${direction.name}',
        variant: const TargetPlatformVariant({TargetPlatform.iOS}),
        (tester) async {
          final app = await _open(
            tester,
            _talk(_mails(mails)),
            size: _small,
            textScale: 2,
            locale: const Locale('de'),
            brightness: Brightness.dark,
          );
          if (direction == TextDirection.rtl) {
            await app.showMirrored(
              UncontrolledProviderScope(
                container: (app.phase as Unlocked).content,
                child: ActionScope(
                  registry: ActionRegistry(),
                  keymap: Keymap.defaults,
                  child: const MailTalkView(talkId: _hut),
                ),
              ),
            );
          }
          expect(tester.takeException(), isNull);
          // At most three lines, so that the cards keep their room.
          expect(_lines(tester)!.columns.length, lessThan(4));
          final card = tester.getSize(find.byType(AppMailCard).last);
          expect(card.width, greaterThan(230));
          final view = tester.getRect(find.byType(AppTimelineView));
          final item = tester.getRect(find.byType(MailItemView).last);
          direction == TextDirection.ltr
              ? expect(item.left - view.left, greaterThan(60))
              : expect(view.right - item.right, greaterThan(60));
          await _press(app, 'orders');
          expect(tester.takeException(), isNull);
          await app.picture('mail-lanes-$mails-${direction.name}', isCut: true);
        },
      );
    }
  }

  testWidgets('a screen reader hears the lane, and goes along it', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = await _open(tester, _talk(_mails('nonono')));
    final tab = tester.getSemantics(_tab('orders@'));
    expect(tab.label, contains('orders@hut.example.org'));
    final card = find.bySemanticsLabel(RegExp('Subject orders 4|orders 4'));
    expect(tester.getSemantics(card.first).label, contains('Orders'));
    final item = tester.widget<MailItemView>(
      find.byWidgetPredicate(
        (w) => w is MailItemView && w.mail.subject == 'orders 4',
      ),
    );
    item.ways
        .firstWhere((way) => way.$1 == 'Previous mail from this address')
        .$3();
    await app.settle();
    final focused = tester.widget<MailItemView>(
      find.byWidgetPredicate((w) => w is MailItemView && w.isFocused),
    );
    expect(focused.mail.subject, 'orders 2');
    semantics.dispose();
  });

  testWidgets('the keyboard reaches the tabs', (tester) async {
    final app = await _open(tester, _talk(_mails('nonono')));
    await app.run(AppAction.nextLane);
    expect(_tabs(tester).selected, 'news@hut.example.org');
    await app.run(AppAction.nextLane);
    expect(_tabs(tester).selected, 'orders@hut.example.org');
    await app.run(AppAction.showAllLanes);
    expect(_tabs(tester).selected, isNull);
    expect(_shown(tester), hasLength(6));
  });

  testWidgets('with reduced motion all is at its place at once', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _open(tester, _talk(_mails('nonono')));
    await tester.tap(_tab('orders@'));
    await tester.pump();
    await tester.pump();
    await tester.pump();
    expect(_shown(tester), hasLength(3));
    expect(_lines(tester)!.motion!.isActive, isFalse);
  });

  testWidgets('nothing is drawn at rest', (tester) async {
    final app = await _open(tester, _talk(_mails('nonono')));
    await _press(app, 'orders');
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 10));
    expect(_lines(tester)!.motion!.isActive, isFalse);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('2,000 mails scroll without work for hidden rows', (
    tester,
  ) async {
    final app = await _open(tester, _talk(_mails('nnos' * 500)));
    expect(_shown(tester), hasLength(2000));
    Future<void> scroll() async {
      for (var i = 0; i < 15; i++) {
        await tester.drag(find.byType(AppTimelineView), const Offset(0, 500));
        await tester.pump();
        expect(
          find.byType(MailItemView, skipOffstage: false).evaluate().length,
          lessThan(40),
        );
      }
    }

    await scroll();
    await _press(app, 'security');
    expect(_shown(tester), hasLength(500));
    await scroll();
    expect(
      {
        for (final card in find.byType(MailItemView).evaluate())
          (card.widget as MailItemView).mail.from!.address,
      },
      {'security@hut.example.org'},
    );
  });
}
