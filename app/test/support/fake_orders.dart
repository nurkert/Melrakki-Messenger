// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';

import 'fake_mail.dart';

/// Orders as a test has written them down. A card shows while there is a rule for
/// its domain that is switched on.
final class FakeOrders implements OrderDesk {
  FakeOrders(this._desk);

  final FakeMailDesk _desk;
  List<OrderCard> cards = [];
  List<OrderSuggestion> suggestions = [];
  List<OrderRule> stored = [];
  MailFailure? failure;
  final _updates = StreamController<void>.broadcast(sync: true);

  /// The numbers of mails in the order in which they stand in [talk], newest
  /// first.
  List<String> idsIn(FakeMailTalk talk) => [
    for (final mail in talk.mails) _desk.idOf(mail),
  ];

  @override
  Stream<void> get updates => _updates.stream;

  void _fail() {
    final failure = this.failure;
    this.failure = null;
    if (failure != null) throw MailException(failure);
  }

  OrderUndo _done(String said) {
    _desk.said.add(said);
    _updates.add(null);
    return () async {};
  }

  /// Runs [change], and brings everything back with the way back.
  Future<OrderUndo> _change(String said, void Function() change) async {
    _fail();
    final (cardsBefore, suggested, rulesBefore) = (cards, suggestions, stored);
    change();
    _done(said);
    return () async {
      cards = cardsBefore;
      suggestions = suggested;
      stored = rulesBefore;
      _done('undo $said');
    };
  }

  @override
  Future<List<OrderCard>> cardsIn(String talkId) async => [
    for (final card in cards)
      if (card.talkId == talkId &&
          stored.any((rule) => rule.domain == card.domain && rule.isOn))
        card,
  ];

  @override
  Future<OrderSuggestion?> suggestionFor(String talkId) async {
    final ids = {
      for (final talk in _desk.stored)
        if (talk.id == talkId) ...idsIn(talk),
    };
    return suggestions
        .where(
          (one) =>
              ids.contains(one.newestMailId) &&
              stored.every((rule) => rule.domain != one.rule.domain),
        )
        .firstOrNull;
  }

  @override
  Future<List<OrderRule>> rules() async => [...stored];

  @override
  Future<OrderPreview> preview(OrderRule rule) async {
    _fail();
    if (rule.pattern?.contains('(') == false) {
      throw const MailException(MailFailure.refused);
    }
    final found = [
      for (final card in cards)
        if (card.domain == rule.domain) card,
    ];
    return (
      cards: found.take(3).toList(),
      cardCount: found.length,
      mailCount: found.fold(0, (all, card) => all + card.mails.length),
    );
  }

  @override
  Future<OrderUndo> save(OrderRule rule) => _change(
    'rule ${rule.domain} data:${rule.readsData} words:${rule.words.join('+')} '
    'pattern:${rule.pattern} on:${rule.isOn}',
    () => stored = [...stored.where((one) => one.domain != rule.domain), rule],
  );

  @override
  Future<OrderUndo> remove(OrderRule rule) => _change(
    'no rule ${rule.domain}',
    () => stored = [...stored.where((one) => one.domain != rule.domain)],
  );

  @override
  Future<OrderUndo> decline(OrderSuggestion suggestion) => _change(
    'declined ${suggestion.rule.domain}',
    () => suggestions = [...suggestions.where((one) => one != suggestion)],
  );

  OrderCard _with(OrderCard card, List<OrderMail> mails) => OrderCard(
    talkId: card.talkId,
    domain: card.domain,
    number: card.number,
    status: card.status,
    price: card.price,
    items: card.items,
    moreItems: card.moreItems,
    mails: mails,
  );

  @override
  Future<OrderUndo> put(String mailId, OrderCard card) =>
      _change('put $mailId to ${card.number}', () {
        final mail = [for (final talk in _desk.stored) ...talk.mails]
            .firstWhere((mail) => _desk.idOf(mail) == mailId);
        cards = [
          for (final one in cards)
            one.id != card.id
                ? one
                : _with(
                    one,
                    [
                      ...one.mails,
                      OrderMail(
                        id: mailId,
                        subject: mail.subject,
                        time: mail.time,
                        mark: mail.mark,
                        isByHand: true,
                      ),
                    ]..sort((a, b) => b.time.compareTo(a.time)),
                  ),
        ];
      });

  @override
  Future<OrderUndo> takeOut(String mailId, OrderCard card) =>
      _change('took $mailId out of ${card.number}', () {
        cards = [
          for (final one in cards)
            one.id != card.id
                ? one
                : _with(one, [
                    for (final mail in one.mails)
                      if (mail.id != mailId) mail,
                  ]),
        ];
      });

  @override
  Future<OrderUndo> takeApart(OrderCard card) => _change(
    'took ${card.number} apart',
    () => cards = [...cards.where((one) => one.id != card.id)],
  );
}
