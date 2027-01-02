// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Lanes without tabs: the lines themselves are pressed.

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/mail/mail_item_view.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_mail.dart';

final _start = DateTime(2026, 1, 8, 12);
const _phone = Size(390, 844);

ChatBridge _bridge(String service, String name) =>
    ChatBridge(service: service, name: name, bot: Person('@$service:x', 'Bot'));

Future<AppTester> _person(WidgetTester tester) async {
  final app = await AppTester.create(tester);
  await app.createVault();
  List<Message> say(String way, int from) => [
    for (var i = 58 + from; i >= 0; i -= 2)
      message(
        '$way $i',
        sender: '@lena_$way:example.org',
        name: 'Lena',
        time: _start.add(Duration(minutes: i)),
      ),
  ];
  const ways = {'whatsapp': 'WhatsApp', 'signal': 'Signal'};
  final talks = {for (final (i, way) in ways.keys.indexed) way: say(way, i)};
  app.account = FakeAccount(
    chats: [
      for (final MapEntry(key: way, value: name) in ways.entries)
        chat(
          way,
          name: 'Lena',
          contactId: '@lena_$way:example.org',
          bridge: _bridge(way, name),
          last: talks[way]!.first,
        ),
    ],
    messages: talks,
  );
  await app.account.joins.join([
    for (final way in ways.keys) '@lena_$way:example.org',
  ]);
  app.hasGraph = true;
  await app.start(size: _phone);
  await app.unlock();
  await app.settle();
  (app.phase as Unlocked).content
      .read(openChatProvider.notifier)
      .open('whatsapp');
  await app.settle();
  return app;
}

AppLaneLines _lines(WidgetTester tester) =>
    tester.widget<AppTimelineView>(find.byType(AppTimelineView)).lanes!;

/// On the line at [place], so many points beside it and so high on the screen.
Offset _on(
  WidgetTester tester,
  int place, {
  double beside = 0,
  double y = 420,
}) {
  final lines = _lines(tester);
  final left = tester.getTopLeft(find.byType(AppTimelineView)).dx;
  return Offset(left + lines.start + place * lines.gap + beside, y);
}

void main() {
  final touch = TargetPlatformVariant.only(TargetPlatform.iOS);

  testWidgets('a press on a line writes there, and nothing moves', (
    tester,
  ) async {
    final app = await _person(tester);
    final content = (app.phase as Unlocked).content;
    String? openId() => content.read(openChatProvider);
    expect(find.byType(AppLaneTabs), findsNothing);
    String field() =>
        tester.widget<AppComposer>(find.byType(AppComposer)).label;
    expect(field(), contains('WhatsApp'));
    Map<String, double> places() => {
      for (final bubble in find.byType(AppBubble).evaluate())
        (bubble.widget as AppBubble).text: tester
            .getTopLeft(find.byWidget(bubble.widget))
            .dy,
    };
    final before = places();
    await tester.tapAt(_on(tester, 1));
    await app.settle();
    expect(openId(), 'signal');
    expect(field(), contains('Signal'));
    expect(places(), before);
    // Nothing is left lying on the messages: the field says it.
    await tester.pump(AppDurations.glow);
    expect(
      find.textContaining('Signal').evaluate().length,
      find
          .descendant(
            of: find.byWidgetPredicate(
              (w) => w is AppComposer || w is AppTitlePill,
            ),
            matching: find.textContaining('Signal'),
          )
          .evaluate()
          .length,
    );

    // A finger beside the line means the nearest one, up to the edge.
    await tester.tapAt(_on(tester, 0, beside: -10));
    await app.settle();
    expect(openId(), 'whatsapp');
    await tester.tapAt(_on(tester, 1, beside: 7));
    await app.settle();
    expect(openId(), 'signal');
    // The chosen one once more shows only that, and again all.
    await tester.tapAt(_on(tester, 1));
    await app.settle();
    expect(find.textContaining('whatsapp '), findsNothing);
    expect(
      tester.widget<AppWayFoldButton>(find.byType(AppWayFoldButton)).only,
      isNotNull,
    );
    expect(find.byType(AppLaneBar), findsNothing);
    await tester.tapAt(_on(tester, 0));
    await app.settle();
    expect(find.textContaining('whatsapp '), findsWidgets);
    await tester.pump(AppDurations.glow);
  }, variant: touch);

  testWidgets('so does a press on its symbol at the top', (tester) async {
    final app = await _person(tester);
    final lines = _lines(tester);
    final view = tester.widget<AppTimelineView>(find.byType(AppTimelineView));
    final top = view.topPadding > lines.top ? view.topPadding : lines.top;
    await tester.tapAt(_on(tester, 1, y: top + 10));
    await app.settle();
    expect((app.phase as Unlocked).content.read(openChatProvider), 'signal');
    await tester.pump(AppDurations.glow);
  }, variant: touch);

  testWidgets('scrolling, messages and the menu stay what they are', (
    tester,
  ) async {
    final app = await _person(tester);
    String? openId() => (app.phase as Unlocked).content.read(openChatProvider);
    final scroll = tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(AppTimelineView),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position;
    final was = scroll.pixels;
    // A finger that begins on a line scrolls.
    await tester.dragFrom(_on(tester, 1), const Offset(0, 200));
    await app.settle();
    expect(scroll.pixels, isNot(was));
    expect(openId(), 'whatsapp');
    // A bubble is no line.
    final bubble = tester.getRect(find.byType(AppBubble).at(3));
    await tester.tapAt(bubble.center);
    await app.settle();
    expect(openId(), 'whatsapp');
    // A finger that rests on a line gets its menu.
    await tester.longPressAt(_on(tester, 1));
    await app.settle();
    expect(find.text('Only this service'), findsOneWidget);
    expect(openId(), 'whatsapp');
  }, variant: touch);

  testWidgets('a screen reader chooses them by name', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await _person(tester);
    final signal = find.semantics.byLabel(_lines(tester).spoken[1].label);
    expect(signal, findsOne);
    tester.semantics.tap(signal);
    await app.settle();
    expect((app.phase as Unlocked).content.read(openChatProvider), 'signal');
    semantics.dispose();
  }, variant: touch);

  testWidgets('the lines of mail addresses show only one, and all again', (
    tester,
  ) async {
    final app = await AppTester.create(tester);
    app.mail = FakeMailDesk(
      talks: [
        FakeMailTalk(
          'mail:hut:1',
          'news@hut.example.org',
          name: 'Hut',
          addresses: const ['news@hut.example.org', 'orders@hut.example.org'],
          mails: [
            for (var i = 0; i < 24; i++)
              FakeMailItem(
                'Text $i',
                subject: 'Subject ${i % 2}',
                lane: 'lane ${i % 2}',
                time: _start.subtract(Duration(hours: i)),
                from: MailContact(
                  i.isEven ? 'news@hut.example.org' : 'orders@hut.example.org',
                  'Hut',
                ),
              ),
          ],
        ),
      ],
      now: () => _start,
    );
    await app.createVault();
    await app.start(size: _phone);
    await app.unlock();
    await app.settle();
    (app.phase as Unlocked).content
        .read(openChatProvider.notifier)
        .open('mail:hut:1');
    await app.settle();
    expect(find.byType(AppLaneTabs), findsNothing);
    Set<String?> senders() => {
      for (final item in tester.widgetList<MailItemView>(
        find.byType(MailItemView),
      ))
        item.mail.from?.address,
    };
    expect(senders(), hasLength(2));
    await tester.tapAt(_on(tester, 1));
    await app.settle();
    expect(senders(), hasLength(1));
    await tester.tapAt(_on(tester, 0));
    await app.settle();
    expect(senders(), hasLength(2));
    await tester.pump(AppDurations.glow);
  }, variant: touch);
}
