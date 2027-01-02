// SPDX-License-Identifier: AGPL-3.0-or-later
import 'filing_rules.dart';
import 'hidden_senders.dart';
import 'sender_names.dart';

/// What an address is for, as its part before the @ says.
enum SenderKind {
  newsletter,
  offers,
  security,
  account,
  billing,
  orders,
  bookings,
  delivery,
  support,

  /// Nobody reads answers there, and it says no more.
  notices,
}

/// The first one that fits counts.
const _kinds = {
  SenderKind.newsletter: {'digest', 'news', 'newsletter'},
  SenderKind.offers: {
    'angebot', 'angebote', 'deals', 'marketing', 'offer', 'offers', //
    'promo', 'promotion', 'promotions',
  },
  SenderKind.security: {
    'login', 'password', 'secure', 'security', 'sicherheit', //
    'verification', 'verify',
  },
  SenderKind.account: {'account', 'accounts', 'konto'},
  SenderKind.billing: {
    'billing', 'buchhaltung', 'invoice', 'invoices', 'payment', //
    'payments', 'rechnung', 'rechnungen',
  },
  SenderKind.orders: {'bestellung', 'bestellungen', 'order', 'orders'},
  SenderKind.bookings: {
    'booking', 'bookings', 'buchung', 'buchungen', 'reservation', //
    'reservations', 'reservierung',
  },
  SenderKind.delivery: {
    'delivery', 'lieferung', 'shipment', 'shipping', 'versand', //
  },
  SenderKind.support: {
    'care', 'customerservice', 'help', 'helpdesk', 'hilfe', //
    'kundendienst', 'kundenservice', 'support',
  },
  SenderKind.notices: {
    'alert', 'alerts', 'benachrichtigung', 'benachrichtigungen', //
    'notification', 'notifications', 'notify', 'reminder', 'update',
    'updates',
  },
};

final _identities = Identities();
final _between = RegExp('[._+-]+');
final _numberAtEnd = RegExp(r'(?<=[a-z])\d{1,3}$');
final _code = RegExp('[._+-](?=[^._+-]*[0-9])[^@]*\$');

/// Under which address the mails from [address] stand together in a
/// conversation, or null if it is none. For comparing and showing, never for
/// writing.
///
/// It is the one that a reader sees: who stands behind "Hide My Email" is the
/// same as without it. A service that gives each mail an address of its own,
/// such as `no-reply-7f3a9c@`, has one and not hundreds.
String? senderLane(String address) {
  final identity = _identities.of(switch (hiddenSender(address)) {
    null => address,
    (:final local, :final domain) => '$local@$domain',
  });
  if (identity == null) return null;
  final at = identity.lastIndexOf('@');
  final local = identity.substring(0, at);
  final short = local.replaceFirst(_code, '');
  return short != local && isNobody(short)
      ? '$short${identity.substring(at)}'
      : identity;
}

/// Whether a program or an office writes from [address], and nobody in
/// particular, as far as its part before the @ says. Somebody may be called like
/// an office, so this is only for what is offered.
bool isOfService(String address) {
  final lane = senderLane(address);
  return lane == null || namesOffice(lane.substring(0, lane.lastIndexOf('@')));
}

/// Null if [address] does not say what it is for. Only for naming it: anybody
/// can call an address `security`.
SenderKind? senderKind(String address) {
  final lane = senderLane(address);
  if (lane == null) return null;
  final local = lane.substring(0, lane.lastIndexOf('@'));
  final words = [
    for (final word in local.split(_between))
      word.replaceFirst(_numberAtEnd, ''),
  ];
  for (final MapEntry(:key, :value) in _kinds.entries) {
    if (words.any(value.contains)) return key;
  }
  return isNobody(local) ? SenderKind.notices : null;
}
