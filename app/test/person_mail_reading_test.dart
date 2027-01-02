// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Mails between the messages of one person.
import 'dart:async';
import 'dart:math';

import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/chats/timeline_controller.dart';
import 'package:app/src/chats/timeline_rows.dart';
import 'package:app/src/chats/way_rows.dart';
import 'package:app/src/home/message_view.dart';
import 'package:app/src/lanes/way_lanes.dart';
import 'package:app/src/mail/mail_item_view.dart';
import 'package:app/src/mail/mail_providers.dart';
import 'package:app_core/app_core.dart';
import 'package:app_mail/src/view/mail_view.dart' show viewContent;
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_mail.dart';
import 'support/person_mail.dart';

void main() {
  // Here and not in an isolate, which could still read when a test ends.
  setUp(
    () => otherMailReader = (raw, known) async => viewContent(raw, [...known]),
  );
  tearDown(() => otherMailReader = null);

  final en = AppLocalizationsEn();
  final mails = find.byType(MailItemView);
  final messages = find.byType(MessageView);
  AppLaneLines linesOf(WidgetTester tester) =>
      tester.widget<AppTimelineView>(find.byType(AppTimelineView)).lanes!;
  Finder saying(String text) => find.descendant(
    of: find.byType(AppTimelineView),
    matching: find.textContaining(text, findRichText: true),
  );
  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(saying(text).first).dy;

  for (final size in [phone, desktop]) {
    testWidgets('stand by their time, beside a lane of their own ($size)', (
      tester,
    ) async {
      final app = await openPerson(tester, size: size);
      await app.openChat('signal');
      expect(messages, findsNWidgets(2));
      expect(mails, findsNWidgets(2));
      final tops = [
        for (final text in const [
          'From Signal 10',
          'By mail 15',
          'From Signal 20',
          'By mail 30',
        ])
          top(tester, text),
      ];
      expect(tops, [...tops]..sort());
      final lines = linesOf(tester);
      expect(lines.columns, [0, 1]);
      expect(lines.symbolOf(WayLane.idOf(lenaTalk)).icon, AppIcons.mail);
      expect(
        lines.colorOf!(RowLane(lane: WayLane.idOf(lenaTalk), column: 1)),
        AppColors.light.mail,
      );
      // The subject stands only where it begins, the address above each block.
      expect(find.text('The hut'), findsOneWidget);
      expect(find.byType(AppMailOrigin), findsNWidgets(2));
      // The title names all ways, and is called as people are.
      final title = tester.widget<AppTitlePill>(find.byType(AppTitlePill));
      expect(title.title, 'Lena Brandt');
      expect(title.subtitle, '\u2068Signal\u2069 · Mail');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('orders make no card between chats, and nothing goes missing', (
    tester,
  ) async {
    final app = await openPerson(
      tester,
      before: (app) {
        final desk = app.mail!;
        final ids = desk.orders.idsIn(desk.stored.first);
        desk.orders
          ..stored = [
            const OrderRule(
              accountId: 'one',
              domain: 'example.net',
              readsData: true,
            ),
          ]
          ..cards = [
            OrderCard(
              talkId: lenaTalk,
              domain: 'example.net',
              number: '4711',
              mails: [
                for (final id in ids)
                  OrderMail(id: id, subject: 'The hut', time: at(30)),
              ],
            ),
          ];
      },
    );
    await app.openChat('signal');
    expect(mails, findsNWidgets(2));
    expect(messages, findsNWidgets(2));
    expect(find.byType(AppOrderCard), findsNothing);
    expect(find.byType(AppOrderLine), findsNothing);
    expect(tester.takeException(), isNull);
  });

  test('random orders of both give one stable order', () {
    final random = Random(3);
    for (var round = 0; round < 400; round++) {
      List<int> minutes() =>
          {for (var i = 0; i < random.nextInt(12); i++) random.nextInt(20)}
              .toList()
            ..sort((a, b) => b - a);
      Message said(String way, int minute) => Message(
        id: '$way-$minute',
        senderId: way,
        senderName: way,
        content: TextContent('$minute'),
        time: at(minute),
        protection: Protection.confirmed,
      );
      WayView chatOf(String id, List<Message> all) => (
        chat: chat(id),
        view: TimelineView.closed().copyWith(
          state: TimelineState(
            messages: all,
            hasOlder: false,
            issues: const [],
          ),
          rows: TimelineRows(all),
        ),
      );
      final chats = {
        for (final id in ['a', 'b'])
          id: [for (final minute in minutes()) said(id, minute)],
      };
      final desk = FakeMailDesk();
      final parts = <MailWayView>[
        for (final id in ['x', 'y'])
          if (FakeMailTalk(
                'mail:one:$id',
                '$id@example.net',
                mails: [for (final minute in minutes()) lenaWrote(minute)],
              )
              case final talk)
            (
              id: talk.id,
              mails: [for (final mail in talk.mails) desk.itemOf(talk, mail)],
              hasOlder: false,
            ),
      ];
      List<WayRow> merged(String open, List<MailWayView> parts) => mergeWays(
        TimelineRows(chats[open]!).rows,
        [
          for (final id in chats.keys)
            if (id != open) chatOf(id, chats[id]!),
        ],
        hasOlder: false,
        mails: parts,
      );
      final rows = merged('a', parts);
      final keys = [for (final row in rows) row.key];
      expect(keys.toSet(), hasLength(keys.length));
      expect(
        rows,
        hasLength(
          chats.values.expand((all) => all).length +
              parts.expand((part) => part.mails).length,
        ),
      );
      for (var i = 1; i < rows.length; i++) {
        expect(rows[i].time.isAfter(rows[i - 1].time), isFalse);
      }
      // Whichever is open, and in whatever order the sources come.
      for (final open in ['a', 'b']) {
        for (final some in [parts, parts.reversed.toList()]) {
          expect([for (final row in merged(open, some)) row.key], keys);
        }
      }
      // What comes later stands between, and moves nothing that was there.
      final less = [
        for (final part in parts)
          (
            id: part.id,
            mails: [
              for (final mail in part.mails)
                if (random.nextBool()) mail,
            ],
            hasOlder: false,
          ),
      ];
      final before = [for (final row in merged('a', less)) row.key];
      expect(keys.where(before.toSet().contains), before);
    }
  });

  testWidgets('a press on its line shows only the mails, and again all', (
    tester,
  ) async {
    final app = await openPerson(tester);
    await app.openChat('signal');
    final all = app.shownIds;
    final lane = linesOf(tester).spoken;
    expect(lane, isEmpty); // there are tabs
    final tab = find.descendant(
      of: find.byType(AppLaneTabs),
      matching: find.byWidgetPredicate(
        (w) => w is AppPressable && (w.label ?? '').startsWith('Mail'),
      ),
    );
    await app.tap(tab);
    await app.run(AppAction.showAllLanes);
    app.content.read(hiddenWaysProvider.notifier).showOnly(lenaTalk);
    await app.settle();
    expect(messages, findsNothing);
    expect(mails, findsNWidgets(2));
    expect(app.saidOfWays, 'Only Mail');
    await app.run(AppAction.showAllLanes);
    expect(app.shownIds, all);
    // Only the chat: no mail is there.
    app.content.read(hiddenWaysProvider.notifier).showOnly('signal');
    await app.settle();
    expect(mails, findsNothing);
    expect(messages, findsNWidgets(2));
  });

  testWidgets('what is in sight is read, and hidden mails are not', (
    tester,
  ) async {
    final app = await openPerson(tester);
    int unread() => app.mail!.talks.single.unread;
    await app.openChat('signal');
    expect(unread(), 0);
    app.content.read(hiddenWaysProvider.notifier).showOnly('signal');
    await app.settle();
    final talk = app.mail!.stored.single;
    app.mail!.arrive(talk, lenaWrote(40, isUnread: true));
    await app.settle();
    expect(unread(), 1);
    await app.run(AppAction.showAllLanes);
    expect(unread(), 0);
  });

  testWidgets('a mail that comes into the open conversation is no news', (
    tester,
  ) async {
    final app = await openPerson(tester);
    await app.openChat('signal');
    final talk = app.mail!.stored.single;
    Future<int> shownAfter() async {
      final before = app.notices.shown.length;
      app.mail!.arrive(
        talk,
        FakeMailItem('news', isUnread: true, time: DateTime.now()),
      );
      await tester.pump(NoticeKeeper.pause);
      await app.settle();
      return app.notices.shown.length - before;
    }

    expect(await shownAfter(), 0);
    app.content.read(hiddenWaysProvider.notifier).showOnly('signal');
    await app.settle();
    expect(await shownAfter(), 1);
  });

  testWidgets('a mail that nobody has checked says so in words', (
    tester,
  ) async {
    final app = await openPerson(
      tester,
      mails: [
        lenaWrote(30, mark: SenderMark.notChecked),
        lenaWrote(25, mark: SenderMark.notConfirmed),
        lenaWrote(15),
      ],
    );
    await app.openChat('signal');
    expect(saying(en.mailNotChecked), findsOneWidget);
    expect(saying(en.mailNotConfirmed), findsOneWidget);
  });

  testWidgets('a mail leads to the one that it answers', (tester) async {
    final first = lenaWrote(1, text: 'Is the hut free?');
    final app = await openPerson(
      tester,
      chatAt: [for (var i = 60; i > 1; i--) i],
      mails: [
        lenaWrote(61, answers: first, isOwn: true),
        first,
      ],
      size: phone,
    );
    await app.openChat('signal');
    final quote = find.descendant(
      of: mails.last,
      matching: find.byType(AppQuote),
    );
    expect(quote, findsOneWidget);
    await app.tap(quote);
    await app.settle();
    final place = tester.getRect(saying('Is the hut free?').first);
    expect(place.top, greaterThan(0));
    expect(place.bottom, lessThan(phone.height));
  });

  testWidgets('older ones of both come by themselves, each where it belongs', (
    tester,
  ) async {
    final app = await openPerson(
      tester,
      chatAt: [for (var i = 60; i > 30; i--) i],
      mailAt: const [61, 50],
      olderMails: [lenaWrote(40), lenaWrote(35)],
      size: phone,
    );
    await app.openChat('signal');
    for (var i = 0; i < 12; i++) {
      await tester.drag(find.byType(AppTimelineView), const Offset(0, 500));
      await app.settle();
    }
    final ids = app.shownIds;
    expect(ids.where(MailTalk.isIdOf), hasLength(4));
    expect(ids, hasLength(34));
  });

  group('the chat does not wait for mail', () {
    for (final isAtEnd in [false, true]) {
      testWidgets('that takes long, and nothing moves when it comes '
          '(${isAtEnd ? 'at the end' : 'further up'})', (tester) async {
        final gate = Completer<void>();
        final app = await openPerson(
          tester,
          chatAt: [for (var i = 60; i > 20; i--) i],
          // Between all that can be seen.
          mailAt: [for (var i = 59; i > 35; i -= 2) i],
          size: phone,
          before: (app) => app.mail!.opening = gate.future,
        );
        app.content.read(openChatProvider.notifier).open('signal');
        await tester.pump();
        await app.settle();
        await app.settle();
        await app.settle();
        expect(messages, findsWidgets);
        expect(mails, findsNothing);
        // The room for its line is there already.
        expect(linesOf(tester).columns, [0, 1]);
        if (!isAtEnd) {
          await tester.drag(find.byType(AppTimelineView), const Offset(0, 300));
          await app.settle();
        }
        Map<String, double> places() => {
          for (final view in messages.evaluate())
            (view.widget as MessageView).row.message.key:
                (view.findRenderObject()! as RenderBox)
                    .localToGlobal(Offset.zero)
                    .dy,
        };
        final before = places();
        gate.complete();
        final frames = <Map<String, double>>[];
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          frames.add(places());
        }
        // One that is close to the middle stays where it is, all the time.
        final kept = [
          for (final MapEntry(:key, :value) in before.entries)
            if (frames.every((now) => ((now[key] ?? -99) - value).abs() < 1))
              value,
        ];
        expect(kept, hasLength(1));
        expect(kept.single, inInclusiveRange(250, 600));
        expect(app.shownIds.where(MailTalk.isIdOf), hasLength(12));
      });
    }

    testWidgets('that never comes, and says so', (tester) async {
      final app = await openPerson(
        tester,
        before: (app) => app.mail!.opening = Completer<void>().future,
      );
      app.content.read(openChatProvider.notifier).open('signal');
      await app.settle();
      await tester.pump(AppDurations.moment);
      await app.settle();
      expect(messages, findsNWidgets(2));
      expect(find.text(en.wayNotHere(en.mailService)), findsOneWidget);
      app.mail!.opening = null;
      await app.tap(find.text(en.tryAgain));
      expect(find.text(en.wayNotHere(en.mailService)), findsNothing);
      expect(mails, findsNWidgets(2));
    });

    testWidgets('that cannot be opened, and says why', (tester) async {
      final app = await openPerson(
        tester,
        before: (app) => app.mail!.openFailure = MailFailure.unexpected,
      );
      await app.openChat('signal');
      expect(messages, findsNWidgets(2));
      expect(mails, findsNothing);
      app.mail!.openFailure = null;
      await app.tap(find.widgetWithText(AppButton, en.tryAgain).first);
      expect(mails, findsNWidgets(2));
    });

    testWidgets('whose account is removed', (tester) async {
      final app = await openPerson(tester);
      await app.openChat('signal');
      final page = tester.state(find.byType(AppTimelineView));
      await app.mail!.removeAccount('one');
      await app.settle();
      expect(mails, findsNothing);
      expect(messages, findsNWidgets(2));
      expect(tester.state(find.byType(AppTimelineView)), same(page));
      expect(tester.takeException(), isNull);
    });
  });

  group('a mail stands there whole from its first frame on', () {
    final long = List.generate(30, (i) => 'Line $i of a long mail.').join('\n');

    setUp(() {
      // As fast as an isolate at its best.
      otherMailReader = (raw, known) async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        return viewContent(raw, [...known]);
      };
    });
    tearDown(() => otherMailReader = null);

    /// In each frame: no mail whose words are still to come.
    Future<void> looks(AppTester app, {required int count}) async {
      final tester = app.tester;
      var seen = 0;
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        for (final card in tester.widgetList<AppMailCard>(
          find.byType(AppMailCard),
        )) {
          seen++;
          expect(card.preview, isNull, reason: 'frame $i');
          expect(card.pieces, isNotEmpty, reason: 'frame $i');
        }
      }
      expect(seen, greaterThan(0));
      expect(app.shownIds, hasLength(count));
    }

    testWidgets('when the conversation opens, and when one comes', (
      tester,
    ) async {
      final app = await openPerson(
        tester,
        mails: [
          lenaWrote(30, text: long),
          lenaWrote(15),
        ],
      );
      app.content.read(openChatProvider.notifier).open('signal');
      await looks(app, count: 4);
      app.mail!.arrive(app.mail!.stored.first, lenaWrote(40, text: 'New'));
      expect(find.text('New'), findsNothing);
      await looks(app, count: 5);
      expect(find.textContaining('New', findRichText: true), findsWidgets);
    });

    testWidgets('in its own view', (tester) async {
      final app = await openPerson(
        tester,
        isJoined: false,
        mails: [
          lenaWrote(30, text: long),
          lenaWrote(15, isOwn: true),
        ],
      );
      app.content.read(openChatProvider.notifier).open(lenaTalk);
      await looks(app, count: 2);
    });

    testWidgets('unless it takes long: then its words do not change', (
      tester,
    ) async {
      final gate = Completer<void>();
      otherMailReader = (raw, known) async {
        await gate.future;
        return viewContent(raw, [...known]);
      };
      final app = await openPerson(tester, mails: [lenaWrote(30)]);
      await app.openChat('signal');
      Text words() => tester.widget<Text>(
        find
            .descendant(of: mails, matching: find.textContaining('By mail 30'))
            .first,
      );
      final before = tester.getSize(mails);
      final style = words().style;
      expect(style?.fontSize, AppTextSizes.body);
      gate.complete();
      await app.settle();
      expect(tester.getSize(mails), before);
    });
  });

  testWidgets('separating ends it at once', (tester) async {
    final app = await openPerson(tester);
    await app.openChat('signal');
    await app.account.joins.separate(lenaThere);
    await app.settle();
    expect(mails, findsNothing);
    expect(
      tester.widget<AppTimelineView>(find.byType(AppTimelineView)).lanes,
      isNull,
    );
  });
}
