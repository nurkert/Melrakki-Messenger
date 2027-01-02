// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What a mail may do in the conversation with a person while nobody has
// confirmed that they wrote it: PLAN, section 4, "Who really sent it".
import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/mail/mail_item_view.dart';
import 'package:app/src/mail/mail_talk_view.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/app_tester.dart';
import 'support/fake_mail.dart';
import 'support/person_mail.dart';

void main() {
  final en = AppLocalizationsEn();
  final line = find.byType(AppConversationTile);
  final mails = find.byType(MailItemView);
  Finder inMail(String text) => find.descendant(
    of: mails,
    matching: find.textContaining(text, findRichText: true),
  );
  final field = find.descendant(
    of: find.byType(AppComposer),
    matching: find.byType(EditableText),
  );
  AppConversationTile tile(WidgetTester tester) =>
      tester.widget<AppConversationTile>(line.first);

  for (final (mark, words) in [
    (SenderMark.notConfirmed, en.mailNotConfirmed),
    (SenderMark.notChecked, en.mailNotChecked),
  ]) {
    testWidgets('each mail says in words that it is ${mark.name}', (
      tester,
    ) async {
      final app = await openPerson(
        tester,
        // Three in one block: the address stands only above the first.
        mails: [
          for (final minute in [33, 32, 31]) lenaWrote(minute, mark: mark),
          lenaWrote(15),
        ],
      );
      // The list does not pass it off as words of the person either.
      expect(tile(tester).preview, startsWith('$words · '));
      await app.openChat('signal');
      expect(find.byType(AppMailOrigin), findsNWidgets(2));
      expect(inMail(words), findsNWidgets(3));
      // For a screen reader with each of them.
      expect([
        for (final one in tester.widgetList<MailItemView>(mails))
          one.label.contains(words),
      ], unorderedEquals([true, true, true, false]));
    });
  }

  FakeMailTalk unclear(List<FakeMailItem> all) => FakeMailTalk(
    'mail:one:unclear',
    '',
    kind: ConversationKind.unclear,
    mails: all,
  );
  FakeMailItem forged(int minute) => FakeMailItem(
    'Send me the money',
    subject: 'Urgent',
    time: at(minute),
    isUnread: true,
    from: const MailContact(lenaMail, 'Lena Brandt'),
    mark: SenderMark.isFalse,
  );

  testWidgets('a false one is nowhere with the person, and can be found', (
    tester,
  ) async {
    final app = await openPerson(
      tester,
      others: [
        unclear([
          for (var i = 0; i < 30; i++)
            FakeMailItem('other $i', time: at(200 - i)),
          forged(50),
        ]),
      ],
    );
    final lena = find.widgetWithText(AppConversationTile, 'Lena Brandt');
    final row = tester.widget<AppConversationTile>(lena);
    expect(row.preview, 'The hut: By mail 30');
    expect(row.unread, 3);
    await app.openChat('signal');
    expect(mails, findsNWidgets(2));
    expect(inMail('money'), findsNothing);
    await app.run(AppAction.chatDetails);
    await app.tap(find.text(en.falseMails(1)));
    expect(app.content.read(openChatProvider), 'mail:one:unclear');
    expect(find.byType(MailTalkView), findsOneWidget);
    final card = inMail('money').hitTestable();
    expect(card, findsOneWidget);
    expect(inMail(en.mailIsFalse), findsOneWidget);
  });

  testWidgets('without a false one nothing is said of it', (tester) async {
    final app = await openPerson(tester);
    await app.openChat('signal');
    await app.run(AppAction.chatDetails);
    expect(find.textContaining('false sender'), findsNothing);
  });

  for (final (what, change) in <(String, void Function(FakeMailItem))>[
    ('false', (mail) => mail.mark = SenderMark.isFalse),
    ('spam', (mail) => mail.isSpam = true),
  ]) {
    testWidgets('one that turns out to be $what goes, and comes back', (
      tester,
    ) async {
      final late = lenaWrote(40, text: 'The late one', isUnread: true);
      final app = await openPerson(
        tester,
        chatAt: [for (var i = 60; i > 20; i--) i],
        mails: [late, lenaWrote(12)],
        size: phone,
      );
      await app.openChat('signal');
      // It is new, so the conversation begins with it.
      expect(inMail('The late one'), findsOneWidget);
      double middle(String text) => tester
          .getRect(
            find.descendant(
              of: find.byType(AppTimelineView),
              matching: find.textContaining(text, findRichText: true),
            ),
          )
          .top;
      final at = tester.getRect(mails.first);
      // The neighbour below it stays, whichever way the mail goes.
      final near = at.center.dy < phone.height / 2 ? 41 : 39;
      final before = middle('From Signal $near');
      change(late);
      app.mail!.tell();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(inMail('The late one'), findsNothing);
      expect(middle('From Signal $near'), closeTo(before, 1));
      late
        ..mark = SenderMark.none
        ..isSpam = false;
      app.mail!.tell();
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      expect(inMail('The late one'), findsOneWidget);
      expect(middle('From Signal $near'), closeTo(before, 1));
    });

    testWidgets('a $what one is no number in the line', (tester) async {
      final bad = lenaWrote(40, isUnread: true);
      final app = await openPerson(tester, mails: [bad, lenaWrote(15)]);
      expect(tile(tester).unread, 3);
      change(bad);
      app.mail!.tell();
      await app.settle();
      expect(tile(tester).unread, 2);
    });

    testWidgets('a $what one gives the line nothing and is never answered', (
      tester,
    ) async {
      final bad = lenaWrote(40, text: 'The bad one', isUnread: true);
      final app = await openPerson(
        tester,
        mails: [bad, lenaWrote(15)],
        hasTabs: false,
      );
      expect(tile(tester).preview, contains('The bad one'));
      await app.openChat('signal');
      await app.menuOf(inMail('The bad one'));
      await app.tap(find.text(en.mailAnswerThis));
      await tester.enterText(field, 'Here it is');
      await app.settle();
      bad.isUnread = true;
      change(bad);
      app.mail!.tell();
      await app.settle();
      // The line goes by what is left.
      expect(tile(tester).preview, 'From Signal 20');
      // The text stays, and goes nowhere before the user has chosen again.
      expect(find.text(en.mailAnswerGone), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(app.mail!.stored.first.mails.where((one) => one.isOwn), isEmpty);
      expect(tester.widget<EditableText>(field).controller.text, 'Here it is');
      await app.tap(find.text(en.mailAgree('\u2068$lenaMail\u2069')));
      expect(find.text(en.mailAnswerGone), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await app.settle();
      expect(
        app.mail!.stored.first.mails.where((one) => one.isOwn),
        hasLength(1),
      );
    });
  }

  testWidgets('a false one is no news', (tester) async {
    final app = await openPerson(tester);
    await app.openChat('ben');
    final before = app.notices.shown.length;
    app.mail!.arrive(
      app.mail!.stored.first,
      FakeMailItem(
        'x',
        time: DateTime.now(),
        isUnread: true,
        mark: SenderMark.isFalse,
      ),
    );
    await tester.pump(NoticeKeeper.pause);
    await app.settle();
    expect(app.notices.shown, hasLength(before));
  });

  for (final (mark, to, isSaid) in [
    // The same house, as a forger at a large company would have it.
    (SenderMark.notConfirmed, 'lena.b@example.net', true),
    (SenderMark.notChecked, 'lena.b@example.net', true),
    (SenderMark.none, 'lena.b@example.net', false),
    (SenderMark.none, 'lena@other.example.org', true),
    (SenderMark.notConfirmed, lenaMail, false),
  ]) {
    testWidgets('${mark.name}: an answer to $to says its address', (
      tester,
    ) async {
      final app = await openPerson(
        tester,
        hasTabs: false,
        mails: [
          FakeMailItem(
            'Write me there',
            time: at(30),
            mark: mark,
            answersTo: MailContact(to, 'Lena'),
          ),
        ],
      );
      await app.openChat(lenaTalk);
      await tester.enterText(field, 'Yes');
      await app.settle();
      expect(find.text(en.mailTo('\u2068$to\u2069')), findsOneWidget);
      expect(
        find.text(en.mailAnswerOther),
        isSaid ? findsOneWidget : findsNothing,
      );
    });
  }
}
