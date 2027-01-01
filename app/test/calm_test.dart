// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What comes later never moves what somebody reads.
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/gestures.dart' show HitTestTarget;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/busy_chats.dart';
import 'support/fake_account.dart';

bool _isIn(HitTestTarget target, RenderObject all) {
  RenderObject? at = target is RenderObject ? target : null;
  while (at != null && at != all) {
    at = at.parent;
  }
  return at != null;
}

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
    String? senderName,
    bool? isNameShared,
  }) => Message(
    id: m.id,
    key: m.key,
    senderId: m.senderId,
    senderName: senderName ?? m.senderName,
    isNameShared: isNameShared ?? m.isNameShared,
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

  // Each begins anew: a place that was held before holds still by itself.
  for (final (name, change) in <(String, Message Function(Message))>[
    (
      'a reaction',
      (m) => copy(
        m,
        reactions: [
          Reaction('👍', [person(mira)], isMine: false),
        ],
      ),
    ),
    ('an edit', (m) => copy(m, edit: MessageEdit(m.time))),
    ('another text', (m) => copy(m, text: 'Many more words than before ' * 4)),
    ('a doubt', (m) => copy(m, protection: Protection.unconfirmed)),
    // So long that the ID gets a line of its own.
    (
      'somebody with the same name',
      (m) => copy(
        m,
        senderName: 'Maximilian Alexander of the Hills',
        isNameShared: true,
      ),
    ),
    ('a reader', (m) => copy(m, readBy: [ReadReceipt(person(ben), m.time)])),
    ('a refusal', (m) => m.isMine ? copy(m, delivery: Delivery.failed) : m),
  ]) {
    testWidgets(
      '$name further down or up leaves what is read where it is',
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.linux,
      }),
      (tester) async {
        await open(tester);
        await tester.drag(find.byType(AppTimelineView), const Offset(0, 700));
        await tester.pumpAndSettle();
        final list = find.byType(AppTimelineView);
        final AppTimelineView(:topPadding, :bottomPadding) = tester.widget(
          list,
        );
        // Between what floats at the top and the field, as the view sees it.
        final view = EdgeInsets.only(
          top: topPadding,
          bottom: bottomPadding,
        ).deflateRect(tester.getRect(list));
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
      },
    );
  }

  testWidgets(
    'a key that comes late for a message far up moves nothing either',
    variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    (tester) async {
      await open(tester);
      const low = 5;
      // Within a few hours, or the line would stand there once more.
      final newest = timeline.state.messages.first.time;
      final all = [
        for (var i = 0; i < 100; i++)
          message(
            'words $i',
            time: newest.subtract(Duration(minutes: 3 * i)),
            sender: i.isEven ? ben : mira,
            protection: i == low ? Protection.restored : Protection.confirmed,
          ),
      ];
      timeline.messages = all;
      await tester.pumpAndSettle();
      await tester.drag(find.byType(AppTimelineView), const Offset(0, 250));
      await tester.pumpAndSettle();
      final view = tester.getRect(find.byType(AppTimelineView));
      // Below the middle, so that this line pushes what is read.
      final line = find.textContaining('Messages from the backup');
      final place = tester.getRect(line);
      expect(place.top, greaterThan(view.center.dy));
      expect(place.bottom, lessThan(view.bottom - 100));
      final before = looks(tester);
      final middle = before.entries.reduce(
        (a, b) =>
            (a.value.center.dy - view.center.dy).abs() <
                (b.value.center.dy - view.center.dy).abs()
            ? a
            : b,
      );
      expect(middle.value.bottom, lessThan(place.top));
      // Out of sight, and not only just.
      final far = all[90];
      replace(far.id, copy(far, protection: Protection.restored));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 16));
      expect(line, findsNothing);
      expect(looks(tester)[middle.key]!.top, closeTo(middle.value.top, 0.01));
    },
  );

  testWidgets(
    'a flick goes on as if nothing had changed',
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
    (tester) async {
      await open(tester);
      timeline.messages = [
        for (var i = 0; i < 200; i++)
          message(
            'words $i',
            time: DateTime(2026, 3, 4, 20).subtract(Duration(minutes: 9 * i)),
            sender: i.isEven ? ben : mira,
          ),
      ];
      await tester.pumpAndSettle();
      await tester.fling(
        find.byType(AppTimelineView),
        const Offset(0, 300),
        2500,
      );
      // The way of one message between two frames, while others change.
      var last = looks(tester);
      double? before;
      for (var i = 0; i < 24; i++) {
        if (i % 6 == 5) {
          final low = last.entries.reduce(
            (a, b) => a.value.top > b.value.top ? a : b,
          );
          final m = timeline.state.messages.firstWhere(
            (m) => (m.content as TextContent).text == low.key,
          );
          replace(
            m.id,
            copy(
              m,
              reactions: [
                Reaction('👍', [person(mira)], isMine: false),
              ],
            ),
          );
        }
        await tester.pump(const Duration(milliseconds: 16));
        final now = looks(tester);
        final both = last.keys.where(now.containsKey).toList()
          ..sort((a, b) => last[a]!.top.compareTo(last[b]!.top));
        final one = both[both.length ~/ 2];
        final way = now[one]!.top - last[one]!.top;
        if (before != null && i > 2) {
          expect(way, closeTo(before, 2), reason: 'frame $i');
        }
        before = way;
        last = now;
      }
      expect(before, greaterThan(1));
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
    'a finger and a screen reader find each message in its place',
    variant: const TargetPlatformVariant({
      TargetPlatform.iOS,
      TargetPlatform.android,
    }),
    (tester) async {
      final handle = tester.ensureSemantics();
      await open(tester);
      final view = tester.widget<AppTimelineView>(find.byType(AppTimelineView));
      for (var turn = 0; turn < 4; turn++) {
        // Their places overlap, because one line is too low for a finger.
        for (final MapEntry(key: text, value: look) in looks(tester).entries) {
          if (look.top < view.topPadding ||
              look.bottom > phone.height - view.bottomPadding) {
            continue;
          }
          final bubble = tester.renderObject(
            find.byWidgetPredicate((w) => w is AppBubble && w.text == text),
          );
          // Beside the button that floats in the middle.
          final x = look.center.dx > phone.width / 2
              ? look.right - 14
              : look.left + 14;
          for (var y = look.top + 0.25; y < look.bottom; y += 0.5) {
            expect(
              tester
                  .hitTestOnBinding(Offset(x, y))
                  .path
                  .any((entry) => _isIn(entry.target, bubble)),
              isTrue,
              reason: '$text at ${y - look.top}',
            );
          }
        }
        final said = tester.semantics
            .simulatedAccessibilityTraversal()
            .map((node) => node.label)
            .toList();
        final order = [
          for (final m in timeline.state.messages.reversed)
            said.indexWhere(
              (label) => label.endsWith((m.content as TextContent).text),
            ),
        ].where((i) => i >= 0).toList();
        expect(order.length, greaterThan(6));
        expect(order, [...order]..sort());
        await tester.drag(find.byType(AppTimelineView), const Offset(0, 333));
        await tester.pumpAndSettle();
      }
      handle.dispose();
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

  group('the button to the newest message', () {
    for (final (name, size, scale, brightness, isRtl) in [
      ('phone', phone, 1.0, Brightness.light, false),
      ('phone-dark', phone, 1.0, Brightness.dark, false),
      ('large', const Size(360, 740), 2.0, Brightness.dark, false),
      ('mirrored', phone, 1.0, Brightness.light, true),
      ('wide', desktop, 1.0, Brightness.light, false),
    ]) {
      testWidgets(
        'stands above the round one of the field, $name',
        variant: TargetPlatformVariant.only(TargetPlatform.iOS),
        (tester) async {
          final app = await open(tester, size: size, scale: scale);
          tester.platformDispatcher.platformBrightnessTestValue = brightness;
          if (isRtl) {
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
          await app.settle();
          final button = find.descendant(
            of: find.byType(AppTimelineView),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is AppPressable &&
                  (w.label == 'To the newest message' ||
                      (w.label?.contains('new message') ?? false)),
            ),
          );
          expect(button, findsNothing);
          await tester.drag(find.byType(AppTimelineView), const Offset(0, 400));
          await app.settle();
          final field = find.byType(AppComposer);
          double middle() => tester.getCenter(find.byType(AppVoiceButton)).dx;
          double gap() =>
              tester.getTopLeft(field).dy - tester.getBottomLeft(button).dy;
          final round = tester.getRect(button);
          expect(round.size, const Size.square(44));
          expect(round.center.dx, moreOrLessEquals(middle(), epsilon: 0.5));
          expect(
            round.center.dx < tester.getCenter(field).dx,
            isRtl,
            reason: 'at the end',
          );
          final before = gap();
          expect(before, greaterThan(0));
          await app.picture('to-newest-$name', isCut: true);

          // What has come is said in words, from the same edge on.
          for (var i = 0; i < 12; i++) {
            timeline.receive(message('one more', sender: ben));
          }
          await app.settle();
          final words = tester.getRect(button);
          expect(words.width, greaterThan(round.width));
          expect(
            isRtl ? words.left : words.right,
            moreOrLessEquals(isRtl ? round.left : round.right, epsilon: 0.5),
          );
          expect(words.left, greaterThanOrEqualTo(0));
          final said = find.descendant(
            of: button,
            matching: find.byType(RichText),
          );
          for (final text in tester.renderObjectList<RenderParagraph>(said)) {
            expect(text.didExceedMaxLines, isFalse);
          }
          await app.picture('to-newest-count-$name', isCut: true);

          // It goes along with the field and the keyboard.
          await tester.enterText(
            find.descendant(of: field, matching: find.byType(EditableText)),
            'one\ntwo\nthree',
          );
          await app.keyboard(200);
          expect(gap(), moreOrLessEquals(before, epsilon: 0.5));
          await app.tap(button);
          await app.settle();
          expect(button, findsNothing);
        },
      );
    }
  });
}
