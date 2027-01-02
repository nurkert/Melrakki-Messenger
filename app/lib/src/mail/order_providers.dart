// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'mail_providers.dart';

/// The orders of one conversation, as they are now, and where they stand among
/// the mails that are shown.
final class OrdersHere {
  OrdersHere({this.cards = const [], this.apart = const [], this.suggestion});

  final List<OrderCard> cards;

  /// Those that the user has taken apart. Their mails stand alone.
  final List<OrderCard> apart;
  final OrderSuggestion? suggestion;

  /// By the mails that belong to them, in the order of [cards].
  late final _own = _byMail(isByHand: false);
  late final _added = _byMail(isByHand: true);

  Map<String, List<OrderCard>> _byMail({required bool isByHand}) {
    final result = <String, List<OrderCard>>{};
    for (final card in cards) {
      for (final mail in card.mails) {
        if (mail.isByHand == isByHand) (result[mail.id] ??= []).add(card);
      }
    }
    return result;
  }

  List<MailItem>? _shown;
  var _places = const <String, List<OrderCard>>{};

  /// The cards that stand at the mail [id] of [shown]: each at its newest one
  /// that is among them. With only one address shown that can be an older one.
  List<OrderCard> at(String id, List<MailItem> shown) {
    if (!identical(shown, _shown)) {
      _shown = shown;
      final ids = {for (final mail in shown) mail.id};
      _places = {};
      for (final card in cards) {
        final place = card.mails
            .where((mail) => !mail.isByHand && ids.contains(mail.id))
            .firstOrNull;
        if (place != null) (_places[place.id] ??= []).add(card);
      }
    }
    return _places[id] ?? const [];
  }

  /// The cards to which the mail [id] belongs. [isByHand] are those to which the
  /// user has put it.
  List<OrderCard> of(String id, {bool isByHand = false}) =>
      (isByHand ? _added : _own)[id] ?? const [];

  /// The cards that the mail [id] would be a part of if they had not been taken
  /// apart.
  List<OrderCard> apartOf(String id) => [
    for (final card in apart)
      if (card.mails.any((mail) => mail.id == id && !mail.isByHand)) card,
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
        apart: await orders.apartIn(talkId),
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
