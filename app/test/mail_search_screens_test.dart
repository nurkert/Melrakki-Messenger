// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Mails in the search in every look of screens_test.dart, which also says how to
// get pictures of them.
import 'package:app/src/mail/mail_folders_dialog.dart';
import 'package:app/src/mail/mail_hit.dart';
import 'package:app/src/mail/mail_reading.dart';
import 'package:app/src/search/chat_finder.dart';
import 'package:app/src/search/search_controller.dart';
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'screens_test.dart' show Look, looks;
import 'support/app_tester.dart';
import 'support/fake_account.dart';
import 'support/fake_mail.dart';
import 'support/person_mail.dart';

const _all = <Look>[
  ...looks,
  (
    name: 'phone-huge',
    locale: Locale('de'),
    size: Size(360, 640),
    scale: 2,
    brightness: Brightness.dark,
  ),
];

const _club = 'mail:one:2';

void main() {
  setUpAll(loadPictureFont);

  for (final look in _all) {
    final german = look.locale.languageCode == 'de';
    String t(String en, String de) => german ? de : en;
    final platform = TargetPlatformVariant.only(
      look.size == desktop ? TargetPlatform.macOS : TargetPlatform.iOS,
    );

    Future<AppTester> open(WidgetTester tester) async {
      final long = [
        for (var i = 0; i < 30; i++)
          t(
            'We have talked about many things, and number $i was one of them.',
            'Wir haben über vieles gesprochen, und Punkt $i war einer davon.',
          ),
        t(
          'And whoever comes by train brings the raclette.',
          'Und wer mit dem Zug kommt, bringt das Raclette mit.',
        ),
      ].join('\n\n');
      final said = [
        message(
          t('Who brings the raclette?', 'Wer bringt das Raclette mit?'),
          sender: lenaThere,
          time: at(40),
        ),
        message(
          t('See you on Friday', 'Bis Freitag'),
          sender: lenaThere,
          time: at(25),
        ),
      ];
      return openPerson(
        tester,
        size: look.size,
        textScale: look.scale,
        brightness: look.brightness,
        locale: look.locale,
        messages: said,
        mails: [
          lenaWrote(
            30,
            subject: t('The hut in January', 'Die Hütte im Januar'),
            text: t(
              'There is an old raclette pan in the cellar.',
              'Im Keller steht eine alte Raclettepfanne.',
            ),
            mark: SenderMark.notConfirmed,
          ),
          lenaWrote(15, text: t('Something else', 'Etwas anderes')),
        ],
        others: [
          FakeMailTalk(
            _club,
            'vorstand@wanderverein-oberes-tal.example',
            name: t(
              'The board of the hiking club of the upper valley',
              'Vorstand des Wandervereins im Oberen Tal',
            ),
            mails: [
              FakeMailItem(
                long,
                subject: t(
                  'Minutes of the meeting in December, with everything that '
                      'was decided about the hut and the way there',
                  'Protokoll der Sitzung im Dezember mit allen Beschlüssen zur '
                      'Hütte und zum Weg dorthin',
                ),
                time: at(28),
              ),
              FakeMailItem(
                t('Nothing new.', 'Nichts Neues.'),
                subject: 'Raclette',
                time: at(-4000),
              ),
            ],
          ),
        ],
        before: (app) {
          app.account.search.hits = [
            hit(
              (said.first.content as TextContent).text,
              chatId: 'signal',
              messageId: said.first.id,
              sender: lenaThere,
              time: said.first.time,
            ),
          ];
          app.mail!
            ..search.atServers = {
              'one': [
                for (var i = 1; i < 4; i++)
                  FakeMailItem(
                    'Raclette $i',
                    subject: t('The hut, winter $i', 'Die Hütte, Winter $i'),
                    time: at(-400000 * i),
                    from: const MailContact('kim@example.net', 'Kim Sander'),
                  ),
              ],
            }
            ..folderList = [
              FakeMailFolder(
                MailFolderKind.spam,
                mails: [
                  FakeMailItem(
                    t(
                      'Win a raclette grill now',
                      'Jetzt Raclettegrill gewinnen',
                    ),
                    subject: t('You have won', 'Du hast gewonnen'),
                    time: at(5),
                    isUnread: true,
                    from: const MailContact('win@prize.example', 'Lena'),
                  ),
                  FakeMailItem(
                    'x',
                    subject: t('Offer', 'Angebot'),
                    time: at(4),
                    from: const MailContact('shop@prize.example', 'Shop'),
                  ),
                ],
              ),
            ];
        },
      );
    }

    Future<void> search(AppTester app, String text) async {
      await app.tester.enterText(
        find.descendant(
          of: find.byType(AppSearchField),
          matching: find.byType(EditableText),
        ),
        text,
      );
      await app.settle();
    }

    group(look.name, () {
      testWidgets('in the list and at the provider', variant: platform, (
        tester,
      ) async {
        final app = await open(tester);
        await search(app, 'raclette');
        expect(find.byType(MailHitTile), findsWidgets);
        await app.picture('mail-search-1-${look.name}');
        final ask = find.text(
          t(
            'Search older mails at the provider',
            'Ältere Mails beim Anbieter suchen',
          ),
          skipOffstage: false,
        );
        while (ask.evaluate().isEmpty) {
          await tester.drag(find.byType(AppCoveredList), const Offset(0, -200));
          await app.settle();
        }
        await app.tap(ask);
        await app.picture('mail-search-2-${look.name}');
        await app.tap(find.textContaining('Kim').first);
        // Its words can stand below the edge of a small screen.
        await app.until(() => find.byType(MailReading).evaluate().isNotEmpty);
        await app.picture('mail-search-3-${look.name}');
        expect(tester.takeException(), isNull);

        // As in a language that is written from the right.
        final hits = app.content.read(searchResultsProvider).mails;
        await app.showMirrored(
          UncontrolledProviderScope(
            container: app.content,
            child: ListView(
              children: [
                for (final hit in hits)
                  MailHitTile(
                    hit: hit,
                    isNarrow: true,
                    isOpen: false,
                    now: at(60),
                    onPressed: () {},
                  ),
              ],
            ),
          ),
        );
        expect(find.byType(MailHitTile), findsWidgets);
        expect(tester.takeException(), isNull);
      });

      testWidgets('in conversations', variant: platform, (tester) async {
        final app = await open(tester);
        for (final (name, chatId, steps) in [
          ('person', 'signal', 1),
          ('mail', _club, 0),
        ]) {
          await app.openChat(chatId);
          final finder = app.content.read(chatFinderProvider.notifier)
            ..open(chatId);
          await app.settle();
          await tester.enterText(
            find.descendant(
              of: find.byType(AppFindBar),
              matching: find.byType(EditableText),
            ),
            'raclette',
          );
          await app.settle();
          for (var i = 0; i < steps; i++) {
            finder.older();
          }
          // Once the mail is read it begins near the word.
          final words = find.textContaining(
            chatId == _club
                ? t('whoever comes by train', 'wer mit dem Zug')
                : t('old raclette pan', 'alte Raclettepfanne'),
            findRichText: true,
          );
          await app.until(() => words.evaluate().isNotEmpty);
          await app.settle();
          await app.picture('mail-search-$name-${look.name}');
          expect(tester.takeException(), isNull);
          finder.close();
          await app.settle();
        }
      });

      testWidgets('in a folder', variant: platform, (tester) async {
        final app = await open(tester);
        openMailFolders(tester.element(find.byType(AppSplit))).ignore();
        await app.settle();
        await app.tap(find.text('Spam'));
        await tester.enterText(
          find.descendant(
            of: find.byType(AppDialog),
            matching: find.byType(EditableText),
          ),
          'raclette',
        );
        await app.settle();
        expect(
          find.descendant(
            of: find.byType(AppDialog),
            matching: find.byType(AppSearchHit),
          ),
          findsOneWidget,
        );
        await app.picture('mail-search-folder-${look.name}');
        expect(tester.takeException(), isNull);
      });
    });
  }
}
