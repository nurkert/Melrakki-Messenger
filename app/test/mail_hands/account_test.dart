// SPDX-License-Identifier: AGPL-3.0-or-later
//
// An account for mail from the first press to the last, with real servers:
//   sh tool/with_mail_server.sh sh -c 'cd app && flutter test test/mail_hands'

import 'dart:io';

import 'package:app/src/mail/mail_tile.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/app_matrix/test/support/disk_search.dart';
import '../support/fake_account.dart';
import '../support/mail_hands.dart';

void main() {
  testWidgets(
    'an account comes with a slip in the password, outlasts a restart, and '
    'nothing of it is left once it is removed',
    (tester) async {
      final hands = await MailHands.open(
        tester,
        chats: [
          chat(
            'a',
            name: 'Mira',
            last: message(
              'In between',
              time: DateTime.now().subtract(const Duration(minutes: 90)),
            ),
          ),
        ],
      );
      await hands.elsewhere((program) async {
        await program.put(
          letter(
            from: 'Ben Brandt <ben@example.net>',
            subject: 'The hut',
            body: 'Who brings the quokkacheese?',
          ),
          ago: const Duration(hours: 1),
        );
        await program.put(
          letter(
            from: 'Lantern Shop <news@lantern.example>',
            subject: 'Ten lanterns',
            body: 'They burn all night.',
          ),
          ago: const Duration(hours: 2),
        );
      });

      await hands.openAccounts();
      await hands.typeAccount(word: 'wrong');
      await hands.shows('Address or password is wrong');
      expect(find.byType(MailTile), findsNothing);
      // Back to the password. The address is still there.
      await hands.press(find.bySemanticsLabel('Back').last);
      expect(find.text(hands.me), findsOneWidget);
      await hands.typeAccount(word: password);
      await hands.isConnected();
      await hands.closeDialogs();

      await hands.comes(
        'both mails with their words',
        () =>
            hands.row('Ben Brandt')?.preview ==
                'The hut: Who brings the quokkacheese?' &&
            hands.row('Lantern Shop')?.preview ==
                'Ten lanterns: They burn all night.',
      );
      // By their time, and the chat between them.
      double at(String name) => tester.getTopLeft(hands.tile(name)).dy;
      expect(at('Ben Brandt'), lessThan(at('Mira')));
      expect(at('Mira'), lessThan(at('Lantern Shop')));
      expect([for (final row in hands.rows) row.unread], [1, 1]);

      await hands.restart();
      await hands.comes('the same rows', () => hands.rows.length == 2);
      expect(hands.row('Ben Brandt')!.preview, contains('quokkacheese'));
      final mailFiles = _filesOf(hands);
      expect(mailFiles, isNotEmpty);
      _expectNothingReadable(hands);

      await hands.openAccounts();
      await hands.isConnected();
      await hands.pressText(hands.me);
      await hands.pressText('Remove account');
      await hands.shows('With your provider everything stays');
      await hands.pressText('Remove account');
      await hands.comes(
        'no account',
        () => find.text('Add mail account').evaluate().isNotEmpty,
      );
      expect(words(hands.me), findsNothing);
      await hands.closeDialogs();
      expect(find.byType(MailTile), findsNothing);
      expect(hands.tile('Mira'), findsOneWidget);
      // The account leaves the list first, and then its files go.
      await hands.comes(
        'less files than $mailFiles',
        () => _filesOf(hands).length < mailFiles.length,
      );
      await hands.restart();
      expect(find.byType(MailTile), findsNothing);
      _expectNothingReadable(hands);
      expect(await hands.subjectsIn('INBOX'), ['The hut', 'Ten lanterns']);
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}

Set<String> _filesOf(MailHands hands) => {
  for (final file in hands.app.vaultFolder.listSync(recursive: true))
    if (!file.path.endsWith('-wal') && !file.path.endsWith('-shm'))
      file.path.substring(hands.app.vaultFolder.path.length),
};

/// Nothing in the folder of the app has a word of a mail or an address, in no
/// way in which it can be written.
void _expectNothingReadable(MailHands hands) {
  final marks = [
    Mark('a word', 'quokkacheese'),
    Mark('the shop', 'lantern.example'),
    Mark('the user', hands.me),
  ];
  final root = hands.app.root;
  expect(findOnDisk(root, marks), isEmpty);
  // It would be seen.
  final slip = File('${root.path}/slip')..writeAsStringSync(hands.me);
  expect(findOnDisk(root, marks).keys, ['the user']);
  slip.deleteSync();
}
