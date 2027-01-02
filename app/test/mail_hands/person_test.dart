// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Somebody who chats and writes mails, with real mail servers:
//   sh tool/with_mail_server.sh sh -c 'cd app && flutter test test/mail_hands'

import 'package:app/src/chats/session_providers.dart';
import 'package:app/src/home/composer_area.dart';
import 'package:app/src/mail/person_mail_field.dart';
import 'package:app/src/start/app_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_account.dart';
import '../support/mail_hands.dart';
import '../support/person_mail.dart' show PersonTester, lenaThere;

void main() {
  testWidgets(
    'a mail of a person is answered as a mail, and a message as a message',
    (tester) async {
      final lena = someone('lena');
      final hands = await MailHands.open(
        tester,
        chats: [
          chat(
            'signal',
            name: 'Lena',
            people: ['Lena'],
            contactId: lenaThere,
            last: message('On the chat', sender: lenaThere),
          ),
        ],
      );
      await hands.bring([
        letter(
          from: 'Lena Brandt <$lena>',
          to: hands.me,
          subject: 'The hut',
          body: 'Who brings the cheese?',
        ),
      ]);
      await hands.addAccount();
      await hands.comes('the mail', () => hands.row('Lena Brandt') != null);
      await hands.app.account.joins.join([lenaThere, mailContact(lena)]);
      await hands.comes('one line', () => hands.row('Lena Brandt') == null);

      await hands.app.openChat('signal');
      await hands.shows('Who brings the cheese?');
      expect(find.byType(ComposerArea), findsOneWidget);
      // Nobody has checked the sender, and it says so.
      await hands.shows('Sender not');
      final container = (hands.app.phase as Unlocked).content;
      await hands.app.run(AppAction.nextLane);
      expect(find.byType(PersonMailField), findsOneWidget);
      await hands.shows('Mail to');
      await tester.enterText(hands.composer, 'I bring it by mail');
      await hands.app.settle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await hands.comes('the field is empty', () => hands.typed.isEmpty);
      await hands.comes(
        'it has arrived',
        () async => (await hands.subjectsIn('INBOX', user: lena)).length == 1,
      );

      await hands.app.run(AppAction.previousLane);
      expect(container.read(mailWayProvider), isNull);
      await tester.enterText(hands.composer, 'And this on the chat');
      await hands.app.settle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await hands.app.settle();
      final said = [
        for (final m in hands.app.account.timelines['signal']!.state.messages)
          if (m.content case TextContent(:final text)) text,
      ];
      expect(said, contains('And this on the chat'));
      expect(said, isNot(contains('I bring it by mail')));
      expect(await hands.subjectsIn('INBOX', user: lena), hasLength(1));
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
