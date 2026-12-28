// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What comes later never moves what somebody reads.
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/busy_chats.dart';
import 'support/fake_account.dart';

void main() {
  setUpAll(loadGalleryFonts);
  late FakeTimeline timeline;

  Future<AppTester> open(
    WidgetTester tester, {
    double scale = 1,
    Size size = phone,
  }) async {
    final app = await AppTester.create(tester);
    await app.createVault();
    timeline = FakeTimeline([...busyTalk().reversed])..rights = busyRights;
    app.account = FakeAccount(chats: [busyChat()])
      ..timelines['busy'] = timeline;
    await app.start(size: size, textScale: scale);
    await app.unlock();
    await app.tap(find.text('Lake on Saturday'));
    return app;
  }

  Message copy(
    Message m, {
    String? text,
    MessageEdit? edit,
    List<Reaction>? reactions,
    List<ReadReceipt>? readBy,
    Delivery? delivery,
    Protection? protection,
  }) => Message(
    id: m.id,
    key: m.key,
    senderId: m.senderId,
    senderName: m.senderName,
    time: m.time,
    content: text == null ? m.content : TextContent(text),
    protection: protection ?? m.protection,
    delivery: delivery ?? m.delivery,
    edit: edit ?? m.edit,
    reactions: reactions ?? m.reactions,
    readBy: readBy ?? m.readBy,
  );

  void replace(String id, Message message) => timeline.messages = [
    for (final m in timeline.state.messages) m.id == id ? message : m,
  ];

  Map<String, Rect> looks(WidgetTester tester) => {
    for (final element in find.byType(AppBubbleLook).evaluate())
      (element.widget as AppBubbleLook).bubble.text: tester.getRect(
        find.byWidget(element.widget),
      ),
  };

  testWidgets(
    'a change further down or up leaves what is read where it is',
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.linux,
    }),
    (tester) async {
      await open(tester);
      await tester.drag(find.byType(AppTimelineView), const Offset(0, 700));
      await tester.pumpAndSettle();
      final view = tester.getRect(find.byType(AppTimelineView));
      final like = Reaction('👍', [person(mira)], isMine: false);
      for (final change in <Message Function(Message)>[
        (m) => copy(m, reactions: [like]),
        (m) => copy(m, edit: MessageEdit(m.time)),
        (m) => copy(m, text: 'Many more words than before ' * 4),
        (m) => copy(m, protection: Protection.unconfirmed),
        (m) => copy(m, readBy: [ReadReceipt(person(ben), m.time)]),
        if (timeline.state.messages.any((m) => m.isMine))
          (m) => m.isMine ? copy(m, delivery: Delivery.failed) : m,
      ]) {
        final before = looks(tester);
        // The one that holds the middle is not the one that changes.
        final middle = before.entries.reduce(
          (a, b) =>
              (a.value.center.dy - view.center.dy).abs() <
                  (b.value.center.dy - view.center.dy).abs()
              ? a
              : b,
        );
        for (final m in [...timeline.state.messages]) {
          final text = (m.content as TextContent).text;
          if (!before.containsKey(text) || text == middle.key) continue;
          replace(m.id, change(m));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 16));
          expect(
            looks(tester)[middle.key]!.top,
            closeTo(middle.value.top, 0.01),
            reason: '$text changed',
          );
          replace(m.id, m);
          await tester.pump();
        }
      }
    },
  );

  testWidgets(
    'readers and what has arrived move nothing at the newest message either',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      await open(tester);
      final mine = timeline.state.messages.firstWhere((m) => m.isMine);
      replace(mine.id, copy(mine, delivery: Delivery.sending));
      await tester.pumpAndSettle();
      final before = looks(tester);
      replace(mine.id, mine);
      await tester.pumpAndSettle();
      expect(looks(tester), before);
      replace(
        mine.id,
        copy(mine, readBy: [ReadReceipt(person(ben), mine.time)]),
      );
      await tester.pumpAndSettle();
      expect(looks(tester), before);
    },
  );

  testWidgets(
    'the sign at the top says the day of what is there',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      await open(tester);
      final said = <String>[];
      for (var i = 0; i < 30; i++) {
        if (tester.widgetList<AppDaySign>(find.byType(AppDaySign)).firstOrNull
            case final sign? when sign.text != said.lastOrNull) {
          said.add(sign.text);
        }
        await tester.drag(find.byType(AppTimelineView), const Offset(0, 120));
        await tester.pumpAndSettle();
      }
      expect(said, hasLength(2));
      expect(said.first, isNot(said.last));
      // At the beginning the label of the day can be seen.
      expect(find.byType(AppDaySign), findsNothing);
      expect(find.textContaining(said.last), findsOneWidget);
    },
  );

  for (final direction in TextDirection.values) {
    testWidgets(
      'everything has room at 360 and 200 %, ${direction.name}',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        final app = await open(tester, scale: 2, size: const Size(360, 640));
        if (direction == TextDirection.rtl) {
          await app.showMirrored(
            UncontrolledProviderScope(
              container: (app.phase as Unlocked).content,
              child: ActionScope(
                registry: ActionRegistry(),
                keymap: Keymap.defaults,
                child: const ConversationView(chatId: 'busy'),
              ),
            ),
          );
        }
        for (var i = 0; i < 12; i++) {
          await tester.drag(find.byType(AppTimelineView), const Offset(0, 400));
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
        }
        expect(find.byType(AppBubble), findsWidgets);
      },
    );
  }
}
