// SPDX-License-Identifier: AGPL-3.0-or-later
import '../chat/account.dart';

/// How the connection is encrypted. There is deliberately no way without.
enum TransportSecurity { tls, startTls }

final _host = RegExp(
  r'^(?=.{1,253}$)[A-Za-z0-9]([A-Za-z0-9.:-]*[A-Za-z0-9])?$',
);

/// Where a server of a mail account is reached.
final class MailServer {
  MailServer({required this.host, required this.port, required this.security}) {
    if (!_host.hasMatch(host) || port < 1 || port > 65535) {
      throw const AccountException.refused(RefusalReason.invalidInput);
    }
  }

  final String host;
  final int port;
  final TransportSecurity security;

  @override
  bool operator ==(Object other) =>
      other is MailServer &&
      other.host == host &&
      other.port == port &&
      other.security == security;

  @override
  int get hashCode => Object.hash(host, port, security);
}

/// Whom or what a conversation of mails is with. The names are in the database.
enum ConversationKind {
  /// One address, however its domain and the capitals from A to Z are written.
  /// Whether two addresses are one person only the user can say.
  person,

  /// A mailing list, by its `List-Id`.
  list,

  /// The user wrote it and named nobody else.
  self,

  /// Mails of which nobody can say who wrote them: without one clear address,
  /// or with one that was shown to be false. Each stands alone.
  unclear,
}

/// Why a mail is not verified. Each has a sentence of its own,
/// and the first one of a verdict is the most important. The names are in the
/// database.
enum VerdictReason {
  /// It has no sender, several, or one that programs read differently.
  noClearSender,

  /// It is written so that programs read it differently: a header twice, line
  /// ends of several kinds, or more headers than anybody needs.
  oddStructure,

  /// Characters that nobody can see in the name of the sender or the subject.
  hiddenCharacters,

  /// The provider says that it does not come from the domain in `From`.
  providerDenies,

  /// Neither the provider nor a signature says anything about it.
  noProof,

  /// Another domain has signed it, not the one in `From`.
  otherDomain,

  /// The domain in `From` is one under which anybody can have a name.
  sharedDomain,

  /// It came through a mailing list or was passed on, which often breaks the
  /// signature of an honest mail.
  passedOn,

  /// It is not as it was signed.
  changed,

  /// Its signature was only good until a day that is over.
  expired,

  /// The domain does not have the key of the signature, or not any more.
  noKey,

  /// The key is too weak, only for trying out, or not for mails.
  badKey,

  /// The signature cannot be read, or leaves a part of the text open.
  badSignature,

  /// The signature does not cover the sender, the subject or the date.
  openHeaders,

  /// The signature does not cover how the text is to be read, so somebody else
  /// may have changed what it seems to say.
  openContent,

  /// The name server has not answered. It is asked again later.
  noAnswer,

  /// Too large, or too many signatures.
  tooMuch,

  /// The name of the sender holds an address, and not the one behind it.
  addressInName,

  /// The name of somebody to whom the user has written, at another address.
  knownName,

  /// A domain that looks like one to which the user has written.
  lookalikeDomain,

  /// A domain in letters of several alphabets that nobody mixes, or in those of
  /// another one that look like ours.
  disguisedDomain,

  /// It says that it is from the user.
  saysItIsYou,
}

/// What has to stand on a mail, so that none joins a conversation in silence.
enum SenderMark {
  none,

  /// Nobody has looked yet.
  notChecked,

  /// "Sender not confirmed".
  notConfirmed,

  /// Found to be false. It stands in no person's conversation.
  isFalse,
}
