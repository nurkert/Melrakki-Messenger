// SPDX-License-Identifier: AGPL-3.0-or-later
import '../store/mail_values.dart';
import 'filing_rules.dart';
import 'hidden_senders.dart';

/// A mail that somebody else wrote, as far as it says whose logo its
/// conversation may have.
typedef LogoWitness = ({
  MailAddress? from,

  /// Null as long as nobody has looked.
  VerdictResult? verdict,

  /// A look at its sender is still to come by itself.
  bool isToBeChecked,
});

/// The owner of the domain whose logo may stand for a conversation with the
/// mails [newest], and an address there by which its name can be looked at. Null
/// where there is none or where a logo would claim too much.
///
/// A logo speaks for a domain, so the domain has to have spoken:
/// - Once a mail was confirmed, the conversation has the logo. One that is not
///   confirmed and comes later stands there as well, with its words below it.
/// - If mails were looked at and none was confirmed, there is no logo: anybody
///   could have put the name of a known company into them.
/// - Mails of which nobody could say anything, such as all that were there before
///   the account, have it. They lie among the mails that the provider took for
///   honest, and without them a new account would show none for weeks.
/// - What was found to be false stands with the unclear senders, which never have
///   one.
///
/// Several addresses that are one conversation have the logo of their house. If
/// the user has joined different houses, it is that of the newest mail, and only
/// the mails from there speak for it.
///
/// A list has one only if a single address writes to it, as with a letter to
/// customers. Where people talk, it is the logo of none of them.
({String domain, MailAddress from})? logoOwner(
  ConversationKind kind,
  List<LogoWitness> newest,
) {
  if (kind != ConversationKind.person && kind != ConversationKind.list ||
      newest.isEmpty) {
    return null;
  }
  final identities = Identities();
  final senders = {
    for (final mail in newest)
      mail.from == null ? null : identities.of(mail.from!.address),
  };
  final from = newest.first.from;
  if (from == null || senders.contains(null)) return null;
  if (kind == ConversationKind.list && senders.length != 1) return null;
  final domain = houseOf(from.address);
  if (domain == null) return null;
  final ofHouse = [
    for (final mail in newest)
      if (houseOf(mail.from!.address) == domain) mail,
  ];
  final isConfirmed = ofHouse.any(
    (mail) => mail.verdict == VerdictResult.verified,
  );
  final isUnknown =
      ofHouse.every((mail) => mail.verdict == null) &&
      ofHouse.any((mail) => !mail.isToBeChecked);
  if (!isConfirmed && !isUnknown) return null;
  // A name that holds an address says that it is somebody else.
  if (ofHouse.any((mail) => mail.from!.name.contains('@'))) return null;
  // Behind a relay the domain that is shown counts, not that of the relay.
  final hidden = hiddenSender(from.address);
  final shown = hidden == null
      ? from
      : MailAddress.of('${hidden.local}@${hidden.domain}', from.name);
  return shown == null ? null : (domain: domain, from: shown);
}
