// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'mail_providers.dart';

/// The orders of one conversation, as they are now.
@immutable
final class OrdersHere {
  const OrdersHere({this.cards = const [], this.suggestion});

  final List<OrderCard> cards;
  final OrderSuggestion? suggestion;

  /// The cards that stand at the mail [id].
  List<OrderCard> at(String id) => [
    for (final card in cards)
      if (card.newest.id == id) card,
  ];

  /// The cards to which the mail [id] belongs. [isByHand] are those to which the
  /// user has put it.
  List<OrderCard> of(String id, {bool isByHand = false}) => [
    for (final card in cards)
      if (card.mails.any((mail) => mail.id == id && mail.isByHand == isByHand))
        card,
  ];
}

/// Worked out anew with each change of the mails. Nothing of it where there is
/// no mail, or while the vault closes.
final ordersInProvider = StreamProvider.autoDispose.family<OrdersHere, String>((
  ref,
  talkId,
) async* {
  final orders = ref.watch(mailDeskProvider)?.orders;
  if (orders == null) return;
  // What changes while it is read is not missed.
  final changes = StreamController<void>();
  final heard = orders.updates.listen(changes.add);
  ref.onDispose(() {
    unawaited(heard.cancel());
    unawaited(changes.close());
  });
  Future<OrdersHere?> read() async {
    try {
      return OrdersHere(
        cards: await orders.cardsIn(talkId),
        suggestion: await orders.suggestionFor(talkId),
      );
    } on MailException {
      return null;
    }
  }

  if (await read() case final first?) yield first;
  await for (final _ in changes.stream) {
    if (await read() case final next?) yield next;
  }
});
