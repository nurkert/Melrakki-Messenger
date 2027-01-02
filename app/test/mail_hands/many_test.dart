// SPDX-License-Identifier: AGPL-3.0-or-later
//
// More mails than the first look brings, and finding them, with real servers:
//   sh tool/with_mail_server.sh sh -c 'cd app && flutter test test/mail_hands'

import 'package:app/src/mail/mail_hit.dart';
import 'package:app/src/mail/mail_tile.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/mail_hands.dart';

void main() {
  testWidgets(
    'older mails come from the vault and then from the server, and the search '
    'above the list finds people and single mails',
    (tester) async {
      final hands = await MailHands.open(tester);
      await hands.elsewhere((program) async {
        // A year ago, which the first look leaves with the server.
        for (var i = 1; i <= 12; i++) {
          await program.put(
            letter(
              from: 'Ben Brandt <ben@example.net>',
              subject: 'Long ago $i',
              body: 'Last winter $i',
            ),
            ago: Duration(days: 400, minutes: -i),
            isSeen: true,
          );
        }
        for (var i = 1; i <= 70; i++) {
          await program.put(
            letter(
              from: 'Ben Brandt <ben@example.net>',
              subject: 'Number $i',
              body: 'Words $i',
            ),
            ago: Duration(hours: 100 - i),
            isSeen: true,
          );
        }
        for (var i = 1; i <= 60; i++) {
          await program.put(
            letter(
              from: 'Person ${'$i'.padLeft(2, '0')} <p$i@example.com>',
              subject: 'Hello $i',
              body: 'It is me',
            ),
            ago: Duration(days: 30, minutes: i),
            isSeen: true,
          );
        }
      });
      await hands.addAccount();
      await hands.openTalk('Ben Brandt');
      await hands.shows('Words 70');
      expect(said('Words 15'), findsNothing);
      final seen = <String>{};
      await hands.comes('the first of all', () async {
        seen.addAll([
          for (final card in hands.cards)
            if (card.subject != null) card.subject!,
        ]);
        if (said('Last winter 1').evaluate().isNotEmpty && seen.length == 82) {
          return true;
        }
        await tester.drag(find.byType(AppTimelineView), const Offset(0, 500));
        await hands.app.settle();
        return false;
      });
      expect(words('Try again'), findsNothing);
      await hands.leaveTalk();

      // Below in the list more come by themselves.
      Finder list() => find
          .ancestor(
            of: find.byType(MailTile).first,
            matching: find.byType(Scrollable),
          )
          .first;
      final names = <String>{};
      await hands.comes('everybody', () async {
        names.addAll(hands.names);
        if (names.length == 61) return true;
        await tester.drag(list(), const Offset(0, -500));
        await hands.app.settle();
        return false;
      });
      await tester.drag(list(), const Offset(0, 20000));
      await hands.app.settle();

      final search = find.descendant(
        of: find.byType(AppSearchField),
        matching: find.byType(EditableText),
      );
      for (final (typed, name) in [
        ('person 42', 'Person 42'),
        ('p17@example.com', 'Person 17'),
        ('brandt', 'Ben Brandt'),
      ]) {
        await tester.enterText(search, typed);
        await hands.comes(
          '$name by "$typed"',
          () => '${hands.names}' == '[$name]',
        );
      }
      // Single mails: one by its subject, one by what it says.
      for (final (typed, name) in [
        ('hello 33', 'Person 33'),
        ('"last winter 7"', 'Ben Brandt'),
      ]) {
        await tester.enterText(search, typed);
        // What was found before stays until the answer is here.
        final hits = find.byType(MailHitTile);
        await hands.comes(
          'the mail of $name with $typed',
          () =>
              hits.evaluate().length == 1 &&
              find
                  .descendant(of: hits, matching: words(name))
                  .evaluate()
                  .isNotEmpty,
        );
      }
      await hands.press(find.byType(MailHitTile));
      await hands.comes(
        'it is on the screen',
        () => said('Last winter 7').hitTestable().evaluate().isNotEmpty,
      );
      await tester.enterText(search, 'nobody at all');
      await hands.comes('nobody', () => hands.rows.isEmpty);
      await tester.enterText(search, '');
      await hands.comes('the list again', () => hands.rows.length > 5);
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
