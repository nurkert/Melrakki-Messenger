// SPDX-License-Identifier: AGPL-3.0-or-later
//
// A conversation by mail with somebody who answers, with real servers:
//   sh tool/with_mail_server.sh sh -c 'cd app && flutter test test/mail_hands'

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/mail_hands.dart';

void main() {
  testWidgets(
    'an answer goes out in its thread, and what comes meanwhile does not '
    'disturb it',
    (tester) async {
      final hands = await MailHands.open(tester);
      final ben = someone('ben'), mira = someone('mira');
      final first = newId();
      await hands.bring([
        letter(
          from: 'Ben Brandt <$ben>',
          to: '${hands.me}, Mira <$mira>',
          subject: 'The hut',
          body: 'Who brings the cheese?',
          id: first,
        ),
      ]);
      await hands.addAccount();
      await hands.openTalk('Ben Brandt');
      await hands.shows('Who brings the cheese?');
      expect(hands.composer, findsNothing, reason: 'most mail is only read');
      await hands.pressText('Answer');
      await tester.enterText(hands.composer, 'I bring it, Käse und alles');
      await hands.app.settle();

      // From another program of Ben, while the answer is being written.
      await hands.bring([
        letter(
          from: 'Ben Brandt <$ben>',
          to: hands.me,
          subject: 'Something else',
          body: 'Do you have my key?',
        ),
      ]);
      await hands.shows('Do you have my key?');
      AppMailBar bar() => tester.widget(find.byType(AppMailBar));
      expect(bar().subject, 'The hut');
      expect(hands.typed, 'I bring it, Käse und alles');
      await hands.pressText('To all');
      await tester.tap(hands.composer);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await hands.comes('the field is empty', () => hands.typed.isEmpty);
      await hands.comes(
        'it has gone',
        () =>
            hands.cards.length == 3 &&
            hands.cards.every((card) => !card.isPending),
      );
      expect(find.text('Not sent'), findsNothing);

      for (final user in [ben, mira]) {
        await hands.comes(
          'the mail at $user',
          () async => (await hands.subjectsIn('INBOX', user: user)).isNotEmpty,
        );
        final got = await hands.elsewhere(
          user: user,
          (program) => program.whole(1),
        );
        expect(got, contains('Subject: Re: The hut'));
        expect(got, contains('In-Reply-To: <$first>'));
      }
      await hands.comes(
        'one copy for Anna',
        () async => (await hands.subjectsIn('Sent')).length == 1,
      );

      // Ben answers that. It comes below, in the same conversation.
      await hands.arrives(
        letter(
          from: 'Ben Brandt <$ben>',
          to: hands.me,
          subject: 'Re: The hut',
          body: 'Wonderful!',
          answers: first,
        ),
      );
      await hands.shows('Wonderful!');
      expect(hands.names, ['Ben Brandt']);
      expect(hands.cards, hasLength(4));
      await hands.comes(
        'its words in the list',
        () => hands.row('Ben Brandt')!.preview == 'Re: The hut: Wonderful!',
      );
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets(
    'what was sent comes back with a press, and nobody gets it',
    (tester) async {
      // Longer than the test can take.
      final hands = await MailHands.open(
        tester,
        undo: const Duration(hours: 1),
      );
      final ben = someone('ben');
      await hands.bring([
        letter(from: 'Ben <$ben>', subject: 'The hut', body: 'Who comes?'),
      ]);
      await hands.addAccount();
      await hands.openTalk('Ben');
      await hands.pressText('Answer');
      await hands.send('Me, and my seven cousins');
      await hands.shows('Goes out in a moment');
      expect(hands.cards, hasLength(2));
      await hands.pressText('Take back');
      await hands.comes('one card', () => hands.cards.length == 1);
      await hands.comes(
        'the text is back',
        () => hands.typed == 'Me, and my seven cousins',
      );
      // It is kept while the app is locked, and is no mail.
      await hands.lock();
      await hands.unlock();
      await hands.comes(
        'the text is still there',
        () =>
            hands.composer.evaluate().isNotEmpty &&
            hands.typed == 'Me, and my seven cousins',
      );
      await hands.openAccounts();
      await hands.isConnected();
      await hands.closeDialogs();
      await hands.send('Only me');
      await hands.shows('Goes out in a moment');
      // The lock waits for nobody, so what waits only to be taken back goes.
      await hands.lock();
      await hands.unlock();
      await hands.comes(
        'the mail at Ben',
        () async => (await hands.subjectsIn('INBOX', user: ben)).length == 1,
      );
      final got = await hands.elsewhere(
        user: ben,
        (program) => program.whole(1),
      );
      expect(got, contains('Only me'));
      expect(got, isNot(contains('cousins')));
      await hands.hides('Goes out in a moment');
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets(
    'a mail that nobody takes says so, and can be given up',
    (tester) async {
      final hands = await MailHands.open(tester);
      await hands.addAccount();
      await hands.app.run(AppAction.newConversation);
      await hands.press(find.widgetWithText(AppRow, 'Write a mail'));
      await tester.enterText(field('To'), 'nobody@example.org');
      await tester.enterText(field('Subject'), 'Lost');
      await tester.enterText(field('Text'), 'Is anybody there?');
      await hands.pressText('Send mail');
      await hands.shows('does not accept this recipient');
      await hands.comes(
        'the list says it too',
        () => hands.rows.single.preview.startsWith('Not sent'),
      );
      expect(await hands.subjectsIn('Sent'), isEmpty);
      await hands.pressText('Take back');
      await hands.comes('no conversation', () => hands.rows.isEmpty);
      await hands.comes(
        'the text is there to write on',
        () => find.text('Is anybody there?').evaluate().isNotEmpty,
      );
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets(
    'read and unread are the same here and on the server, for one mail and '
    'for all',
    (tester) async {
      final hands = await MailHands.open(tester);
      await hands.bring([
        for (var i = 1; i <= 22; i++)
          letter(
            from: 'Ben Brandt <ben@example.net>',
            subject: 'Number $i',
            body: 'Words $i',
          ),
        letter(from: 'Mira <mira@example.net>', subject: 'Tea', body: 'At 5'),
      ]);
      await hands.addAccount();
      int? unread() => hands.row('Ben Brandt')?.unread;
      await hands.comes('all of them', () => unread() == 22);
      // In the list, without opening it.
      await hands.inMenu('Ben Brandt', 'Mark as read');
      await hands.comes('none is unread', () => unread() == 0);
      await hands.comes(
        'each of them on the server',
        () async => await hands.seenThere() == 22,
      );
      expect(hands.row('Mira')!.unread, 1);

      // One of them, while it is open.
      await hands.openTalk('Ben Brandt');
      await hands.shows('Words 21');
      await hands.inMenuOf('Words 21', 'Mark as unread');
      await hands.comes('one is unread', () => unread() == 1);
      await hands.comes(
        'that one on the server',
        () async => await hands.seenThere() == 21,
      );
      final there = await hands.elsewhere((program) => program.mails());
      expect(
        [
          for (final mail in there)
            if (!mail.isSeen) mail.subject,
        ],
        ['Number 21', 'Tea'],
      );
      await hands.leaveTalk();
      expect(unread(), 1);

      // Another program reads it, and the badge goes.
      await hands.elsewhere(
        (program) => program.mark([
          for (final mail in there)
            if (!mail.isSeen) mail.uid,
        ], isSeen: true),
      );
      await hands.comes(
        'nothing is unread',
        () => hands.rows.every((row) => row.unread == 0),
      );

      // The whole conversation as unread, and read again by opening it.
      await hands.inMenu('Ben Brandt', 'Mark as unread');
      await hands.comes('one is unread again', () => unread() == 1);
      await hands.comes(
        'on the server too',
        () async => await hands.seenThere() == 22,
      );
      await hands.openTalk('Ben Brandt');
      await hands.comes('it is read', () => unread() == 0);
      await hands.comes(
        'all are read there',
        () async => await hands.seenThere() == 23,
      );
      // And what comes while it is open is read at once.
      await hands.arrives(
        letter(
          from: 'Ben Brandt <ben@example.net>',
          subject: 'Number 23',
          body: 'Words 23',
        ),
      );
      await hands.shows('Words 23');
      await hands.comes(
        'read there as well',
        () async => await hands.seenThere() == 24,
      );
      expect(unread(), 0);
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
