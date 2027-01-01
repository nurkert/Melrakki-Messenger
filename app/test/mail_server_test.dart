// SPDX-License-Identifier: AGPL-3.0-or-later
//
// The screens with the real mail below them, a real vault and real servers:
//   sh tool/with_mail_server.sh sh -c 'cd app && flutter test test/mail_server_test.dart'
// The whole way once. Each part of it has more tests in mail_hands.

import 'package:app/src/mail/mail_tile.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/mail_hands.dart';

void main() {
  testWidgets(
    'an account is added, mails come, are answered and put away',
    (tester) async {
      final hands = await MailHands.open(tester);
      final ben = someone('ben');
      await hands.bring([
        letter(
          from: 'Ben Brandt <$ben>',
          to: hands.me,
          subject: 'The hut',
          body: 'Who brings the cheese?',
        ),
      ]);

      // The account, with servers that nobody knows.
      await hands.openAccounts();
      await hands.typeAccount(word: 'wrong');
      await hands.shows('Address or password is wrong');
      await hands.press(find.bySemanticsLabel('Back').last);
      await hands.typeAccount(word: password);
      await hands.isConnected();
      await hands.app.picture('mail-real-account');
      await hands.closeDialogs();

      // The mail is there as a conversation.
      await hands.openTalk('Ben Brandt');
      await hands.shows('Who brings the cheese?');

      // An answer, which Ben gets in the same thread.
      await hands.pressText('Answer');
      await hands.send('I bring it, Käse und alles');
      await hands.comes(
        'it has gone',
        () =>
            hands.cards.length == 2 &&
            hands.cards.every((card) => !card.isPending),
      );
      await hands.comes(
        'the mail at Ben',
        () async => (await hands.subjectsIn('INBOX', user: ben)).length == 1,
      );
      final got = await hands.elsewhere(
        user: ben,
        (program) => program.whole(1),
      );
      expect(got, contains('Subject: Re: The hut'));
      expect(got.toLowerCase(), contains('in-reply-to:'));
      expect(find.text('Not sent'), findsNothing);
      await hands.app.picture('mail-real-conversation');

      // The copy for Anna herself, which the app puts there.
      await hands.comes(
        'the copy',
        () async => (await hands.subjectsIn('Sent')).length == 1,
      );

      // Closed and opened again, everything is where it was.
      await hands.lock();
      await hands.unlock();
      await hands.comes('both mails', () => hands.cards.length == 2);

      // Ben answers, and the same conversation has it.
      await hands.arrives(
        letter(
          from: 'Ben Brandt <$ben>',
          to: hands.me,
          subject: 'Re: The hut',
          body: 'Wonderful',
        ),
      );
      await hands.comes('the third', () => hands.cards.length == 3);
      expect(find.byType(MailTile), findsOneWidget);

      // All of it goes to the trash, on the server too.
      await hands.inMenu('Ben Brandt', 'Move to trash');
      await hands.comes('no row', () => hands.rows.isEmpty);
      await hands.comes(
        'all in the trash',
        () async => (await hands.subjectsIn('Trash')).length == 3,
      );
      expect(await hands.subjectsIn('INBOX'), isEmpty);
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
