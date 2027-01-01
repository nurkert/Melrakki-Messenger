// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Which mails are one conversation, with real servers:
//   sh tool/with_mail_server.sh sh -c 'cd app && flutter test test/mail_hands'

import 'package:app_ui/app_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/mail_hands.dart';

void main() {
  testWidgets(
    'the addresses of a service are one, until somebody says otherwise',
    (tester) async {
      final hands = await MailHands.open(tester);
      await hands.bring([
        for (final (from, subject) in [
          ('Example <news@example.com>', 'Ten lanterns'),
          ('Example <no-reply@mail.example.com>', 'Your receipt'),
          ('Harbour Post <info@harbour.example>', 'The ferry'),
          ('Lea Lindner <lea@example.net>', 'Tea'),
          ('Ben Brandt <ben@example.net>', 'The hut'),
        ])
          letter(from: from, subject: subject, body: 'Words'),
      ]);
      await hands.addAccount();
      await hands.comes(
        'four rows',
        () =>
            '${hands.names}' ==
            '[Ben Brandt, Lea Lindner, Harbour Post, '
                'Example]',
      );
      expect(hands.row('Example')!.unread, 2);

      // Apart, and back.
      await hands.inMenu('Example', 'Separate');
      await hands.comes('five rows', () => hands.rows.length == 5);
      expect(hands.names.where((name) => name == 'Example'), hasLength(2));
      await hands.pressText('Undo');
      await hands.comes('four rows again', () => hands.rows.length == 4);

      // By hand with one that no rule would take.
      await hands.openTalk('Harbour Post');
      await hands.shows('The ferry');
      await hands.leaveTalk();
      await hands.inMenu('Example', 'Join with …');
      await hands.comes(
        'the others to choose from',
        () => find.byType(AppPersonRow).evaluate().isNotEmpty,
      );
      await hands.press(
        find.descendant(
          of: find.byType(AppPersonRow),
          matching: words('Harbour Post'),
        ),
      );
      await hands.comes('three rows', () => hands.rows.length == 3);
      final [joined] = [
        for (final name in hands.names)
          if (!name.contains(' B') && !name.contains(' L')) name,
      ];
      await hands.openTalk(joined);
      await hands.comes('all in one', () => hands.cards.length == 3);
      await hands.leaveTalk();

      // What comes later goes the same way, also after a restart.
      await hands.restart();
      await hands.arrives(
        letter(
          from: 'Harbour Post <info@harbour.example>',
          subject: 'No ferry',
          body: 'Ice',
        ),
      );
      await hands.comes(
        'the new one in the same row',
        () =>
            hands.rows.length == 3 &&
            hands.rows.first.preview == 'No ferry: Ice',
      );

      await hands.inMenu(hands.names.first, 'Separate');
      await hands.comes('they part', () => hands.rows.length > 3);
      await hands.shows('is separated again');
      await hands.pressText('Undo');
      await hands.comes('and are one again', () => hands.rows.length == 3);
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
