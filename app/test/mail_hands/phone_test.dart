// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Mail on a phone, with a finger, with real servers:
//   sh tool/with_mail_server.sh sh -c 'cd app && flutter test test/mail_hands'

import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/mail_hands.dart';

void main() {
  final touch = TargetPlatformVariant.only(TargetPlatform.iOS);

  testWidgets(
    'mails are read while a finger scrolls, and a press on a line shows one '
    'address',
    (tester) async {
      final hands = await MailHands.open(tester, size: phone);
      await hands.bring([
        for (var i = 1; i <= 24; i++)
          letter(
            from: i.isEven
                ? 'Example <news@example.com>'
                : 'Example <orders@mail.example.com>',
            subject: 'Number $i.',
            body: 'Words $i. ${'And some more of them. ' * 6}',
          ),
      ]);
      await hands.addAccount();
      await hands.comes('one row', () => hands.row('Example')?.unread == 24);

      // It begins with the first that is new, and only what was seen is read.
      await hands.openTalk('Example');
      await hands.shows('Words 1.');
      final line = find.byType(AppTimelineView);
      await tester.drag(line, const Offset(0, -500));
      await hands.app.settle();
      await hands.goBack();
      await hands.comes('some are read', () {
        final unread = hands.row('Example')!.unread;
        return unread > 0 && unread < 24;
      });
      await hands.comes(
        'the same on the server',
        () async =>
            await hands.seenThere() == 24 - hands.row('Example')!.unread,
      );

      await hands.openTalk('Example');
      await hands.comes('the end', () async {
        // The button says how many are still to come.
        if (words(RegExp(r'^\d+ new mails?$')).evaluate().isEmpty) return true;
        await tester.drag(line, const Offset(0, -400));
        await hands.app.settle();
        return false;
      });
      await hands.comes(
        'all are read there',
        () async => await hands.seenThere() == 24,
      );

      // The two lines beside the mails, one for each address.
      AppLaneLines lines() => tester.widget<AppTimelineView>(line).lanes!;
      await hands.comes('the lines', () => lines().spoken.length == 2);
      Future<void> pressLine(int place) async {
        final at = tester.getTopLeft(line).dx + lines().start;
        await tester.tapAt(Offset(at + place * lines().gap, 420));
        await hands.app.settle();
      }

      bool isOnly(int rest) {
        final numbers = [
          for (final card in hands.cards)
            if (RegExp(r'Number (\d+)\.').firstMatch(card.label) case final m?)
              int.parse(m[1]!),
        ];
        return numbers.isNotEmpty && numbers.every((n) => n % 2 == rest);
      }

      await pressLine(0);
      await hands.comes('one address', () => isOnly(0) || isOnly(1));
      final first = isOnly(0) ? 0 : 1;
      await hands.shows('Show all');
      await hands.pressText('Show all');
      await hands.comes('both', () => !isOnly(0) && !isOnly(1));
      await pressLine(1);
      await hands.comes('the other address', () => isOnly(1 - first));
      await hands.pressText('Show all');
      await hands.goBack();
      await hands.comes(
        'nothing new in the list',
        () => hands.row('Example')?.unread == 0,
      );
    },
    variant: touch,
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets(
    'an answer goes out above the keyboard',
    (tester) async {
      final hands = await MailHands.open(tester, size: phone);
      final ben = someone('ben');
      await hands.bring([
        letter(
          from: 'Ben Brandt <$ben>',
          to: hands.me,
          subject: 'The hut',
          body: 'Who brings the cheese?',
        ),
      ]);
      await hands.addAccount();
      // The words come behind the mail, and only with them it is a short card that
      // a press opens.
      await hands.comes(
        'its words',
        () => hands.row('Ben Brandt')?.preview.contains('the cheese') ?? false,
      );
      await hands.openTalk('Ben Brandt');
      await hands.press(hands.onCard('Who brings the cheese?'));
      await hands.comes(
        'the whole mail',
        () => words('Original').evaluate().isNotEmpty,
      );
      await hands.press(find.bySemanticsLabel('Close').hitTestable().last);
      await hands.pressText('Answer');
      await hands.app.keyboard();
      await tester.enterText(hands.composer, 'Me, a whole wheel');
      await hands.app.settle();
      await hands.press(find.bySemanticsLabel('Send mail'));
      await hands.app.keyboard(0);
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
      await hands.goBack();
      await hands.comes(
        'the answer in the list',
        () => hands.row('Ben Brandt')!.preview.contains('Me, a whole wheel'),
      );
    },
    variant: touch,
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets(
    'rows are swiped and held',
    (tester) async {
      final hands = await MailHands.open(tester, size: phone);
      await hands.bring([
        for (final name in ['Ada', 'Ben', 'Lea', 'Mira'])
          letter(
            from: '$name <${name.toLowerCase()}@example.net>',
            subject: 'From $name',
            body: 'Hello',
          ),
      ]);
      await hands.addAccount();
      await hands.comes('all', () => hands.rows.length == 4);

      // To the end: read, and unread again.
      await hands.swipe('Mira', 110);
      await hands.comes('read', () => hands.row('Mira')!.unread == 0);
      await hands.comes(
        'on the server too',
        () async => await hands.seenThere() == 1,
      );
      await hands.swipe('Mira', 110);
      await hands.comes('unread', () => hands.row('Mira')!.unread == 1);
      await hands.comes(
        'there as well',
        () async => await hands.seenThere() == 0,
      );
      // Further: to the top.
      await hands.swipe('Ada', 260);
      await hands.comes(
        'Ada at the top',
        () => hands.row('Ada')!.place == KeptPlace.top,
      );

      // The other way it opens, and a press puts it away.
      await hands.swipe('Lea', -170);
      await hands.pressText('Trash');
      await hands.comes('Lea is gone', () => hands.row('Lea') == null);
      // Below it can still stand what was said about Ada.
      // The row goes a moment before the desk has answered.
      await hands.comes(
        'it is said',
        () => said('1 mail moved to the trash').evaluate().length == 1,
      );
      await hands.pressText('Undo');
      await hands.comes('Lea is back', () => hands.row('Lea') != null);
      await hands.comes(
        'there too',
        () async => (await hands.subjectsIn('INBOX')).length == 4,
      );

      await hands.inMenu('Ben', 'Keep at the end');
      await hands.comes(
        'Ben at the end',
        () => hands.row('Ben')!.place == KeptPlace.end,
      );
      expect(hands.names, ['Ada', 'Mira', 'Lea', 'Ben']);
    },
    variant: touch,
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets(
    'a finger that pulls the list down looks for new mail',
    (tester) async {
      // A server that tells nothing by itself, and would be asked in an hour.
      final hands = await MailHands.open(
        tester,
        size: phone,
        at: 'OLD_IMAPS',
        times: const SyncTimes(inbox: Duration(hours: 1)),
      );
      await hands.bring([
        letter(from: 'Ben <ben@example.net>', subject: 'One', body: 'Hi'),
      ]);
      await hands.addAccount();
      await hands.comes(
        'the first with its words',
        () => hands.row('Ben')?.preview == 'One: Hi',
      );
      await hands.arrives(
        letter(from: 'Ben <ben@example.net>', subject: 'Two', body: 'Ho'),
      );
      expect(hands.row('Ben')!.unread, 1);
      final finger = await tester.startGesture(
        tester.getCenter(hands.tile('Ben')),
      );
      for (var i = 0; i < 10; i++) {
        await finger.moveBy(const Offset(0, 30));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(
        find.bySemanticsLabel('Let go to look for new mail'),
        findsOneWidget,
      );
      await finger.up();
      await hands.comes('the second', () => hands.row('Ben')!.unread == 2);
      await hands.comes(
        'the end of the look',
        () => find.bySemanticsLabel('Looking for new mail').evaluate().isEmpty,
      );
    },
    variant: touch,
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
