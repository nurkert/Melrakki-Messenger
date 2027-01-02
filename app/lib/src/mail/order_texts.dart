// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_ui/app_ui.dart' show AppOrderFacts;
import 'package:intl/intl.dart';

import '../../l10n/generated/app_localizations.dart';
import '../shared/failure_text.dart';
import 'mail_texts.dart';

/// So many things stand on a card by their names.
const _mostItems = 4;

/// Only these signs stand for one currency.
const _signs = {'EUR': '€', 'GBP': '£'};

extension OrderTexts on AppLocalizations {
  /// The shop has chosen it, and it must not turn the words around it.
  String orderName(OrderCard card) => orderTitle(foreignName(card.number));

  String orderStatusOf(OrderStatus status) => switch (status) {
    OrderStatus.processing => orderStatusProcessing,
    OrderStatus.paymentDue => orderStatusPaymentDue,
    OrderStatus.inTransit => orderStatusInTransit,
    OrderStatus.pickupAvailable => orderStatusPickup,
    OrderStatus.delivered => orderStatusDelivered,
    OrderStatus.returned => orderStatusReturned,
    OrderStatus.cancelled => orderStatusCancelled,
    OrderStatus.problem => orderStatusProblem,
  };

  String orderPriceOf(OrderPrice price) {
    final cents = price.amount.split('.').elementAtOrNull(1)?.length ?? 0;
    final amount = NumberFormat.decimalPatternDigits(
      locale: localeName,
      decimalDigits: cents,
    ).format(num.parse(price.amount));
    return '$amount\u00A0${_signs[price.currency] ?? price.currency}';
  }

  AppOrderFacts orderFacts(OrderCard card) {
    final more = card.items.skip(_mostItems).length + card.moreItems;
    final isBare =
        card.status == null && card.price == null && card.items.isEmpty;
    return AppOrderFacts(
      title: orderName(card),
      status: card.status == null ? null : orderStatusOf(card.status!),
      warns: switch (card.status) {
        OrderStatus.problem || OrderStatus.paymentDue => true,
        _ => false,
      },
      items: [
        for (final item in card.items.take(_mostItems))
          item.count == 1
              ? foreignName(item.name)
              : orderItem(item.count, foreignName(item.name)),
        if (more > 0) orderMoreItems(more),
      ],
      price: card.price == null ? null : orderPriceOf(card.price!),
      // Its own words, because nothing here knows what they mean.
      words: isBare ? mailSubject(card.newest.subject) : null,
    );
  }

  /// What the card has from [mail]. Null if nothing.
  String? orderSaysOf(OrderMail mail) => mail.says.isEmpty
      ? null
      : orderSays(
          [
            for (final value in OrderValue.values)
              if (mail.says.contains(value))
                switch (value) {
                  OrderValue.status => orderValueStatus,
                  OrderValue.items => orderValueItems,
                  OrderValue.price => orderValuePrice,
                },
          ].join(', '),
        );

  /// How a rule finds orders, each way in a sentence.
  List<String> orderWays(OrderRule rule) => [
    if (rule.readsData) orderRuleDataShort,
    if (rule.words.isNotEmpty)
      orderRuleWordsShort(foreignName(rule.words.join(', '))),
    if (rule.pattern != null) orderRulePatternShort,
  ];
}
