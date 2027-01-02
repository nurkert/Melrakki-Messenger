// SPDX-License-Identifier: AGPL-3.0-or-later
//
// How often the conversation with a person is built for what comes. It counts
// and measures no time.
import 'package:app/l10n/generated/app_localizations_en.dart';
import 'package:app/src/home/conversation_view.dart';
import 'package:app/src/home/message_view.dart';
import 'package:app/src/mail/mail_item_view.dart';
import 'package:app/src/mail/mail_providers.dart';
import 'package:app/src/shared/clock.dart';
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
  setUp(() {
    otherMailReader = (raw, known) async {
      await Future<void>.delayed(const Duration(milliseconds: 30));
      return viewContent(raw, [...known]);
    };
    // Each row says times as they are in this minute. With a new one all of them
    // are built, as they should.
    final now = DateTime.now();
    otherClock = () => now;
  });
  tearDown(() => otherMailReader = otherClock = null);

  late Map<Type, int> builds;
  late Set<String> rows;

  /// Counts what is built while [go] and the second after it run.
  Future<void> count(AppTester app, void Function() go) async {
    builds = {};
    rows = {};
    debugOnRebuildDirtyWidget = (element, _) {
      final widget = element.widget;
      builds[widget.runtimeType] = (builds[widget.runtimeType] ?? 0) + 1;
      if (widget is MessageView) rows.add(widget.row.message.key);
      if (widget is MailItemView) rows.add(widget.mail.id);
    };
    try {
      go();
      for (var i = 0; i < 60; i++) {
        await app.tester.pump(const Duration(milliseconds: 16));
      }
    } finally {
      debugOnRebuildDirtyWidget = null;
    }
  }

  testWidgets('a mail that comes builds it once, and no row that was there', (
    tester,
  ) async {
    final app = await openPerson(tester, size: phone, onMatrix: const [25, 12]);
    await app.openChat('signal');
    await app.settle();
    final talk = app.mail!.stored.first;
    for (final isUnread in [true, false]) {
      final mail = lenaWrote(isUnread ? 40 : 41, isUnread: isUnread);
      await count(app, () => app.mail!.arrive(talk, mail));
      expect(find.textContaining('By mail ${isUnread ? 40 : 41}'), findsOne);
      expect(mail.isUnread, isFalse);
      expect(builds[ConversationView], 1);
      expect(rows, {mail.id});
      // Nothing is built when it has been read, so the way back to unread is
      // there from the beginning.
      final shown = tester.widget<MailItemView>(
        find.byWidgetPredicate(
          (w) => w is MailItemView && w.mail.id == mail.id,
        ),
      );
      expect(
        shown.ways.map((way) => way.$1),
        contains(AppLocalizationsEn().menuMarkUnread),
      );
    }
    // Read elsewhere, or filed anew: nobody sees a difference.
    await count(app, app.mail!.tell);
    expect(builds[ConversationView], isNull);
  });

  testWidgets('a message builds no mail and no message of another way', (
    tester,
  ) async {
    final app = await openPerson(tester, size: phone, onMatrix: const [25, 12]);
    await app.openChat('signal');
    await app.settle();
    final came = message('New', sender: lenaThere, time: at(50));
    await count(app, () => app.account.timelines['signal']!.receive(came));
    expect(find.textContaining('New'), findsWidgets);
    expect(builds[MailItemView], isNull);
    final there = {
      for (final m in app.account.timelines['matrix']!.state.messages) m.key,
    };
    expect(rows.intersection(there), isEmpty);
    expect(rows, contains(came.key));
  });

  testWidgets('somebody who reads on builds only the rows that change', (
    tester,
  ) async {
    Message own(int i, {bool isRead = false}) => Message(
      id: 'own$i',
      senderId: anna,
      senderName: 'Anna',
      content: TextContent('Mine $i'),
      protection: Protection.confirmed,
      delivery: Delivery.sent,
      time: at(40 + i),
      readBy: [
        if (isRead) ReadReceipt(const Person(lenaThere, 'Lena'), at(50)),
      ],
    );
    final first = [for (var i = 5; i >= 0; i--) own(i, isRead: i == 1)];
    final app = await openPerson(
      tester,
      size: phone,
      onMatrix: const [25, 12],
      messages: first,
    );
    await app.openChat('signal');
    await app.settle();
    // The picture goes, the check marks up to it go, and it is there.
    await count(
      app,
      () => app.account.timelines['signal']!.messages = [
        for (final (i, one) in first.indexed)
          if (i == 2) own(3, isRead: true) else if (i == 4) own(1) else one,
      ],
    );
    expect(rows, {'own1', 'own2', 'own3'});
  });

  testWidgets('what changes is drawn, and its neighbours stay', (tester) async {
    final app = await openPerson(tester, size: phone);
    await app.openChat('signal');
    await app.settle();
    final [newest, _] = app.mail!.stored.first.mails;
    await count(app, () {
      newest.mark = SenderMark.notConfirmed;
      app.mail!.tell();
    });
    expect(rows, {newest.id});
    expect(
      tester
          .widget<MailItemView>(
            find.byWidgetPredicate(
              (w) => w is MailItemView && w.mail.id == newest.id,
            ),
          )
          .mail
          .mark,
      SenderMark.notConfirmed,
    );
  });

  testWidgets('a row that stays says and answers what its mail is now', (
    tester,
  ) async {
    final en = AppLocalizationsEn();
    const work = 'anna@work.example';
    final app = await openPerson(
      tester,
      size: phone,
      before: (app) => app.mail!.accounts = const [
        OwnMailAccount(
          id: 'one',
          address: ownMail,
          state: MailAccountState.online,
          aliases: [OwnMailAddress(id: 'a', address: work)],
        ),
      ],
    );
    await app.openChat('signal');
    await app.settle();
    final [newest, _] = app.mail!.stored.first.mails;
    expect(find.text(en.mailForwarded), findsNothing);
    newest.isForwarded = true;
    app.mail!.tell();
    await app.settle();
    expect(find.text(en.mailForwarded), findsOneWidget);
    newest
      ..answersTo = const MailContact('lena@other.example')
      ..to = const [MailContact(work)];
    app.mail!.tell();
    await app.settle();
    // By the way that the row itself has.
    final row = tester.widget<MailItemView>(
      find
          .byWidgetPredicate(
            (w) => w is MailItemView && w.mail.subject == newest.subject,
          )
          .last,
    );
    row.ways.firstWhere((way) => way.$1 == en.mailAnswerThis).$3();
    await app.settle();
    final bar = tester.widget<AppMailBar>(find.byType(AppMailBar));
    expect(bar.to, contains('lena@other.example'));
    expect(bar.from, contains(work));
  });

  testWidgets('while somebody reads further up, what is new is counted', (
    tester,
  ) async {
    final app = await openPerson(
      tester,
      size: phone,
      chatAt: [for (var i = 60; i > 20; i--) i],
      mails: [lenaWrote(30), lenaWrote(15)],
    );
    await app.openChat('signal');
    await app.settle();
    await tester.drag(find.byType(AppTimelineView), const Offset(0, 400));
    await app.settle();
    int mails() => tester
        .widget<AppLaneTabs>(find.byType(AppLaneTabs))
        .tabs
        .singleWhere((tab) => tab.id == lenaTalk)
        .count;
    expect(mails(), 0);
    app.mail!.arrive(app.mail!.stored.first, lenaWrote(70, isUnread: true));
    await app.settle();
    expect(mails(), 1);
    await app.tap(find.textContaining('new message'));
    await app.settle();
    expect(mails(), 0);
  });
}
