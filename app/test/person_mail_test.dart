// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A mail address is one more way to a person: one line in the list, and joined
// and separated like the chats.

import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/mail/mail_providers.dart';
import 'package:app/src/people/person_mail.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_mail.dart';
import 'support/person_mail.dart';

void main() {
  final en = AppLocalizationsEn();
  final line = find.byType(AppConversationTile);
  AppConversationTile tile(WidgetTester tester, [int i = 0]) =>
      tester.widgetList<AppConversationTile>(line).elementAt(i);

  testWidgets('is one line with the newest of both and all that is new', (
    tester,
  ) async {
    await openPerson(tester);
    expect(line, findsNWidgets(2));
    final one = tile(tester);
    expect(one.name, 'Lena Brandt');
    expect(one.preview, 'The hut: By mail 30');
    expect(one.unread, 3);
    expect(one.service, 'Signal, Mail');
    final avatar = tester.widget<AppAvatar>(
      find.descendant(of: line.first, matching: find.byType(AppAvatar)),
    );
    expect(avatar.service, ServiceLook.signal);
    expect(avatar.others, [ServiceLook.mail]);
  });

  testWidgets('a message that is newer stands in the line', (tester) async {
    await openPerson(tester, mailAt: const [1, 0]);
    expect(tile(tester).preview, 'From Signal 20');
  });

  testWidgets('nothing is joined by itself', (tester) async {
    final app = await openPerson(tester, isJoined: false);
    expect(line, findsNWidgets(3));
    expect(app.account.joins.now.all, isEmpty);
  });

  testWidgets('is joined from the chat after a question, and undone', (
    tester,
  ) async {
    final app = await openPerson(tester, isJoined: false);
    await app.openChat('signal');
    await app.run(AppAction.chatDetails);
    await app.tap(find.text(en.samePerson));
    final row = find.widgetWithText(AppPersonRow, '\u2068Lena Brandt\u2069');
    expect(find.text(en.likelyPeople), findsOneWidget);
    expect(find.textContaining(lenaMail), findsOneWidget);
    expect(find.textContaining(en.likePart), findsOneWidget);
    await app.tap(row);
    expect(find.text(en.joinMailText), findsOneWidget);
    expect(app.account.joins.now.all, isEmpty);
    await app.press(en.joinPerson);
    expect(app.account.joins.now.all.single.contacts, [
      lenaThere,
      mailContact(lenaMail),
    ]);
    expect(line, findsNWidgets(2));
    await app.run(AppAction.undo);
    expect(app.account.joins.now.all, isEmpty);
    expect(line, findsNWidgets(3));
  });

  testWidgets('is joined from the mail just as well', (tester) async {
    final app = await openPerson(tester, isJoined: false);
    await app.menuOf(line.first);
    await app.tap(find.text(en.samePerson).last);
    expect(
      find.text(en.samePersonMailText('\u2068Lena Brandt\u2069')),
      findsOne,
    );
    await app.tap(find.widgetWithText(AppPersonRow, 'Lena'));
    await app.press(en.joinPerson);
    expect(app.account.joins.now.all.single.contacts.first, lenaThere);
    expect(line, findsNWidgets(2));
  });

  testWidgets('a list, a service and somebody unclear are not offered', (
    tester,
  ) async {
    final app = await openPerson(
      tester,
      isJoined: false,
      others: [
        for (final (i, (address, kind)) in const [
          ('hut@lists.example.org', ConversationKind.list),
          ('no-reply@example.org', ConversationKind.person),
          ('news@example.org', ConversationKind.person),
          ('', ConversationKind.unclear),
          ('', ConversationKind.self),
        ].indexed)
          FakeMailTalk(
            'mail:one:x$i',
            address,
            kind: kind,
            mails: [FakeMailItem('x', time: start)],
          ),
        FakeMailTalk(
          'mail:one:left',
          'ben@shop.example.org',
          mails: [
            FakeMailItem(
              'x',
              time: start,
              ways: [
                const UnsubscribeByMail('leave@shop.example.org', subject: 'x'),
              ],
            ),
          ],
        ),
      ],
    );
    final content = app.content;
    expect(
      content
          .read(mailTalksProvider)
          .where(canJoinWithChat)
          .map((t) => t.address),
      [lenaMail],
    );
  });

  testWidgets('separating gives each part back as it was', (tester) async {
    final app = await openPerson(tester);
    await app.openChat('signal');
    await app.run(AppAction.chatDetails);
    await app.tap(find.text(en.samePerson));
    await app.tap(find.widgetWithText(AppButton, en.separatePerson).last);
    expect(app.account.joins.now.all, isEmpty);
    expect(app.content.read(listedMailProvider).single.unread, 1);
  });

  testWidgets('is read, muted, and kept at the top and the end as one', (
    tester,
  ) async {
    final app = await openPerson(tester);
    await app.openChat('ben');
    await app.menuOf(line.first);
    await app.tap(find.text(en.menuMarkRead));
    expect(tile(tester).unread, 0);
    expect(app.mail!.talks.single.unread, 0);

    await app.menuOf(line.first);
    await app.tap(find.text(en.menuPinChat));
    expect(find.byType(AppPinnedTile), findsOneWidget);
    expect(line, findsOneWidget);
    await app.menuOf(find.byType(AppPinnedTile));
    await app.tap(find.text(en.menuEndChat));
    expect(app.content.read(keptRowsProvider(KeptPlace.end)), hasLength(1));
    expect(app.content.read(keptRowsProvider(KeptPlace.top)), isEmpty);
  });

  testWidgets('a mail that was at the top keeps the person there', (
    tester,
  ) async {
    final app = await openPerson(tester, mailPin: 3);
    expect(find.byType(AppPinnedTile), findsOneWidget);
    await app.menuOf(find.byType(AppPinnedTile));
    await app.tap(find.text(en.menuUnpinChat));
    expect(find.byType(AppPinnedTile), findsNothing);
    expect(line, findsNWidgets(2));
    await app.run(AppAction.undo);
    expect(find.byType(AppPinnedTile), findsOneWidget);
  });

  testWidgets('a mail of somebody who is muted tells nobody', (tester) async {
    final app = await openPerson(tester);
    await app.openChat('ben');
    final talk = app.mail!.stored.first;
    Future<int> shownAfter(int minute) async {
      final before = app.notices.shown.length;
      app.mail!.arrive(
        talk,
        FakeMailItem('news $minute', isUnread: true, time: DateTime.now()),
      );
      await tester.pump(NoticeKeeper.pause);
      await app.settle();
      return app.notices.shown.length - before;
    }

    expect(await shownAfter(50), 1);
    await app.menuOf(line.first);
    await app.tap(find.text(en.menuMute));
    expect(await shownAfter(51), 0);
    // Only what the account still says of the chat itself.
    expect(tile(tester).unread, 2);
  });

  testWidgets('is found by the address, once', (tester) async {
    final app = await openPerson(tester);
    await app.run(AppAction.searchList);
    await tester.enterText(find.byType(AppTextInput).first, 'lena@example.net');
    await app.settle();
    expect(app.content.read(shownChatsProvider).single.id, 'signal');
    expect(line, findsOneWidget);
  });

  testWidgets('an address that is older than the list is in the line', (
    tester,
  ) async {
    final app = await openPerson(tester, mailIsOld: true, moreChats: 40);
    expect(app.mail!.talks, isEmpty);
    expect(app.content.read(personMailsProvider), hasLength(1));
    expect(tile(tester).service, 'Signal, Mail');
  });

  testWidgets('a removed mail account leaves the chat, and the join holds', (
    tester,
  ) async {
    final app = await openPerson(tester);
    await app.mail!.removeAccount('one');
    await app.settle();
    expect(line, findsNWidgets(2));
    expect(tile(tester).service, 'Signal');
    expect(app.account.joins.now.all, hasLength(1));
  });
}
