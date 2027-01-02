// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';

import 'order_pattern.dart';
import 'order_subjects.dart';

/// What the user has done with a mail by hand. The names are in the database.
enum OrderHand {
  /// Put to a card.
  into,

  /// Taken out of it.
  out,

  /// The card was taken apart. As long as one of its mails says so there is
  /// none.
  apart,
}

/// Which order is meant. The domain is a part of it: a number alone is nothing.
typedef OrderKey = ({String domain, String key});

/// All that a mail has to do with orders.
final class OrderSource {
  const OrderSource({
    required this.mailId,
    required this.talkId,
    required this.domain,
    required this.subject,
    required this.received,
    required this.mark,
    required this.isConfirmed,
    this.facts = const [],
    this.hands = const {},
    this.messageId,
  });

  final int mailId;

  /// The conversation as the list shows it.
  final int talkId;

  /// In `From`, in small letters. Null if it has none that can be compared.
  final String? domain;
  final String subject;
  final DateTime received;
  final SenderMark mark;

  /// Somebody has looked, and [domain] stands for this mail.
  final bool isConfirmed;
  final List<OrderFacts> facts;
  final Map<OrderKey, OrderHand> hands;
  final String? messageId;
}

/// A card and the conversation in which it is.
typedef PlacedCard = ({
  int talkId,
  String domain,
  String number,
  OrderStatus? status,
  OrderPrice? price,
  List<OrderItem> items,
  int moreItems,
  List<({OrderSource mail, bool isByHand})> mails,
});

/// What [rule] finds in [mail]. Nothing in one that is not confirmed, or that is
/// from any other domain, whatever it says. [pattern] is that of the rule.
List<OrderFacts> ordersByRule(
  OrderRule rule,
  OrderPattern? pattern,
  OrderSource mail,
) {
  if (!rule.isOn || !mail.isConfirmed || mail.domain != rule.domain) {
    return const [];
  }
  if (rule.readsData && mail.facts.isNotEmpty) return mail.facts;
  final number =
      pattern?.numberIn(mail.subject) ?? numberBehind(mail.subject, rule.words);
  return number == null ? const [] : [OrderFacts(number)];
}

/// Puts the cards together. The same mails give the same cards, in whatever
/// order they came and are handed in.
List<PlacedCard> orderCards(
  Iterable<OrderRule> rules,
  Iterable<OrderSource> mails,
) {
  final byDomain = {
    for (final rule in rules)
      rule.domain: (
        rule: rule,
        pattern: switch (rule.pattern) {
          null => null,
          final source => OrderPattern.of(source),
        },
      ),
  };
  final own = <(int, OrderKey), List<(OrderSource, OrderFacts)>>{};
  final added = <(int, OrderKey), List<OrderSource>>{};
  final apart = <(int, OrderKey)>{};
  for (final mail in mails) {
    final found = <OrderKey>{};
    if (byDomain[mail.domain] case (:final rule, :final pattern)) {
      for (final facts in ordersByRule(rule, pattern, mail)) {
        final order = (domain: rule.domain, key: facts.key);
        final place = (mail.talkId, order);
        if (!found.add(order)) continue;
        switch (mail.hands[order]) {
          case OrderHand.out:
            continue;
          case OrderHand.apart:
            apart.add(place);
          case OrderHand.into || null:
            break;
        }
        (own[place] ??= []).add((mail, facts));
      }
    }
    for (final MapEntry(key: order, value: hand) in mail.hands.entries) {
      if (hand == OrderHand.into && !found.contains(order)) {
        (added[(mail.talkId, order)] ??= []).add(mail);
      }
    }
  }
  for (final (rule: _, :pattern) in byDomain.values) {
    pattern?.dispose();
  }
  final cards = [
    for (final MapEntry(key: place, value: some) in own.entries)
      if (!apart.contains(place))
        _card(place, some..sort(_newestFirst), added[place] ?? const []),
  ];
  return cards..sort((a, b) {
    final one = a.mails.firstWhere((mail) => !mail.isByHand).mail;
    final other = b.mails.firstWhere((mail) => !mail.isByHand).mail;
    final byMail = _compare(one, other);
    return byMail != 0
        ? byMail
        : '${a.domain} ${a.number}'.compareTo('${b.domain} ${b.number}');
  });
}

int _newestFirst((OrderSource, OrderFacts) a, (OrderSource, OrderFacts) b) {
  final byMail = _compare(a.$1, b.$1);
  return byMail != 0
      ? byMail
      : jsonEncode(factsJson([b.$2])).compareTo(jsonEncode(factsJson([a.$2])));
}

/// By what the mails themselves are, never by the numbers that they have on this
/// device: those say in which order they came.
int _compare(OrderSource a, OrderSource b) {
  final byTime = b.received.compareTo(a.received);
  if (byTime != 0) return byTime;
  final byId = (b.messageId ?? '').compareTo(a.messageId ?? '');
  return byId != 0 ? byId : b.subject.compareTo(a.subject);
}

PlacedCard _card(
  (int, OrderKey) place,
  List<(OrderSource, OrderFacts)> own,
  List<OrderSource> added,
) {
  final facts = [for (final (_, one) in own) one];
  // What speaks of the whole order counts before a parcel or a bill.
  OrderFacts? newest(bool Function(OrderFacts) has) =>
      facts.where((one) => one.isWhole && has(one)).firstOrNull ??
      facts.where(has).firstOrNull;
  final items = newest((one) => one.items.isNotEmpty);
  return (
    talkId: place.$1,
    domain: place.$2.domain,
    number: facts.first.number,
    status: facts.map((one) => one.status).nonNulls.firstOrNull,
    price: newest((one) => one.price != null)?.price,
    items: items?.items ?? const [],
    moreItems: items?.moreItems ?? 0,
    mails: [
      for (final (mail, _) in own) (mail: mail, isByHand: false),
      for (final mail in added) (mail: mail, isByHand: true),
    ]..sort((a, b) => _compare(a.mail, b.mail)),
  );
}

// How the facts of a mail are stored.

List<Object?> factsJson(List<OrderFacts> facts) => [
  for (final one in facts)
    {
      'number': one.number,
      'status': ?one.status?.name,
      if (one.price case final price?) ...{
        'amount': price.amount,
        'currency': price.currency,
      },
      if (one.items.isNotEmpty)
        'items': [
          for (final item in one.items)
            {
              'name': item.name,
              if (item.count != 1) 'count': item.count,
              if (item.picture case final picture?) 'picture': '$picture',
            },
        ],
      if (one.moreItems > 0) 'more': one.moreItems,
      if (!one.isWhole) 'part': true,
    },
];

List<OrderFacts> factsIn(String? text) => text == null
    ? const []
    : [
        for (final one in jsonDecode(text) as List<Object?>)
          if (one case {'number': final String number})
            OrderFacts(
              number,
              status: OrderStatus.values.asNameMap()[one['status']],
              price: switch (one) {
                {
                  'amount': final String amount,
                  'currency': final String currency,
                } =>
                  OrderPrice(amount, currency),
                _ => null,
              },
              items: [
                for (final item
                    in one['items'] as List<Object?>? ?? const <Object?>[])
                  if (item case {'name': final String name})
                    OrderItem(
                      name,
                      count: item['count'] as int? ?? 1,
                      picture: switch (item['picture']) {
                        final String address => Uri.tryParse(address),
                        _ => null,
                      },
                    ),
              ],
              moreItems: one['more'] as int? ?? 0,
              isWhole: one['part'] != true,
            ),
      ];
