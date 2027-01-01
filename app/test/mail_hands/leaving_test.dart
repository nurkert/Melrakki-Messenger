// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Leaving a list, with real servers for mail and one for the one request:
//   sh tool/with_mail_server.sh sh -c 'cd app && flutter test test/mail_hands'

import 'package:flutter_test/flutter_test.dart';

import '../support/list_server.dart';
import '../support/mail_hands.dart';

void main() {
  testWidgets(
    'one press asks, one more leaves a list: by one request, by a mail, and '
    'never where nobody can say who sent it',
    (tester) async {
      late ListServer lists;
      late SignedMails signed;
      final leave = someone('leave');
      late final MailHands hands;
      await tester.runAsync(() async {
        lists = await ListServer.open('news.example.com');
        Map<String, String> ways(String way, {bool isOneClick = false}) => {
          'List-Unsubscribe': way,
          if (isOneClick) 'List-Unsubscribe-Post': 'List-Unsubscribe=One-Click',
        };
        signed = await SignedMails.make([
          (
            from: 'Lantern Shop <news@example.com>',
            subject: 'Ten lanterns',
            head: ways(
              '<https://news.example.com/leave?id=7>',
              isOneClick: true,
            ),
          ),
          (
            from: 'Harbour Post <post@example.net>',
            subject: 'The ferry',
            head: ways('<mailto:$leave?subject=out%207>'),
          ),
          (
            from: 'Hill Club <club@example.com>',
            subject: 'The walk',
            head: ways('<https://news.example.com/no>', isOneClick: true),
          ),
        ]);
      });
      addTearDown(() => tester.runAsync(lists.close));
      hands = await MailHands.open(
        tester,
        keys: signed.keys,
        oneClick: lists.click,
      );
      await hands.bring([
        ...signed.mails,
        letter(
          from: 'Stranger <win@stranger.example>',
          subject: 'You have won',
          body: 'Leave here',
          head: {'List-Unsubscribe': '<mailto:$leave?subject=stranger>'},
        ),
      ]);
      await hands.addAccount();
      await hands.comes('all', () => hands.rows.length == 4);
      expect(lists.asked, isEmpty);

      // By one request.
      await hands.inMenu('Lantern Shop', 'Unsubscribe');
      await hands.shows('One request asks news.example.com');
      expect(lists.asked, isEmpty, reason: 'nobody has pressed yet');
      await hands.pressText('Unsubscribe');
      await hands.shows('Unsubscribed from Lantern Shop');
      expect(lists.asked, ['POST /leave?id=7 List-Unsubscribe=One-Click']);
      await hands.pressText('Move all to the trash');
      await hands.comes('its row goes', () => hands.rows.length == 3);
      await hands.pressText('Undo');
      await hands.comes('and comes back', () => hands.rows.length == 4);
      await hands.inMenu('Lantern Shop', RegExp('^Unsubscribed on '));
      await hands.shows('You unsubscribed on');
      await hands.closeDialogs();

      // A server that does not say yes.
      lists.status = 500;
      await hands.inMenu('Hill Club', 'Unsubscribe');
      await hands.shows('One request asks');
      await hands.pressText('Unsubscribe');
      await hands.shows('did not say yes, so you are still on the list');
      await hands.closeDialogs();

      // By a mail, which has the words that the sender wants.
      await hands.inMenu('Harbour Post', 'Unsubscribe');
      await hands.shows('A mail from');
      await hands.pressText('Unsubscribe');
      await hands.shows('The mail to unsubscribe goes out in a moment');
      await hands.comes(
        'the mail at the list',
        () async => (await hands.subjectsIn('INBOX', user: leave)).isNotEmpty,
      );
      expect(await hands.subjectsIn('INBOX', user: leave), ['out 7']);

      // Nobody has signed it, and its only way is a mail.
      await hands.inMenu('Stranger', 'Unsubscribe');
      await hands.shows('Nobody can confirm who sent this mail');
      expect(words('Unsubscribe'), findsNothing);
      await hands.closeDialogs();
      expect(await hands.subjectsIn('INBOX', user: leave), ['out 7']);
      expect(lists.asked, hasLength(2));
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
