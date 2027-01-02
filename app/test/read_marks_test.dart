// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Who has read up to where stands beside the time, in each way for itself, and
// further up no own message says any more that it is out.
import 'package:app/src/chats/read_marks.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/chats/timeline_rows.dart';
import 'package:app/src/home/message_dialogs.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_account.dart';
import 'support/person_mail.dart';

void main() {
  /// The texts of the own messages that say they are out. [talk] is as it was
  /// written, the oldest first.
  Set<String> said(List<Message> talk, {Chat? chat, String? seenUpTo}) {
    final rows = [
      for (final one in talk.reversed)
        MessageRow(one, startsDay: false, isFirst: true, isLast: true),
    ];
    final keys = unreadOwn(rows, chat, seenUpTo: seenUpTo);
    return {
      for (final one in talk)
        if (keys.contains(one.key)) (one.content as TextContent).text,
    };
  }

  Message mine(String text, {String? thread, bool isRead = false}) => message(
    text,
    sender: anna,
    threadId: thread,
    readBy: [if (isRead) ReadReceipt(person(ben), at(50))],
  );

  group('an own message says that it is out', () {
    test('until somebody has read it or a later one', () {
      expect(said([mine('a'), mine('b')]), {'a', 'b'});
      expect(said([mine('a'), mine('b', isRead: true), mine('c')]), {'c'});
    });

    test('until somebody answers, who is not the bot of a bridge', () {
      final bridge = throughSignal();
      final direct = chat('signal', bridge: bridge);
      expect(said([mine('a'), message('b', sender: ben), mine('c')]), {'c'});
      expect(
        said([mine('a'), message('b', sender: bridge.bot.id)], chat: direct),
        {'a'},
      );
    });

    test('in each lane for itself', () {
      expect(
        said([
          mine('main'),
          mine('thread', thread: 't'),
          mine('read', thread: 't', isRead: true),
          mine('later', thread: 't'),
        ]),
        {'main', 'later'},
      );
    });

    test('not after the one that was seen in a lane alone', () {
      final talk = [mine('a'), mine('b'), mine('c')];
      expect(said(talk, seenUpTo: talk[1].id), {'c'});
    });
  });

  AppBubbleCorner corner(WidgetTester tester, String text) =>
      tester.widget<AppBubble>(find.widgetWithText(AppBubble, text)).corner;

  testWidgets('somebody who is here in several ways has a place in each', (
    tester,
  ) async {
    Message own(String text, int minute, {String? readBy}) => message(
      text,
      sender: anna,
      time: at(minute),
      readBy: [if (readBy != null) ReadReceipt(Person(readBy, 'L.'), at(50))],
    );
    final app = await openPerson(
      tester,
      onMatrix: const [12],
      messages: [
        own('signal new', 40),
        own('signal read', 30, readBy: lenaThere),
        own('signal old', 20),
      ],
      mails: [lenaWrote(35, text: 'my mail', isOwn: true)],
      before: (app) => app.account.timelines['matrix'] = FakeTimeline([
        own('matrix new', 39),
        own('matrix read', 25, readBy: lenaHere),
      ]),
    );
    await app.openChat('signal');
    await app.settle();
    final colors = AppTheme.of(tester.element(find.byType(AppReaders).first))
        .colors;
    for (final (text, edge) in [
      ('signal read', colors.signal),
      ('matrix read', colors.matrix),
    ]) {
      final reader = corner(tester, text).readers!.people.single;
      expect(reader.edge, edge, reason: text);
      // As at the top, and not as a service calls them.
      expect(reader.name, 'Lena Brandt');
    }
    expect(find.byType(AppReaders), findsNWidgets(2));
    for (final text in ['signal new', 'matrix new']) {
      expect(corner(tester, text).sign, AppBubbleSign.sent, reason: text);
    }
    // Further up nothing is said, and of a mail nobody knows.
    expect(corner(tester, 'signal old').sign, isNull);
    expect(
      tester.widget<AppMailCard>(find.byType(AppMailCard)).corner.sign,
      isNull,
    );
    // Who and when, without changing the way in which one writes.
    await app.tap(
      find.descendant(
        of: find.widgetWithText(AppBubble, 'matrix read'),
        matching: find.byType(AppReaders),
      ),
    );
    expect(find.byType(MessageDetailsDialog), findsOneWidget);
    expect(find.text('Read up to here'), findsOneWidget);
    expect(app.content.read(openChatProvider), 'signal');
  });
}
