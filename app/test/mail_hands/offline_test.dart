// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Mail without a connection, across a lock and a restart, with real servers
// behind a line that the test cuts:
//   sh tool/with_mail_server.sh sh -c 'cd app && flutter test test/mail_hands'

import 'package:app_ui/app_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/mail_hands.dart';

void main() {
  testWidgets(
    'what is done without a connection goes out once it is back, also after a '
    'restart',
    (tester) async {
      final hands = await MailHands.open(tester);
      final ben = someone('ben');
      final (incoming, outgoing) = await hands.real(
        () async => (await Line.open('imaps'), await Line.open('smtps')),
      );
      await hands.bring([
        letter(from: 'Ben <$ben>', subject: 'The hut', body: 'Who comes?'),
        letter(from: 'Mira <mira@example.net>', subject: 'Tea', body: 'At 5'),
        letter(from: 'Lea <lea@example.net>', subject: 'Old', body: 'Bye'),
      ]);
      await hands.addAccount(incoming: incoming.port, outgoing: outgoing.port);
      await hands.comes(
        'all with their words',
        () =>
            hands.rows.length == 3 &&
            hands.rows.every((row) => row.preview.contains(': ')),
      );
      Future<void> cut() => hands.real(() async {
        await incoming.cut();
        await outgoing.cut();
      });
      Future<void> mend() => hands.real(() async {
        await incoming.mend();
        await outgoing.mend();
      });

      await cut();
      await hands.openAccounts();
      await hands.shows('No connection. It tries again by itself.');
      await hands.closeDialogs();

      // Everything is there and everything can be done.
      await hands.openTalk('Ben');
      await hands.shows('Who comes?');
      await hands.pressText('Answer');
      await hands.send('Me, by sledge');
      await hands.shows('Waits for a connection');
      await hands.leaveTalk();
      await hands.inMenu('Mira', 'Mark as read');
      await hands.comes('Mira is read', () => hands.row('Mira')!.unread == 0);
      await hands.inMenu('Lea', 'Move to trash');
      await hands.comes('Lea is gone', () => hands.row('Lea') == null);
      // The servers have heard of nothing.
      expect(await hands.subjectsIn('INBOX', user: ben), isEmpty);
      expect(await hands.seenThere(), 0);
      expect(await hands.subjectsIn('INBOX'), hasLength(3));
      // Meanwhile somebody writes.
      await hands.arrives(
        letter(from: 'Omar <omar@example.net>', subject: 'Snow', body: 'Lots'),
      );

      await hands.restart();
      await hands.comes('two rows', () => hands.rows.length == 2);
      expect(hands.row('Lea'), isNull);
      expect(hands.row('Mira')!.unread, 0);
      await hands.openTalk('Ben');
      await hands.shows('Me, by sledge');
      await hands.shows('Waits for a connection');

      await mend();
      await hands.comes('the new one', () => hands.row('Omar') != null);
      await hands.comes(
        'the answer at Ben',
        () async => (await hands.subjectsIn('INBOX', user: ben)).length == 1,
      );
      await hands.hides('Waits for a connection');
      await hands.comes(
        'Ben and Mira are read there',
        () async => await hands.seenThere() == 2,
      );
      await hands.comes(
        'Lea in the trash there',
        () async => '${await hands.subjectsIn('Trash')}' == '[Old]',
      );
      await hands.comes(
        'one copy of the answer',
        () async => (await hands.subjectsIn('Sent')).length == 1,
      );
      expect(hands.cards.where((card) => card.isPending), isEmpty);
      expect(await hands.subjectsIn('INBOX', user: ben), ['Re: The hut']);

      // The same with a lock in the middle.
      await cut();
      await hands.inMenu('Omar', 'Move to trash');
      await hands.comes('Omar is gone', () => hands.row('Omar') == null);
      await hands.lock();
      expect(said('Lots'), findsNothing);
      await mend();
      await hands.unlock();
      await hands.comes(
        'Omar in the trash there',
        () async => (await hands.subjectsIn('Trash')).contains('Snow'),
      );
      expect(hands.row('Omar'), isNull);
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets(
    'a password that no longer works says so once, and the right one goes on',
    (tester) async {
      final hands = await MailHands.open(tester);
      final line = await hands.real(() => Line.open('imaps'));
      await hands.bring([
        letter(from: 'Ben <ben@example.net>', subject: 'One', body: 'Hi'),
      ]);
      await hands.addAccount(incoming: line.port);
      await hands.comes('Ben', () => hands.row('Ben') != null);
      await hands.real(line.refuse);
      await hands.openAccounts();
      await hands.shows('does not accept address and password');
      await hands.pressText(hands.me);
      await hands.pressText('Enter the password again');
      await tester.enterText(field('Password'), 'wrong');
      await hands.pressText('Sign in');
      await hands.comes(
        'said again',
        () => find.byType(AppNotice).hitTestable().evaluate().isNotEmpty,
      );
      await hands.arrives(
        letter(from: 'Ben <ben@example.net>', subject: 'Two', body: 'Ho'),
      );
      await hands.real(line.mend);
      await tester.enterText(field('Password'), password);
      await hands.pressText('Sign in');
      await hands.comes(
        'it is connected',
        () => words('Connected').hitTestable().evaluate().isNotEmpty,
      );
      await hands.closeDialogs();
      await hands.comes('the second', () => hands.row('Ben')!.unread == 2);
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
