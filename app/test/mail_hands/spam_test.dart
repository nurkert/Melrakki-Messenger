// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Spam and the other folders, with real servers:
//   sh tool/with_mail_server.sh sh -c 'cd app && flutter test test/mail_hands'

import 'package:app/src/mail/mail_folders_dialog.dart';
import 'package:app/src/mail/mail_reading.dart';
import 'package:app_core/app_core.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/mail_hands.dart';

void main() {
  testWidgets(
    'what another program calls spam or deletes for good leaves the list, and '
    'stays away',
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
      await hands.elsewhere((program) async {
        final ben = (await program.mails()).firstWhere(
          (mail) => mail.subject == 'From Ben',
        );
        await program.move([ben.uid], 'Junk');
      });
      await hands.comes('no Ben', () => '${hands.names}' == '[Lea, Mira]');
      await hands.elsewhere((program) async {
        final mira = (await program.mails()).firstWhere(
          (mail) => mail.subject == 'From Mira',
        );
        await program.ask('SELECT "INBOX"');
        await program.ask('UID STORE ${mira.uid} +FLAGS (\\Deleted)');
        await program.ask('UID EXPUNGE ${mira.uid}');
      });
      await hands.comes('no Mira', () => '${hands.names}' == '[Lea]');

      // What comes back is there again.
      await hands.elsewhere((program) async {
        final [ben] = await program.mails('Junk');
        await program.move([ben.uid], 'INBOX', from: 'Junk');
      });
      await hands.comes('Ben again', () => hands.row('Ben') != null);
      await hands.restart();
      await hands.comes('the same two', () => hands.rows.length == 2);
      expect(hands.row('Mira'), isNull);
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets(
    'a conversation goes to spam and one mail of it comes back, and a look into '
    'a folder brings nothing between the chats',
    (tester) async {
      final hands = await MailHands.open(
        tester,
        undo: const Duration(milliseconds: 1),
      );
      await hands.bring([
        for (final number in ['One', 'Two'])
          letter(
            from: 'Ben Brandt <ben@example.net>',
            subject: number,
            body: 'Words $number',
          ),
        letter(from: 'Mira <mira@example.net>', subject: 'Tea', body: 'At 5'),
      ]);
      await hands.elsewhere((program) async {
        await program.ask('CREATE "Recipes"');
        await program.put(
          letter(from: 'Omar <omar@example.net>', subject: 'Soup', body: 'Hot'),
          folder: 'Recipes',
        );
      });
      await hands.addAccount();
      await hands.comes('both', () => hands.rows.length == 2);
      await hands.inMenu('Ben Brandt', 'Spam');
      await hands.shows('2 mails are in spam now');
      await hands.comes(
        'spam there',
        () async => (await hands.subjectsIn('Junk')).length == 2,
      );
      await hands.comes('one row', () => '${hands.names}' == '[Mira]');

      await hands.app.run(AppAction.openMailFolders);
      await hands.pressText('Recipes');
      await hands.shows('Soup');
      await hands.app.run(AppAction.goBack);
      await hands.app.settle();
      await hands.pressText('Spam');
      await hands.shows('ben@example.net');
      // With its first words, if they were loaded before.
      await hands.pressText(RegExp('^Two'));
      await hands.comes(
        'its words',
        () => find.byType(MailReading).evaluate().isNotEmpty,
      );
      await hands.shows('Words Two');
      await hands.shows('In spam. No pictures');
      await hands.pressText('Not spam');
      await hands.comes(
        'back there',
        () async =>
            '${await hands.subjectsIn('Junk')}' == '[One]' &&
            (await hands.subjectsIn('INBOX')).contains('Two'),
      );
      await hands.closeDialogs();
      expect(find.byType(MailFoldersDialog), findsNothing);
      await hands.comes('Ben is back', () => hands.row('Ben Brandt') != null);
      expect(hands.names.toSet(), {'Mira', 'Ben Brandt'});
      await hands.restart();
      await hands.comes('the same', () => hands.rows.length == 2);
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
