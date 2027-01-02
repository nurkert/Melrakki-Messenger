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

const miraMail = 'mira@garden.example.net';

/// Mira writes mails too, where there is more to say.
FakeMailTalk storyMailOfMira(Story story) => FakeMailTalk(
  'mail:one:6',
  miraMail,
  name: 'Mira Yilmaz',
  mails: [
    FakeMailItem(
      story.t(
        'Dear Anna,\n\nhere is the plan for the beds, with what we want to sow '
            'in March.',
        'Liebe Anna,\n\nhier ist der Plan für die Beete, mit allem, was wir im '
            'März säen wollen.',
      ),
      subject: story.t('The garden in spring', 'Der Garten im Frühling'),
      time: DateTime(storyNow.year, storyNow.month, storyNow.day, 18, 5),
    ),
  ],
);

/// Writes from several addresses, so each is a lane.
const teaTalk = 'mail:one:5';

/// A shop with its newsletter, its orders and, with [hasMore], two more.
FakeMailTalk storyShop(Story story, {bool hasMore = false}) {
  final t = story.t;
  final name = t('Lantern Tea', 'Laternentee');
  FakeMailItem mail(
    String local,
    Duration ago,
    String subject,
    String text, {
    bool isUnread = false,
    // Sent by somebody whom nothing connects with the shop.
    String? by,
  }) => FakeMailItem(
    text,
    mark: by == null ? SenderMark.none : SenderMark.notConfirmed,
    reasons: [if (by != null) VerdictReason.otherDomain],
    domain: by,
    passedBy: by,
    subject: subject,
    lane: subject,
    from: MailContact('$local@tea.example.net', name),
    time: storyNow.subtract(ago),
    isUnread: isUnread,
    ways: [
      if (local == 'news')
        UnsubscribeByClick(Uri.https('news.tea.example.net', '/leave')),
    ],
  );
  return FakeMailTalk(
    teaTalk,
    'news@tea.example.net',
    name: name,
    addresses: [
      for (final local in [
        'news',
        'orders',
        if (hasMore) ...['billing', 'security'],
      ])
        '$local@tea.example.net',
    ],
    mails: [
      mail(
        'news',
        const Duration(minutes: 50),
        t('Tea for long nights', 'Tee für lange Nächte'),
        t(
          'Smoky, sweet or with a little ginger: three kinds that taste best '
              'by the window.',
          'Rauchig, süß oder mit etwas Ingwer: drei Sorten, die am Fenster am '
              'besten schmecken.',
        ),
        isUnread: true,
      ),
      if (hasMore)
        mail(
          'security',
          const Duration(hours: 3),
          t('New sign-in', 'Neue Anmeldung'),
          t(
            'Somebody signed in to your account on a computer.',
            'Jemand hat sich an einem Computer in deinem Konto angemeldet.',
          ),
          isUnread: true,
        ),
      mail(
        'orders',
        const Duration(hours: 5),
        t('Your parcel is on its way', 'Dein Paket ist unterwegs'),
        t(
          'It should be with you on Saturday. The driver rings twice.',
          'Am Samstag sollte es bei dir sein. Der Fahrer klingelt zweimal.',
        ),
      ),
      if (hasMore)
        mail(
          'billing',
          const Duration(hours: 6),
          t('Your bill', 'Deine Rechnung'),
          t('Thank you for your payment.', 'Vielen Dank für deine Zahlung.'),
        ),
      mail(
        'news',
        const Duration(days: 1, hours: 4),
        t('How long should it steep?', 'Wie lange soll er ziehen?'),
        t(
          'Green tea wants patience, black tea wants a clock. A short guide.',
          'Grüner Tee will Geduld, schwarzer eine Uhr. Eine kleine Anleitung.',
        ),
        by: 'letters.example.com',
      ),
      mail(
        'orders',
        const Duration(days: 1, hours: 6),
        t('Thank you for your order', 'Danke für deine Bestellung'),
        t(
          'Three kinds of tea and a small pot. We are packing them now.',
          'Drei Sorten Tee und eine kleine Kanne. Wir packen sie gerade ein.',
        ),
      ),
      if (hasMore) ...[
        mail(
          'billing',
          const Duration(days: 2),
          t('Your bill for November', 'Deine Rechnung für November'),
          t('It is attached.', 'Sie liegt bei.'),
        ),
        mail(
          'security',
          const Duration(days: 2, hours: 2),
          t('Your new password', 'Dein neues Passwort'),
          t('It counts from now on.', 'Es gilt ab jetzt.'),
        ),
      ],
      mail(
        'news',
        const Duration(days: 3),
        t('The first tea of winter', 'Der erste Wintertee'),
        t(
          'It comes from a small garden, and there is not much of it.',
          'Er kommt aus einem kleinen Garten, und es gibt nicht viel davon.',
        ),
      ),
      mail(
        'news',
        const Duration(days: 9),
        t('Welcome', 'Willkommen'),
        t('Good that you are here.', 'Schön, dass du da bist.'),
      ),
    ],
  );
}

/// Somebody to whom Anna has written, in spam by mistake.
FakeMailItem storyLost(Story story) => FakeMailItem(
  story.t(
    'Hello Anna,\n\nthe key is under the third stone now. The road is open '
        'again: https://huts.example.org/way\n\nJonas',
    'Hallo Anna,\n\nder Schlüssel liegt jetzt unter dem dritten Stein. Die '
        'Straße ist wieder frei: https://huts.example.org/way\n\nJonas',
  ),
  subject: story.t('The key', 'Der Schlüssel'),
  from: const MailContact('jonas@huts.example.org', 'Jonas Holm'),
  time: storyNow.subtract(const Duration(hours: 2)),
  isUnread: true,
  mark: SenderMark.notChecked,
);

/// What Anna's server keeps beside her conversations. [lost] is in spam too.
List<FakeMailFolder> storyFolders(Story story, FakeMailItem lost) {
  final t = story.t;
  FakeMailItem mail(
    Duration ago,
    String name,
    String address,
    String subject, {
    bool isUnread = false,
    String text = '',
    SenderMark mark = SenderMark.notChecked,
  }) => FakeMailItem(
    text,
    subject: subject,
    from: MailContact(address, name),
    time: storyNow.subtract(ago),
    isUnread: isUnread,
    mark: mark,
  );
  return [
    FakeMailFolder(
      MailFolderKind.spam,
      mails: [
        lost,
        mail(
          const Duration(hours: 5),
          t('Your bank', 'Deine Bank'),
          'service@bank-login.example.com',
          t('Your account is locked', 'Dein Konto ist gesperrt'),
          isUnread: true,
          mark: SenderMark.isFalse,
        ),
        mail(
          const Duration(hours: 20),
          t('Prize Centre', 'Gewinnzentrale'),
          'win@prizes.example.net',
          t('You have won a kettle', 'Du hast einen Wasserkocher gewonnen'),
          isUnread: true,
        ),
        mail(
          const Duration(days: 2),
          '',
          'x7f3a9@mailer.example.com',
          t('Re: our talk', 'Re: unser Gespräch'),
        ),
        mail(
          const Duration(days: 4),
          t('Cheap Lamps', 'Lampen billig'),
          'lamps@offers.example.net',
          t('Only today', 'Nur heute'),
        ),
      ],
    ),
    FakeMailFolder(
      MailFolderKind.trash,
      mails: [
        mail(
          const Duration(days: 1),
          'Paul Ritter',
          'paul@example.net',
          t('Songbooks', 'Noten'),
          text: t(
            'Never mind, I have found them.',
            'Hat sich erledigt, ich habe sie gefunden.',
          ),
        ),
      ],
    ),
    FakeMailFolder(MailFolderKind.archive),
    FakeMailFolder(MailFolderKind.sent),
    FakeMailFolder(MailFolderKind.drafts),
    FakeMailFolder(MailFolderKind.own, name: t('Choir', 'Chor'), beyond: 2),
    FakeMailFolder(MailFolderKind.own, name: t('Bills', 'Rechnungen')),
    FakeMailFolder(
      MailFolderKind.own,
      name: t('Harz', 'Harz'),
      above: [t('Travel', 'Reisen')],
    ),
  ];
}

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

/// A shop from which Anna has ordered twice. What its mails say about the orders
/// stands in [layOrders].
const ordersTalk = 'mail:one:6';
const _ordersDomain = 'orders.lamps.example.net';

FakeMailTalk storyOrders(Story story) {
  final t = story.t;
  final name = t('Lamp Workshop', 'Lampenwerkstatt');
  FakeMailItem mail(
    Duration ago,
    String subject,
    String text, {
    SenderMark mark = SenderMark.none,
  }) => FakeMailItem(
    text,
    subject: subject,
    lane: subject,
    mark: mark,
    from: MailContact('post@$_ordersDomain', name),
    time: storyNow.subtract(ago),
  );
  return FakeMailTalk(
    ordersTalk,
    'post@$_ordersDomain',
    name: name,
    mails: [
      mail(
        const Duration(hours: 2),
        t('Your parcel is on its way', 'Dein Paket ist unterwegs'),
        t('It should be with you soon.', 'Es sollte bald bei dir sein.'),
      ),
      mail(
        const Duration(hours: 7),
        t('A light for the stairs', 'Ein Licht für die Treppe'),
        t(
          'Three small lamps that find their way by themselves.',
          'Drei kleine Lampen, die ihren Weg selbst finden.',
        ),
      ),
      mail(
        const Duration(days: 1, hours: 2),
        t('Your bill for 4711', 'Deine Rechnung zu 4711'),
        t('It is attached.', 'Sie liegt bei.'),
      ),
      mail(
        const Duration(days: 1, hours: 5),
        t('Thank you for order 4711', 'Danke für Bestellung 4711'),
        t('We are packing it now.', 'Wir packen sie gerade ein.'),
      ),
      mail(
        const Duration(days: 12),
        t('Delivered: 4650', 'Zugestellt: 4650'),
        t('It lies at your door.', 'Es liegt vor deiner Tür.'),
      ),
    ],
  );
}

/// The orders of [talk], a suggestion for them, and with [hasRule] the cards.
void layOrders(
  FakeMailDesk desk,
  FakeMailTalk talk,
  Story story, {
  bool hasRule = true,
}) {
  final t = story.t;
  final ids = desk.orders.idsIn(talk);
  OrderMail mail(int i, [Set<OrderValue> says = const {}]) => OrderMail(
    id: ids[i],
    subject: talk.mails[i].subject,
    time: talk.mails[i].time,
    mark: talk.mails[i].mark,
    says: says,
  );
  const rule = OrderRule(
    accountId: 'one',
    domain: _ordersDomain,
    readsData: true,
  );
  desk.orders
    ..cards = [
      OrderCard(
        talkId: talk.id,
        domain: _ordersDomain,
        number: '4711',
        status: OrderStatus.inTransit,
        price: const OrderPrice('84.50', 'EUR'),
        items: [
          OrderItem(
            t('Storm lantern, red', 'Sturmlaterne, rot'),
            count: 2,
            picture: Uri.https('img.lamps.example.net', '/lantern.jpg'),
          ),
          OrderItem(t('Wick, ten metres', 'Docht, zehn Meter')),
        ],
        mails: [
          mail(0, {OrderValue.status}),
          mail(2),
          mail(3, {OrderValue.items, OrderValue.price}),
        ],
      ),
      OrderCard(
        talkId: talk.id,
        domain: _ordersDomain,
        number: '4650',
        status: OrderStatus.delivered,
        price: const OrderPrice('19.90', 'EUR'),
        items: [OrderItem(t('Reading lamp', 'Leselampe'))],
        mails: [
          mail(4, {...OrderValue.values}),
        ],
      ),
    ]
    ..suggestions = [
      OrderSuggestion(rule: rule, mailCount: 4, newestMailId: ids.first),
    ]
    ..stored = [if (hasRule) rule];
}
