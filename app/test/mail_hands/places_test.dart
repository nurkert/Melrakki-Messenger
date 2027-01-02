// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Where mails and conversations are put, with real servers:
//   sh tool/with_mail_server.sh sh -c 'cd app && flutter test test/mail_hands'

import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/mail_hands.dart';

void main() {
  for (final isLate in [false, true]) {
    testWidgets(
      'what is archived or in the trash comes back with a press, '
      '${isLate ? 'also from the server' : 'before the server hears of it'}',
      (tester) async {
        final hands = await MailHands.open(
          tester,
          undo: isLate
              ? const Duration(milliseconds: 1)
              : const Duration(hours: 1),
        );
        await hands.bring([
          for (var i = 1; i <= 3; i++)
            letter(
              from: 'Ben Brandt <ben@example.net>',
              subject: 'Number $i',
              body: 'Words $i',
            ),
          letter(from: 'Mira <mira@example.net>', subject: 'Tea', body: 'At 5'),
        ]);
        await hands.addAccount();
        await hands.comes('both', () => hands.rows.length == 2);
        Future<int> count(String folder) async =>
            (await hands.subjectsIn(folder)).length;

        for (final (entry, folder, said) in [
          ('Archive', 'Archive', '3 mails archived'),
          ('Move to trash', 'Trash', '3 mails moved to the trash'),
        ]) {
          await hands.inMenu('Ben Brandt', entry);
          await hands.shows(said);
          // What is archived leaves the inbox and stays a conversation.
          final isGone = folder == 'Trash';
          await hands.comes(
            isGone ? 'one row' : 'both rows',
            () =>
                '${hands.names}' == (isGone ? '[Mira]' : '[Mira, Ben Brandt]'),
          );
          if (isLate) {
            await hands.comes(
              'the server has moved them',
              () async => await count(folder) == 3 && await count('INBOX') == 1,
            );
          }
          await hands.pressText('Undo');
          await hands.comes('the row is back', () => hands.rows.length == 2);
          await hands.comes(
            'all are in the inbox',
            () async => await count(folder) == 0 && await count('INBOX') == 4,
          );
          expect(hands.names, ['Mira', 'Ben Brandt']);
        }

        // A single mail of a conversation that is open.
        await hands.openTalk('Ben Brandt');
        await hands.shows('Words 2');
        await hands.inMenuOf('Words 2', 'Move to trash');
        await hands.comes('two cards', () => hands.cards.length == 2);
        await hands.shows('1 mail moved to the trash');
        await hands.pressText('Undo');
        await hands.comes('three cards', () => hands.cards.length == 3);
        await hands.comes(
          'all are in the inbox again',
          () async => await count('Trash') == 0 && await count('INBOX') == 4,
        );
      },
      skip: noServers != null,
      timeout: const Timeout(Duration(minutes: 4)),
    );
  }

  testWidgets(
    'what is put away is away, here and for another program, and what another '
    'program puts away goes here',
    (tester) async {
      final hands = await MailHands.open(tester);
      await hands.bring([
        for (final name in ['Ben', 'Mira', 'Lea'])
          letter(
            from: '$name <${name.toLowerCase()}@example.net>',
            subject: 'From $name',
            body: 'Hello',
          ),
      ]);
      await hands.addAccount();
      await hands.comes('all', () => hands.rows.length == 3);
      await hands.inMenu('Ben', 'Archive');
      await hands.inMenu('Lea', 'Move to trash');
      await hands.comes(
        'each where it belongs',
        () async =>
            '${await hands.subjectsIn('Archive')}' == '[From Ben]' &&
            '${await hands.subjectsIn('Trash')}' == '[From Lea]' &&
            '${await hands.subjectsIn('INBOX')}' == '[From Mira]',
      );
      // What is archived is still a conversation, what is in the trash is not.
      await hands.comes('two rows', () => '${hands.names}' == '[Mira, Ben]');
      await hands.elsewhere((program) async {
        final [only] = await program.mails();
        await program.move([only.uid], 'Trash');
      });
      await hands.comes('one row', () => '${hands.names}' == '[Ben]');
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets(
    'conversations stay at the top and at the end where somebody has put them',
    (tester) async {
      final hands = await MailHands.open(tester);
      await hands.bring([
        for (final name in ['Ada', 'Ben', 'Lea', 'Mira', 'Omar'])
          letter(
            from: '$name <${name.toLowerCase()}@example.net>',
            subject: 'From $name',
            body: 'Hello',
          ),
      ]);
      await hands.addAccount();
      await hands.comes('all', () => hands.rows.length == 5);
      expect(hands.names, ['Omar', 'Mira', 'Lea', 'Ben', 'Ada']);
      await hands.inMenu('Ben', 'Keep at the top');
      await hands.comes(
        'Ben at the top',
        () => hands.row('Ben')!.place == KeptPlace.top,
      );
      await hands.inMenu('Ada', 'Keep at the top');
      await hands.comes(
        'Ada behind him, whose mail is newer',
        () => '${hands.names.take(2)}' == '(Ben, Ada)',
      );
      // At the top the newest mail comes first.
      await hands.arrives(
        letter(from: 'Ada <ada@example.net>', subject: 'More', body: 'Hi'),
      );
      await hands.comes(
        'Ada before him',
        () => '${hands.names.take(2)}' == '(Ada, Ben)',
      );
      // At the end the user makes the order.
      for (final name in ['Omar', 'Mira']) {
        await hands.inMenu(name, 'Keep at the end');
        await hands.comes(
          '$name at the end',
          () => hands.row(name)!.place == KeptPlace.end,
        );
      }
      await hands.inMenu('Mira', 'Move forward');
      const order = ['Ada', 'Ben', 'Lea', 'Mira', 'Omar'];
      await hands.comes('Mira first', () => '${hands.names}' == '$order');

      // There a new mail changes the number and not the place.
      await hands.arrives(
        letter(from: 'Omar <omar@example.net>', subject: 'More', body: 'Hi'),
      );
      await hands.comes('two', () => hands.row('Omar')!.unread == 2);
      expect(hands.names, order);
      await hands.restart();
      await hands.comes('the same order', () => '${hands.names}' == '$order');
      expect(hands.row('Omar')!.place, KeptPlace.end);

      await hands.inMenu('Omar', 'Remove from the end');
      await hands.comes(
        'Omar is the newest again',
        () => '${hands.names}' == '[Ada, Ben, Omar, Lea, Mira]',
      );
      await hands.inMenu('Ada', 'Remove from the top');
      await hands.comes(
        'Ada is an ordinary one again',
        () => '${hands.names}' == '[Ben, Omar, Ada, Lea, Mira]',
      );
      await hands.shows('No longer at the top');
      await hands.pressText('Undo');
      await hands.comes(
        'and back',
        () => '${hands.names}' == '[Ada, Ben, Omar, Lea, Mira]',
      );
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
