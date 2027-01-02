// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A company that writes from several addresses, as lanes of one conversation.

import 'dart:math';

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/mail/mail_item_view.dart';
import 'package:app/src/mail/mail_talk_view.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/rendering.dart';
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
  app.hasLaneTabs = true;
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

/// The lines that say from where mails came, from the top down.
List<String> _origins(WidgetTester tester) {
  final lines = find.byType(AppMailOrigin).evaluate().toList()
    ..sort(
      (a, b) => tester
          .getTopLeft(find.byWidget(a.widget))
          .dy
          .compareTo(tester.getTopLeft(find.byWidget(b.widget)).dy),
    );
  return [
    for (final line in lines)
      if (line.widget case AppMailOrigin(:final local, :final domain))
        '$local@$domain',
  ];
}

/// With two addresses in the conversation.
FakeMailItem _from(
  String address,
  int number, {
  String name = 'Hut',
  SenderMark mark = SenderMark.none,
  List<VerdictReason> reasons = const [],
  String? passedBy,
}) => FakeMailItem(
  'Text $number',
  subject: 'About $number',
  lane: '$number',
  time: _now.add(Duration(minutes: number)),
  from: MailContact(address, name),
  mark: mark,
  reasons: reasons,
  domain: passedBy,
  passedBy: passedBy,
);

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

  group('from where a mail came', () {
    testWidgets('stands above each block of one address', (tester) async {
      final app = await _open(tester, _talk(_mails('nnonn')));
      // The newest two, the one between them, and the first two.
      expect(_origins(tester), [
        'news@hut.example.org',
        'orders@hut.example.org',
        'news@hut.example.org',
      ]);
      app.mail!.arrive(
        app.mail!.stored.single,
        _mail('n', 30, names: {'news': 'Hut Shop'}),
      );
      await app.settle();
      // Another name makes no other address.
      expect(_origins(tester), hasLength(3));
    });

    testWidgets('is in the colour of its lane', (tester) async {
      final app = await _open(tester, _talk(_mails('nnoon')));
      Color colorOf(String local) => tester
          .widgetList<AppMailOrigin>(find.byType(AppMailOrigin))
          .firstWhere((line) => line.local == local)
          .color;
      expect(colorOf('news'), AppColors.light.accent);
      expect(colorOf('orders'), AppColors.light.lane1);
      // Also where only this lane is shown.
      await _press(app, 'orders');
      expect(_origins(tester), ['orders@hut.example.org']);
    });

    testWidgets('says what is not known, with the reason behind it', (
      tester,
    ) async {
      await _open(
        tester,
        _talk([
          _from('news@hut.example.org', 5),
          _from('news@hut.example.org', 4, mark: SenderMark.notConfirmed),
          _from('news@hut.example.org', 3, mark: SenderMark.notChecked),
          _from(
            'news@hut.example.org',
            2,
            mark: SenderMark.notConfirmed,
            reasons: [VerdictReason.otherDomain],
            passedBy: 'letters.example.com',
          ),
        ]),
      );
      final lines = tester
          .widgetList<AppMailOrigin>(find.byType(AppMailOrigin))
          .toList();
      expect(lines.map((line) => (line.doubt, line.way)).toSet(), {
        (null, null),
        ('Sender not confirmed', null),
        ('Sender not checked', null),
        ('Sender not confirmed', 'via letters.example.com'),
      });
      expect(lines.every((l) => l.icon != null || l.doubt == null), isTrue);
      await tester.tap(find.text('Sender not confirmed').first);
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(AppDialog), findsOneWidget);
    });

    testWidgets('a relay names who wrote, in one form, unless it is false', (
      tester,
    ) async {
      const relay =
          'support_at_shop_example_com_24abcdefgh1998_1dc45c31@icloud.com';
      await _open(
        tester,
        _talk([
          _from(relay, 5),
          _from('news@hut.example.org', 4),
          _from(relay, 3, mark: SenderMark.notConfirmed),
          _from('news@hut.example.org', 2),
          _from(relay, 1, mark: SenderMark.isFalse),
        ]),
      );
      expect(_origins(tester), [
        // Of a false one the address that stands there.
        relay,
        'news@hut.example.org',
        'support@shop.example.com',
        'news@hut.example.org',
        'support@shop.example.com',
      ]);
      final through = [
        for (final line in tester.widgetList<AppMailOrigin>(
          find.byType(AppMailOrigin),
        ))
          if (line.local == 'support') line,
      ];
      expect(through.map((line) => line.way), everyElement('via icloud.com'));
      expect(through.map((line) => line.doubt).toSet(), {
        null,
        'Sender not confirmed',
      });
    });

    testWidgets('no name, letter or sign imitates it', (tester) async {
      final app = await _open(
        tester,
        _talk([
          // A name that is an address.
          _from('x@evil.example.net', 9, name: 'support@bank.example'),
          // The same letters to the eye, from another alphabet.
          _from('support@b\u0430nk.example', 8, mark: SenderMark.notConfirmed),
          // Signs that turn the direction, and one that nobody sees.
          _from('\u202Eelpmaxe.knab\u200B@evil.example.net', 7),
          // Letters that run from right to left.
          _from('\u05D0\u05D1\u05D2@evil.example.net', 6),
          // A whole address before the @, with room behind it.
          _from('"support@bank.example${'\u2800' * 80}"@evil.example.net', 5),
          _from('a${'\u0300' * 200}@evil.example.net', 4),
          _from('news@hut.example.org', 3),
        ]),
        size: _small,
      );
      for (var i = 0; i < 6; i++) {
        for (final line in tester.widgetList<AppMailOrigin>(
          find.byType(AppMailOrigin),
        )) {
          expect(line.domain, isNot(contains('bank.example')));
          expect(line.domain, matches(r'^[a-z0-9.-]+$'));
          expect(line.local, isNot(matches('[\u202A-\u202E\u200B]')));
          expect(RegExp('\u0300').allMatches(line.local).length, lessThan(3));
        }
        // Whatever stands before it, the domain is whole and within the view.
        for (final end in find.text('@evil.example.net').evaluate()) {
          final box = tester.getRect(find.byWidget(end.widget).first);
          expect(box.right, lessThanOrEqualTo(360));
          expect(box.width, greaterThan(50));
          expect(box.height, lessThan(24));
        }
        await tester.drag(find.byType(AppTimelineView), const Offset(0, 250));
        await tester.pump();
      }
      await app.settle();
      expect(tester.takeException(), isNull);
    });

    testWidgets('a domain is never cut, however long it is', (tester) async {
      final long = '${'support-bank-example.' * 8}evil.example.net';
      await _open(
        tester,
        _talk([_from('no@$long', 5), _from('news@hut.example.org', 3)]),
        size: _small,
        textScale: 2,
      );
      final text = tester.renderObject<RenderParagraph>(
        find.descendant(
          of: find.text('@$long', skipOffstage: false),
          matching: find.byType(RichText, skipOffstage: false),
        ),
      );
      expect(text.didExceedMaxLines, isFalse);
      expect(text.size.width, lessThanOrEqualTo(360));
      expect(tester.takeException(), isNull);
    });

    testWidgets('with one address only a mail that is not confirmed says so', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final app = await _open(
        tester,
        FakeMailTalk(
          _hut,
          'news@hut.example.org',
          mails: [
            _from('news@hut.example.org', 5),
            _from('news@hut.example.org', 4, mark: SenderMark.notConfirmed),
          ],
        ),
      );
      expect(find.byType(AppMailOrigin), findsNothing);
      expect(find.text('Sender not confirmed'), findsOneWidget);
      expect(find.text('Why?'), findsOneWidget);
      expect(
        find.bySemanticsLabel(RegExp('Sender not confirmed')),
        findsWidgets,
      );
      // The opened mail says the same.
      await tester.tap(find.textContaining('Text 4', findRichText: true));
      await app.until(() => find.byType(AppMailOrigin).evaluate().isNotEmpty);
      expect(_origins(tester), ['news@hut.example.org']);
      expect(find.text('Sender not confirmed'), findsWidgets);
      semantics.dispose();
    });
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
          // All are at one domain, which a tab need not say. It is read aloud.
          'post', 'info',
        ]),
      );
      expect(
        _tabs(tester).tabs.map((tab) => tab.label),
        contains(contains('post@hut.example.org')),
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

  testWidgets('scrolling through one lane reads nothing of the others', (
    tester,
  ) async {
    final talk = _talk(_mails('NO' * 20));
    final app = await _open(tester, talk);
    Map<String, int> unread() => {
      for (final local in ['news', 'orders'])
        local: talk.mails
            .where((m) => m.isUnread && m.from!.address.startsWith(local))
            .length,
    };
    // It begins at the first of them, and not all were seen.
    await _press(app, 'orders');
    final before = unread();
    expect(before['news'], greaterThan(5));
    for (var i = 0; i < 12; i++) {
      await tester.drag(find.byType(AppTimelineView), const Offset(0, -150));
      await tester.pump(const Duration(milliseconds: 500));
      // Read on the way, and only what is in this lane.
      expect(unread()['news'], before['news']);
    }
    await app.settle();
    expect(unread(), {'news': before['news'], 'orders': 0});
    // And back among the others nothing is read by what was seen here.
    for (final mail in talk.mails.take(3)) {
      mail.isUnread = true;
    }
    app.mail!.tell();
    await app.settle();
    expect(unread()['news'], greaterThanOrEqualTo(before['news']!));
  });

  testWidgets('the tabs have their room at the bottom, and nothing else has', (
    tester,
  ) async {
    // Nobody reads answers there, so nothing floats beside the tabs.
    await _open(tester, _talk(_mails('dddd')));
    expect(
      tester
          .widget<AppTimelineView>(find.byType(AppTimelineView))
          .bottomPadding,
      14,
    );
  });

  testWidgets('with tabs the mails end above the bends into them', (
    tester,
  ) async {
    await _open(tester, _talk(_mails('dndddn')));
    final view = tester.widget<AppTimelineView>(find.byType(AppTimelineView));
    final list = tester.getRect(find.byType(AppTimelineView));
    final tabs = tester.getRect(find.byType(AppLaneTabs));
    expect(list.bottom - view.bottomPadding, lessThan(tabs.top));
    expect(list.bottom - view.bottomPadding, greaterThan(tabs.top - 60));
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
    // The new one is read meanwhile.
    expect(
      app.mail!.said.where((one) => one != 'source').last,
      'answer "orders 13" "Thank you"',
    );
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
    await tester.tap(find.text('Separate this address'));
    await app.settle();
    expect(app.mail!.said.last, 'separate $_hut news@hut.example.org');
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

  testWidgets('it stays one page with its lanes, whatever comes', (
    tester,
  ) async {
    final talk = _talk(_mails('nonos' * 3, from: 500));
    final app = await _open(tester, talk, size: phone);
    final all = [...talk.addresses];
    final page = tester.state(find.byType(MailTalkView));
    final list = tester.state(find.byType(AppTimelineView));
    var (older, newer) = (400, 600);
    talk.endless = () => [
      for (var i = 0; i < older % 5; i++) _mail('nosb'[older % 4], older--),
      _mail('n', older--),
    ];
    final random = Random(7);
    var tabs = <Object>{};
    for (var step = 0; step < 150; step++) {
      switch (random.nextInt(6)) {
        case 0:
          // Some addresses, or all but one, are not known for a moment.
          talk.addresses = all.take(random.nextInt(4)).toList();
          app.mail!.tell();
        case 1:
          talk.addresses = [...all]..shuffle(random);
          app.mail!.tell();
        case 2:
          app.mail!.arrive(talk, _mail('NOS'[random.nextInt(3)], newer++));
        case 3:
          talk.mails[random.nextInt(talk.mails.length)].mark =
              SenderMark.notConfirmed;
          app.mail!.tell();
        default:
          await tester.drag(
            find.byType(AppTimelineView),
            // Less than that would be a press, and opens a mail.
            Offset(0, random.nextInt(3) == 0 ? -200 : 300),
          );
      }
      for (final ms in const [0, 16, 16, 60, 200, 300]) {
        await tester.pump(Duration(milliseconds: ms));
        final reason = 'step $step';
        expect(tester.takeException(), isNull, reason: reason);
        expect(tester.state(find.byType(MailTalkView)), same(page));
        expect(
          tester.state(find.byType(AppTimelineView)),
          same(list),
          reason: reason,
        );
        final now = {for (final tab in _tabs(tester).tabs) tab.id};
        expect(now, containsAll(tabs), reason: reason);
        expect(_lines(tester)!.columns.length, greaterThan(1), reason: reason);
        tabs = now;
      }
    }
    expect(tabs, hasLength(greaterThan(2)));
    expect(find.byType(AppDialog), findsNothing);
    expect(older, lessThan(380));
  });

  testWidgets('nothing is drawn at rest', (tester) async {
    final app = await _open(
      tester,
      _talk([
        _from('orders@hut.example.org', 9, mark: SenderMark.notConfirmed),
        _from('orders@hut.example.org', 8, mark: SenderMark.notChecked),
        ..._mails('nonono'),
      ]),
    );
    await tester.pump(const Duration(seconds: 10));
    await tester.pump(const Duration(seconds: 10));
    expect(tester.hasRunningAnimations, isFalse);
    expect(tester.binding.hasScheduledFrame, isFalse);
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
