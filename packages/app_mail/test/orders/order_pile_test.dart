// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Cards that are kept in step with the mails are the same as cards that are made
// anew, and a change costs only what it touches.
//
//     SEED=17 ROUNDS=1 dart test test/orders/order_pile_test.dart
import 'dart:io';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_mail/src/orders/order_cards.dart';
import 'package:app_mail/src/orders/slices.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import 'shops.dart';

int _number(String name, int otherwise) =>
    int.tryParse(Platform.environment[name] ?? '') ?? otherwise;

/// With everything that only this device knows, but for the numbers of mails.
List<String> _texts(List<OrderCard> cards) => [
  for (final card in cards)
    '${card.talkId} ${cardText(card)} '
        '${[for (final mail in card.mails) mail.says.map((one) => one.name)]}',
];

void main() {
  final seed = _number('SEED', 0);
  final rounds = _number('ROUNDS', 60);

  test('random changes give the same cards as beginning anew', () async {
    for (var round = 0; round < rounds; round++) {
      final random = Random(seed + round);
      const domains = ['a.example.com', 'b.example.com', 'c.example.com'];
      T one<T>(List<T> of) => of[random.nextInt(of.length)];
      OrderKey key() => (domain: one(domains), key: '${random.nextInt(5)}1');
      OrderRule rule(String domain) => OrderRule(
        accountId: 'one',
        domain: domain,
        readsData: random.nextBool(),
        words: [if (random.nextBool()) 'order'],
        pattern: random.nextInt(4) == 0 ? r'(\d+)$' : null,
        isOn: random.nextInt(5) > 0,
      );
      // A mail speaks in one way only, see `combined`.
      OrderSource mail(int id, OrderVoice voice) => OrderSource(
        mailId: id,
        domain: random.nextInt(9) == 0 ? null : one(domains),
        // No two are the same but for their numbers.
        subject:
            'Your order #${random.nextInt(5)}1 v${id}x${random.nextInt(99)}1',
        messageId: '$id',
        received: start.add(Duration(minutes: random.nextInt(6))),
        mark: SenderMark.none,
        isConfirmed: random.nextInt(5) > 0,
        facts: [
          for (var i = random.nextInt(3); i > 0; i--)
            OrderFacts(
              '${random.nextInt(5)}1',
              status: random.nextBool() ? one(OrderStatus.values) : null,
              price: random.nextBool()
                  ? OrderPrice('${random.nextInt(9)}', 'EUR')
                  : null,
              items: [if (random.nextBool()) OrderItem('${random.nextInt(9)}')],
              isWhole: random.nextBool(),
              voice: voice,
            ),
        ],
        hands: {if (random.nextInt(3) == 0) key(): one(OrderHand.values)},
      );
      final pile = OrderPile((talk) => '$talk');
      final mails = <int, (OrderSource, int)>{};
      var rules = <OrderRule>[];
      for (var step = 0; step < 40; step++) {
        for (var i = random.nextInt(4); i >= 0; i--) {
          final id = random.nextInt(25);
          switch (random.nextInt(8)) {
            case 0:
              mails.remove(id);
              pile.remove(id);
            case 1:
              rules = [
                for (final domain in domains)
                  if (random.nextInt(3) > 0) rule(domain),
              ];
              for (final (:mail, :talkId) in pile.setRules(rules)) {
                pile.put(mail, talkId);
              }
            case _:
              final next = mail(id, one(OrderVoice.values));
              final talk = random.nextInt(2);
              mails[id] = (next, talk);
              pile.put(next, talk);
              expect(pile.has(next, talk), isTrue);
              expect(pile.has(next, talk + 1), isFalse);
          }
        }
        final anew = OrderPile((talk) => '$talk')..setRules(rules);
        for (final (mail, talk) in mails.values.toList()..shuffle(random)) {
          anew.put(mail, talk);
        }
        expect(
          _texts(await pile.cards(Slices())),
          _texts(await anew.cards(Slices())),
          reason: 'SEED=${seed + round}, step $step',
        );
        expect(_texts(pile.apart), _texts(anew.apart));
        anew.close();
        // Marks say nothing beside a script, as if their mail were not here.
        for (final card in await pile.cards(Slices())) {
          bool speaks(OrderMail one, OrderVoice voice) {
            final mail = mails[int.parse(one.id)]!.$1;
            return ordersByRule(
              rules.firstWhere((rule) => rule.domain == card.domain),
              null,
              mail,
            ).any((facts) => facts.key == card.key && facts.voice == voice);
          }

          final own = card.mails.where((mail) => !mail.isByHand);
          if (own.any((mail) => speaks(mail, OrderVoice.script))) {
            expect(own.any((mail) => speaks(mail, OrderVoice.marks)), isFalse);
          }
        }
      }
      pile.close();
    }
  });
}
