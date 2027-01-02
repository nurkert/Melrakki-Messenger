// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Orders, from signed mails at a real server to the card and back:
//   sh tool/with_mail_server.sh sh -c 'cd app && flutter test test/mail_hands'

import 'dart:convert';

import 'package:app_ui/app_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/list_server.dart';
import '../support/mail_hands.dart';

/// A page that says [data] to programs.
String _page(String words, Map<String, Object?> data) =>
    '<html><head><script type="application/ld+json">'
    '${jsonEncode({'@context': 'http://schema.org', ...data})}</script></head>'
    '<body><p>$words</p></body></html>';

Map<String, Object?> _order(String status, [String? price]) => {
  '@type': 'Order',
  'orderNumber': '4711',
  'orderStatus': 'http://schema.org/$status',
  'priceCurrency': 'EUR',
  'price': ?price,
  if (price != null)
    'acceptedOffer': {
      '@type': 'Offer',
      'itemOffered': {'@type': 'Product', 'name': 'Storm lantern'},
    },
};

void main() {
  testWidgets(
    'three signed mails become a card after a yes, a forged one changes '
    'nothing, and all of it goes back',
    (tester) async {
      const shop = 'Lantern Shop <orders@example.com>';
      late SignedMails signed;
      await tester.runAsync(
        () async => signed = await SignedMails.make(
          [
            for (final subject in ['Thank you', 'Packed', 'On its way'])
              (from: shop, subject: subject, head: const {}),
          ],
          pages: {
            'Thank you': _page('Thanks', _order('OrderProcessing', '59.80')),
            'Packed': _page('It is packed', _order('OrderProcessing')),
            'On its way': _page('Look out', _order('OrderInTransit')),
          },
        ),
      );
      final hands = await MailHands.open(tester, keys: signed.keys);
      await hands.bring([
        ...signed.mails,
        letter(
          from: shop,
          subject: 'Pay again',
          type: 'text/html; charset=utf-8',
          body: _page('Pay here', _order('OrderProblem', '999')),
        ),
      ]);
      await hands.addAccount();
      await hands.openTalk('Lantern Shop');
      await hands.shows('3 mails from');
      expect(find.byType(AppOrderCard), findsNothing);
      await hands.pressText('See as cards');
      await hands.shows('1 order in 3 mails');
      await hands.pressText('Make cards');
      await hands.comes(
        'the card',
        () => find.byType(AppOrderCard).evaluate().length == 1,
      );
      for (final words in ['There is a problem', '999']) {
        expect(said(words), findsNothing, reason: words);
      }
      expect(said('Storm lantern'), findsOneWidget);
      expect(said('59.80'), findsOneWidget);
      // The forged one stands beside it, with its mark.
      expect(said('Pay here'), findsWidgets);
      await hands.pressText('Undo');
      await hands.comes(
        'no card',
        () => find.byType(AppOrderCard).evaluate().isEmpty,
      );
      await hands.shows('3 mails from');
    },
    skip: noServers != null,
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
