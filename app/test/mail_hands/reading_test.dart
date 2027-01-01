// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Mails as they really are, in the list and opened, with real servers:
//   sh tool/with_mail_server.sh sh -c 'cd app && flutter test test/mail_hands'

import 'dart:convert';
import 'dart:typed_data';

import 'package:app/src/mail/mail_item_view.dart';
import 'package:app/src/mail/mail_reading.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../../packages/app_mail/test/corpus/corpus.dart';
import '../../../packages/app_mail/test/corpus/hostile.dart';
import '../../../packages/app_mail/test/corpus/ordinary.dart';
import '../../../packages/app_mail/test/corpus/probes.dart';
import '../../../packages/app_mail/test/corpus/programs.dart';
import '../support/mail_hands.dart';

/// Where "Hide My Email" passes a mail on.
const _relay = '24abcdefgh1998_1dc45c31@icloud.com';

void main() {
  testWidgets(
    'everybody has the name that people know',
    (tester) async {
      final hands = await MailHands.open(tester);
      await hands.bring([
        for (final (from, subject) in [
          ('Example <noreply@example.com>', 'Winter news'),
          (
            'Example <login_at_account_example_com_$_relay>',
            'Your code: 481516',
          ),
          ('<info@example.net>', 'Receipt 2342'),
          ('<isabella_at_example_net_$_relay>', 'Saturday'),
          ('Lea Lindner <lea@example.net>', 'The hut'),
          ('=?utf-8?q?J=C3=BCrgen_Gr=C3=B6=C3=9Fe?= <jg@example.com>', 'Wood'),
          ('"support@lantern.example" <x@stranger.example>', 'Your account'),
          ('Ann <ann@example.net>, Bob <bob@example.net>', 'We both'),
          (hands.me, 'Milk'),
        ])
          letter(
            from: from,
            to: from == hands.me ? from : 'Anna <anna@example.org>',
            subject: subject,
            body: 'Words for $subject',
          ),
      ]);
      await hands.addAccount();
      await hands.comes(
        'all of them',
        () =>
            hands.rows.length == 8 &&
            hands.rows.every((row) => row.preview.contains('Words')),
      );
      expect(
        {for (final row in hands.rows) row.name: row.unread},
        {
          // Two addresses of one service.
          'Example': 2,
          'example.net': 1,
          'isabella@example.net': 1,
          'Lea Lindner': 1,
          'Jürgen Größe': 1,
          'x@stranger.example': 1,
          'Unclear senders': 1,
          'Notes to yourself': 1,
        },
      );
      await hands.openTalk('Example');
      await hands.shows('Words for Your code: 481516');
      expect(hands.cards, hasLength(2));
      await hands.comes('both read', () => hands.row('Example')!.unread == 0);
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets(
    'a newsletter is short, opens whole, asks before the web and gives its '
    'files',
    (tester) async {
      final hands = await MailHands.open(tester);
      final big = Uint8List.fromList([
        for (var i = 0; i < 900000; i++) i * 31 % 251,
      ]);
      await hands.bring([
        letterOfParts(
          from: 'Lantern Shop <news@lantern.example>',
          subject: 'Lantern News',
          html: newsletter(articles: 2),
          files: {
            'plan.pdf': ('application/pdf', List.filled(20000, 65)),
            'Liste.txt': ('text/plain', utf8.encode('Käse')),
          },
        ),
        letterOfParts(
          from: 'Ben Brandt <ben@example.net>',
          subject: 'Pictures',
          plain: 'All of them are in here.',
          files: {'all.zip': ('application/zip', big)},
        ),
      ]);
      await hands.addAccount();
      await hands.comes(
        'its first words',
        () => hands.row('Lantern Shop')?.preview.contains(': ') ?? false,
      );
      final preview = hands.row('Lantern Shop')!.preview;
      expect(preview, contains('News in December Article 1'));
      // What the mail hides is not put in its place, nor what only fills a line.
      expect(preview, isNot(contains('Preheader')));
      expect(preview, isNot(contains('\u200c')));

      await hands.openTalk('Lantern Shop');
      await hands.comes(
        'the number of files',
        () => words('2 files').evaluate().isNotEmpty,
      );
      expect(find.byType(AppFileRow), findsNothing);
      await hands.press(hands.onCard('News in December'));
      await hands.comes(
        'the whole mail',
        () => find.byType(AppFileRow).evaluate().length == 2,
      );
      final page = find.byType(MailPage);
      Finder onPage(String text) =>
          find.descendant(of: page, matching: said(text));
      expect(onPage('Article 2'), findsWidgets);
      expect(onPage('Unsubscribe'), findsWidgets);
      // Only offered: the web learns of it with a press.
      expect(onPage('3 pictures'), findsOneWidget);
      expect(words('That did not work. Try again.'), findsNothing);

      await hands.press(
        find.ancestor(
          of: words('plan.pdf'),
          matching: find.byType(AppPressable),
        ),
      );
      await hands.comes('it is saved', () => hands.app.files.calls.isNotEmpty);
      expect(hands.app.files.calls.single, contains('plan.pdf'));
      await hands.closeDialogs();
      expect(hands.app.opened, isEmpty);

      // Nobody has asked for the large one, so its words are not here yet.
      expect(hands.row('Ben Brandt')!.preview, 'Pictures');
      await hands.openTalk('Ben Brandt');
      await hands.shows('All of them are in here.');
      await hands.press(words('all.zip'));
      await hands.comes(
        'it is saved too',
        () => hands.app.files.calls.length == 2,
      );
      expect(hands.app.files.calls.last, contains('all.zip'));
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );

  testWidgets(
    'every kind of mail opens and says what it says',
    (tester) async {
      // So high that each card is there without scrolling.
      final hands = await MailHands.open(tester, size: const Size(1280, 9000));
      final styles = {
        for (final mail in [...hiddenProbes, ...shownProbes]) mail.name,
      };
      // Of the hundreds of styles only some: they are tested without a screen.
      final all = [
        for (final (i, mail) in [...ordinary, ...programs, ...hostile].indexed)
          if (i % 30 == 0 ||
              !styles.contains(mail.name) &&
                  !mail.name.startsWith(RegExp('hidden |shown ')))
            mail,
      ];
      const inOne = 40;
      String from(int i) => 'Kinds ${i ~/ inOne}';
      await hands.bring([
        for (final (i, mail) in all.indexed)
          _named(
            mail.raw,
            'Kind $i.',
            '${from(i)} <kinds${i ~/ inOne}@example.net>',
          ),
      ]);
      await hands.addAccount();
      await hands.comes(
        'all of them',
        () => hands.rows.fold(0, (sum, row) => sum + row.unread) == all.length,
      );
      final page = find.byType(MailPage);
      List<String> texts() => [
        for (final one in tester.widgetList<RichText>(
          find.descendant(of: page, matching: find.byType(RichText)),
        ))
          one.text.toPlainText(),
      ];
      // Cells of a table stand beside each other, each as a text of its own.
      String plain(String text) => text.replaceAll(RegExp(r'\s+'), ' ');
      final wrong = <String>[];
      for (final (i, mail) in all.indexed) {
        if (i % inOne == 0) await hands.openTalk(from(i));
        final card = find.byWidgetPredicate(
          (w) => w is AppMailCard && w.label.contains('Kind $i.'),
        );
        await hands.comes(
          'the card of ${mail.name}',
          () => card.evaluate().isNotEmpty,
        );
        tester.widget<AppMailCard>(card).spokenActions['Open mail']!();
        await hands.comes(
          '${mail.name} is open',
          () =>
              find
                  .descendant(of: page, matching: find.byType(MailReading))
                  .evaluate()
                  .isNotEmpty ||
              texts().any((text) => text.contains('Try again')),
        );
        while (words('Show the quoted mail').evaluate().isNotEmpty) {
          await hands.pressText('Show the quoted mail');
        }
        final text = plain(texts().join('\n'));
        for (final one in mail.shows) {
          if (!text.contains(plain(one))) {
            wrong.add('${mail.name}: no "$one" in $text');
          }
        }
        if (text.contains(secret) && mail.hidden != true && !mail.fallback) {
          wrong.add('${mail.name}: shows what it hides');
        }
        if (find.byType(MailReading).evaluate().isEmpty) {
          wrong.add('${mail.name}: $text');
        }
        await hands.closeDialogs();
      }
      expect(wrong, isEmpty);
      expect(hands.app.opened, isEmpty, reason: 'nobody has pressed a link');
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 8)),
  );
}

/// [raw] [from] somebody else, with a subject and a number of its own.
/// Everything else of it stays as it is.
Uint8List _named(Uint8List raw, String subject, String from) {
  final text = latin1.decode(raw);
  final blank = text.indexOf(RegExp(r'\r?\n\r?\n'));
  final end = blank < 0 ? text.length : blank;
  final head = text
      .substring(0, end)
      .replaceAll(
        RegExp(
          r'^(from|subject|message-id):[^\n]*(\n[ \t][^\n]*)*\n?',
          multiLine: true,
          caseSensitive: false,
        ),
        '',
      );
  return latin1.encode(
    'From: $from\r\nSubject: $subject\r\n'
    'Message-ID: <${newId()}>\r\n${head.trimRight()}${text.substring(end)}',
  );
}
