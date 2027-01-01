// SPDX-License-Identifier: AGPL-3.0-or-later
import '../content/mail_head.dart' show MailDomain;
import 'filing_rules.dart';

/// Where Apple's "Hide My Email" passes mails on. Everybody shares them.
const _cloud = 'icloud.com', _relay = 'privaterelay.appleid.com';

/// Who most likely stands behind an address that Apple's "Hide My Email" has put
/// in place of a sender, such as
/// `support_at_hut-example_org_24abcdefgh1998_1dc45c31@icloud.com`, or null if
/// [address] does not have that shape.
///
/// For showing only, and never proof of who wrote a mail: whoever can make up a
/// sender can make up one of this shape too. The real address is the one that is
/// written to and that stands in the details.
///
/// Every dot of the domain is known, because no host name has a `_`. Before the
/// `@` a `_` can have been another sign, so it stays as it is.
({String local, String domain})? hiddenSender(String address) {
  final at = address.lastIndexOf('@');
  if (at < 0) return null;
  final ending = switch (address.substring(at + 1).toLowerCase()) {
    _cloud => _ofCloud,
    _relay => _ofRelay,
    _ => null,
  };
  final written = address.substring(0, at);
  final end = ending?.firstMatch(written)?.start;
  if (end == null) return null;
  final name = written.substring(0, end);
  // The last one: a local part can hold this too, and so can only a domain with
  // a part that is called "at". Its owner is the same either way.
  final middle = name.lastIndexOf(_at);
  if (middle < 1) return null;
  final labels = name.substring(middle + _at.length).toLowerCase().split('_');
  if (labels.length < 2 ||
      !labels.every(_label.hasMatch) ||
      !_top.hasMatch(labels.last)) {
    return null;
  }
  final domain = labels.join('.');
  if (MailDomain.of(domain).registrable == null) return null;
  return (local: name.substring(0, middle), domain: domain);
}

const _at = '_at_';

/// Letters and digits by chance, in two parts, the last one with eight. Nobody
/// can choose such an address: a name at iCloud has 20 characters at most, and
/// the shortest of these has 27. So both parts have to be there.
final _ofCloud = RegExp(r'_[A-Za-z0-9]{8,24}_[A-Za-z0-9]{8}$');

/// Here the second part can be missing. What is left has to end like a domain,
/// so the first part has to hold a digit there, which no top domain does.
final _ofRelay = RegExp(
  r'_(?=[A-Za-z]*[0-9])[A-Za-z0-9]{6,}(?:_[A-Za-z0-9]{8})?$',
);
final _label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
final _top = RegExp(r'^(?:[a-z]{2,63}|xn--[a-z0-9-]+)$');

/// Whether a recipient is the user, behind an address of "Hide My Email". Apple
/// gives these no other name.
bool isHiddenAddress(String address, String name) =>
    name.trim().toLowerCase() == 'hide my email' &&
    const {
      _cloud,
      _relay,
    }.contains(address.substring(address.lastIndexOf('@') + 1).toLowerCase());

/// The owner of the domain from which [address] writes, also through a relay.
/// Null where everybody can have an address, so that it says nothing about who
/// belongs together.
String? houseOf(String address) {
  final hidden = hiddenSender(address);
  final owner = ownerOf(hidden == null ? address : 'x@${hidden.domain}');
  return owner == null || isPersonalDomain(owner) ? null : owner;
}

/// Whether two addresses are of one house: the same one, or at the same owner of
/// a domain where not everybody can have one.
bool isSameHouse(String one, String other) {
  if (one.toLowerCase() == other.toLowerCase()) return true;
  final house = houseOf(one);
  return house != null && house == houseOf(other);
}
