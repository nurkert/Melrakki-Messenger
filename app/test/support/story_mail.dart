// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import 'fake_mail.dart';
import 'sample_mail.dart';
import 'story.dart';

/// The conversation with the people who let the hut.
const hutsTalk = 'mail:one:1';

/// Anna has had enough of these.
const lanternTalk = 'mail:one:3';

FakeMailTalk storyNewsletter(Story story) => FakeMailTalk(
  lanternTalk,
  'news@lantern.example.com',
  name: story.t('Lantern Shop', 'Laternenladen'),
  mails: [
    FakeMailItem(
      story.t(
        'Ten lanterns for the dark days, and a candle on top.',
        'Zehn Laternen für die dunklen Tage, und eine Kerze dazu.',
      ),
      subject: story.t('Light for January', 'Licht für den Januar'),
      time: storyNow.subtract(const Duration(hours: 3)),
      ways: [
        UnsubscribeByClick(Uri.https('news.lantern.example.com', '/leave')),
      ],
    ),
  ],
);

/// The mails of Anna, as part of the one story.
///
/// [logos] are those of a tea shop and of a bookshop, as they are stored. With
/// [hasMore] the huts write from a second house, and somebody else does.
FakeMailDesk storyMail(
  Story story, {
  (Uint8List, Uint8List)? logos,
  bool hasMore = false,
}) {
  final t = story.t;
  DateTime at(int daysAgo, int hour, int minute) => DateTime(
    storyNow.year,
    storyNow.month,
    storyNow.day - daysAgo,
    hour,
    minute,
  );
  final subject = t('Your stay in January', 'Dein Aufenthalt im Januar');
  return FakeMailDesk(
    now: () => storyNow,
    talks: [
      FakeMailTalk(
        hutsTalk,
        'post@huts.example.org',
        name: t('Harz Huts', 'Harzer Hütten'),
        mails: [
          FakeMailItem(
            t(
              'Hello Anna,\n\nyes, three is fine. The stove is on by then, and '
                  'the path is cleared.\n\nDrive safely!\nGreta Holm',
              'Hallo Anna,\n\nja, um drei passt es. Der Ofen brennt dann schon, '
                  'und der Weg ist geräumt.\n\nGute Fahrt!\nGreta Holm',
            ),
            subject: 'Re: $subject',
            time: at(0, 17, 51),
            isUnread: true,
          ),
          FakeMailItem(
            t(
              'Thank you! Can we come at three already? There are four of us.',
              'Danke! Können wir schon um drei kommen? Wir sind zu viert.',
            ),
            subject: 'Re: $subject',
            time: at(0, 12, 20),
            isOwn: true,
          ),
          FakeMailItem(
            t('Your hut is ready', 'Deine Hütte ist bereit'),
            subject: subject,
            raw: mailWith(hutMail(t)),
            time: at(1, 9, 30),
          ),
          FakeMailItem(
            t(
              'The bill for your stay is attached. Please pay it when you '
                  'arrive.',
              'Anbei die Rechnung für euren Aufenthalt. Bezahlt sie bitte bei '
                  'der Ankunft.',
            ),
            subject: t('Bill 4711', 'Rechnung 4711'),
            lane: '2',
            time: at(9, 14, 5),
            files: {
              t('bill-4711.pdf', 'rechnung-4711.pdf'): List.filled(84000, 37),
            },
          ),
        ],
      ),
      if (logos != null) ...[
        FakeMailTalk(
          'mail:one:3',
          'post@tea.example.net',
          name: t('Lantern Tea', 'Laternentee'),
          logoDomain: 'tea.example',
          logo: logos.$1,
          mails: [
            FakeMailItem(
              t('Your parcel is on its way.', 'Dein Paket ist unterwegs.'),
              subject: t('Three kinds of tea', 'Drei Sorten Tee'),
              time: at(0, 15, 40),
              isUnread: true,
            ),
          ],
        ),
        FakeMailTalk(
          'mail:one:4',
          'news@books.example.net',
          name: t('Night Owl Books', 'Nachteule Bücher'),
          logoDomain: 'books.example',
          logo: logos.$2,
          mails: [
            FakeMailItem(
              t(
                'Three books for long evenings.',
                'Drei Bücher für lange Abende.',
              ),
              subject: t('New on the shelf', 'Neu im Regal'),
              time: at(0, 13, 5),
            ),
          ],
        ),
      ],
      FakeMailTalk(
        'mail:one:2',
        'choir@lists.example.net',
        name: t('Choir', 'Chor'),
        kind: ConversationKind.list,
        mails: [
          FakeMailItem(
            t(
              'We sing at the market on Saturday in two weeks.',
              'Am Samstag in zwei Wochen singen wir auf dem Markt.',
            ),
            subject: t('New dates', 'Neue Termine'),
            from: const MailContact('paul@example.net', 'Paul Ritter'),
            time: at(1, 20, 14),
          ),
        ],
      ),
      if (hasMore) ...[
        FakeMailTalk(
          'mail:one:3',
          'booking@harz-huts.example.net',
          name: t('Harz Huts', 'Harzer Hütten'),
          mails: [
            FakeMailItem(
              t(
                'We have received your booking.',
                'Wir haben deine Buchung erhalten.',
              ),
              subject: t('Your booking', 'Deine Buchung'),
              time: at(12, 10, 3),
            ),
          ],
        ),
        FakeMailTalk(
          'mail:one:4',
          'paul@example.net',
          name: 'Paul Ritter',
          mails: [
            FakeMailItem(
              t(
                'Shall I bring the songbooks?',
                'Soll ich die Noten mitbringen?',
              ),
              subject: t('Songbooks', 'Noten'),
              time: at(13, 19, 40),
            ),
          ],
        ),
      ],
    ],
  );
}
