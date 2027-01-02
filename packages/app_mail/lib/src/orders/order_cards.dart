// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';

import 'order_pattern.dart';
import 'order_subjects.dart';
import 'slices.dart';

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

/// How much was done, for tests: the time that it takes says little about that.
final class OrderWork {
  /// Mails that were read from the vault, that a rule looked at, and cards that
  /// were put together.
  var read = 0, judged = 0, made = 0;
}

typedef _Place = (int talkId, OrderKey order);

/// The mails of one order, the newest first.
final class _Order {
  final own = <(OrderSource, OrderFacts)>[];
  final added = <OrderSource>[];

  /// Mails that say that the card was taken apart.
  final apart = <int>{};
}

typedef _Made = ({_Place place, OrderCard card, OrderSource newest});

/// Mails, and the cards that come of them. A mail that comes, goes or is another
/// one now touches only the orders that it belongs to, and a rule only the mails
/// of its domain. What comes out is the same as if all had been put in anew, in
/// whatever order.
final class OrderPile {
  OrderPile(this._nameOf, [OrderWork? work]) : _work = work ?? OrderWork();

  /// The ID of a conversation as the interface has it.
  final String Function(int talkId) _nameOf;
  final OrderWork _work;

  final _rules = <String, ({OrderRule rule, OrderPattern? pattern})>{};
  final _mails = <int, ({OrderSource mail, int talkId})>{};
  final _placesOf = <int, Set<_Place>>{};
  final _orders = <_Place, _Order>{};
  final _touched = <_Place>{};
  var _cards = <_Made>[], _apart = <_Made>[];

  Iterable<int> get mailIds => _mails.keys;

  /// Whether just this is here, in this conversation.
  bool has(OrderSource mail, int talkId) => switch (_mails[mail.mailId]) {
    null => false,
    final one => one.talkId == talkId && identical(one.mail, mail),
  };

  /// Returns the mails that have to be put in once more, see [put].
  List<({OrderSource mail, int talkId})> setRules(Iterable<OrderRule> rules) {
    final next = {for (final rule in rules) rule.domain: rule};
    final changed = {
      for (final domain in {...next.keys, ..._rules.keys})
        if (next[domain] != _rules[domain]?.rule) domain,
    };
    if (changed.isEmpty) return const [];
    for (final domain in changed) {
      _rules.remove(domain)?.pattern?.dispose();
      if (next[domain] case final rule?) {
        _rules[domain] = (
          rule: rule,
          pattern: switch (rule.pattern) {
            null => null,
            final source => OrderPattern.of(source),
          },
        );
      }
    }
    return [
      for (final one in _mails.values)
        if (changed.contains(one.mail.domain)) one,
    ];
  }

  /// In the place of what was here of this mail. [talkId] is the conversation as
  /// the list shows it.
  void put(OrderSource mail, int talkId) {
    remove(mail.mailId);
    _mails[mail.mailId] = (mail: mail, talkId: talkId);
    final places = <_Place>{};
    _Order at(OrderKey order) {
      final place = (talkId, order);
      places.add(place);
      _touched.add(place);
      return _orders[place] ??= _Order();
    }

    final found = <OrderKey>{};
    if (_rules[mail.domain] case (:final rule, :final pattern)) {
      _work.judged++;
      for (final facts in ordersByRule(rule, pattern, mail)) {
        final order = (domain: rule.domain, key: facts.key);
        if (!found.add(order)) continue;
        final hand = mail.hands[order];
        if (hand == OrderHand.out) continue;
        final all = at(order);
        if (hand == OrderHand.apart) all.apart.add(mail.mailId);
        _insert(all.own, (mail, facts), _newestFirst);
      }
    }
    for (final MapEntry(key: order, value: hand) in mail.hands.entries) {
      if (hand == OrderHand.into && !found.contains(order)) {
        _insert(at(order).added, mail, _compare);
      }
    }
    if (places.isNotEmpty) _placesOf[mail.mailId] = places;
  }

  void remove(int mailId) {
    _mails.remove(mailId);
    for (final place in _placesOf.remove(mailId) ?? const <_Place>{}) {
      _touched.add(place);
      _orders[place]!
        ..own.removeWhere((one) => one.$1.mailId == mailId)
        ..added.removeWhere((one) => one.mailId == mailId)
        ..apart.remove(mailId);
    }
  }

  /// Puts the cards together that something has touched, and returns all, the
  /// one with the newest mail first.
  Future<List<OrderCard>> cards(Slices slices) async {
    // Nothing is half done if something else is put in between.
    final touched = {..._touched};
    _touched.clear();
    if (touched.isEmpty) return [for (final one in _cards) one.card];
    final next = <_Made>[], apart = <_Made>[];
    for (final place in touched) {
      final order = _orders[place]!;
      if (order.own.isEmpty) {
        if (order.added.isEmpty) _orders.remove(place);
      } else {
        _work.made++;
        (order.apart.isEmpty ? next : apart).add(_card(place, order));
      }
      if (slices.rest() case final Future<void> pause) await pause;
    }
    Future<List<_Made>> merged(List<_Made> before, List<_Made> made) async {
      final all = [
        for (final one in before)
          if (!touched.contains(one.place)) one,
      ];
      for (final one in made) {
        _insert(all, one, _byNewest);
        if (slices.rest() case final Future<void> pause) await pause;
      }
      return all;
    }

    _cards = await merged(_cards, next);
    _apart = await merged(_apart, apart);
    return [for (final one in _cards) one.card];
  }

  /// Those that the user has taken apart, as [cards] has found them last.
  List<OrderCard> get apart => [for (final one in _apart) one.card];

  void close() => setRules(const []);

  /// Once a script speaks of an order, a mail that has only marks for it in its
  /// text is none of its mails: somebody else may have written them. The user can
  /// still put it there.
  static ({List<(OrderSource, OrderFacts)> own, List<OrderSource> added})
  _members(OrderKey key, _Order order) {
    final _Order(:own, :added) = order;
    bool isMark((OrderSource, OrderFacts) one) =>
        one.$2.voice == OrderVoice.marks;
    if (!own.any((one) => one.$2.voice == OrderVoice.script) ||
        !own.any(isMark)) {
      return (own: own, added: added);
    }
    return (
      own: [
        for (final one in own)
          if (!isMark(one)) one,
      ],
      added: [
        ...added,
        for (final one in own)
          if (isMark(one) && one.$1.hands[key] == OrderHand.into) one.$1,
      ]..sort(_compare),
    );
  }

  _Made _card(_Place place, _Order order) {
    final (:own, :added) = _members(place.$2, order);
    // What speaks of the whole order counts before a parcel or a bill.
    (OrderSource, OrderFacts)? newest(bool Function(OrderFacts) has) =>
        own.where((one) => one.$2.isWhole && has(one.$2)).firstOrNull ??
        own.where((one) => has(one.$2)).firstOrNull;
    final status = own.where((one) => one.$2.status != null).firstOrNull;
    final items = newest((one) => one.items.isNotEmpty);
    final price = newest((one) => one.price != null);
    OrderMail shown(OrderSource mail, {bool isByHand = false}) => OrderMail(
      id: '${mail.mailId}',
      subject: mail.subject,
      time: mail.received,
      mark: mail.mark,
      isByHand: isByHand,
      says: isByHand
          ? const {}
          : {
              if (status?.$1 == mail) OrderValue.status,
              if (items?.$1 == mail) OrderValue.items,
              if (price?.$1 == mail) OrderValue.price,
            },
    );
    final mails = <OrderMail>[];
    var next = 0;
    for (final (mail, _) in own) {
      while (next < added.length && _compare(added[next], mail) < 0) {
        mails.add(shown(added[next++], isByHand: true));
      }
      mails.add(shown(mail));
    }
    for (final mail in added.skip(next)) {
      mails.add(shown(mail, isByHand: true));
    }
    return (
      place: place,
      newest: own.first.$1,
      card: OrderCard(
        talkId: _nameOf(place.$1),
        domain: place.$2.domain,
        number: own.first.$2.number,
        status: status?.$2.status,
        price: price?.$2.price,
        items: items?.$2.items ?? const [],
        moreItems: items?.$2.moreItems ?? 0,
        mails: mails,
      ),
    );
  }
}

/// Where it belongs in [all], which is in its order.
void _insert<T>(List<T> all, T one, int Function(T a, T b) compare) {
  var (first, last) = (0, all.length);
  while (first < last) {
    final middle = (first + last) ~/ 2;
    compare(all[middle], one) <= 0 ? first = middle + 1 : last = middle;
  }
  all.insert(first, one);
}

int _byNewest(_Made a, _Made b) {
  final byMail = _compare(a.newest, b.newest);
  return byMail != 0
      ? byMail
      : '${a.card.domain} ${a.card.number}'.compareTo(
          '${b.card.domain} ${b.card.number}',
        );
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
  return number == null
      ? const []
      : [OrderFacts(number, voice: OrderVoice.subject)];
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
      if (one.voice != OrderVoice.script) 'voice': one.voice.name,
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
              voice:
                  OrderVoice.values.asNameMap()[one['voice']] ??
                  OrderVoice.script,
            ),
      ];
