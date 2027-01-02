// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart' show hiddenSender, realName;

import '../../l10n/generated/app_localizations.dart';
import '../shared/failure_text.dart';
import 'begun_text.dart';

/// A mail address somebody may have typed.
final _typed = RegExp(
  r'^[^\s@<>(),;:"\[\]\\]+@[^\s@<>(),;:"\[\]\\]+\.[^\s@<>(),;:"\[\]\\.]{2,}$',
);

/// [text] as an address to write to, or null.
String? mailAddressIn(String text) {
  final trimmed = text.trim();
  return trimmed.length <= 320 && _typed.hasMatch(trimmed) ? trimmed : null;
}

/// The addresses in a field for several, with commas, semicolons or blanks
/// between them, also as other programs copy them: `Ben <ben@example.org>`.
/// What is none is in `bad`, as it was typed.
({List<String> good, List<String> bad}) mailAddressesIn(String text) {
  final good = <String>[], bad = <String>[];
  for (final piece in text.split(RegExp('[,;\n]'))) {
    final trimmed = piece.trim();
    if (trimmed.isEmpty) continue;
    final named = RegExp('<([^<>]*)>\$').firstMatch(trimmed)?.group(1);
    final some = named == null ? trimmed.split(RegExp(r'\s+')) : [named];
    final found = [for (final one in some) ?mailAddressIn(one)];
    found.length == some.length ? good.addAll(found) : bad.add(trimmed);
  }
  return (good: good, bad: bad);
}

final _deaf = RegExp(
  r'^(?:[a-z0-9]+[._-])*(?:no|not|non|dont|do[._-]?not)[._-]?(?:answer|antwort|reply|responder?)(?:$|[._+-])',
  caseSensitive: false,
);

/// Whether [address] says itself that nobody reads answers, such as
/// `no-reply@`.
bool isDeafAddress(String address) =>
    _deaf.hasMatch(hiddenSender(address)?.local ?? address.split('@').first);

/// A mail address as it is shown: whole, because its end says whose it is, and
/// without signs that change the words around it.
String shownAddress(String address) => foreignId(address);

/// The same, or who stands behind it if a service passes mails on: that address
/// is as long as a line and says less. The opened mail has the real one.
String readableAddress(String address) =>
    shownAddress(switch (hiddenSender(address)) {
      null => address,
      (:final local, :final domain) => '$local@$domain',
    });

extension MailWords on AppLocalizations {
  String mailFailure(MailFailure failure) => switch (failure) {
    MailFailure.invalidAddress => mailFailAddress,
    MailFailure.unknownSettings => mailFailSettings,
    MailFailure.domainNotFound => mailFailDomain,
    MailFailure.noConnection => mailFailConnection,
    MailFailure.portsBlocked => mailFailPorts,
    MailFailure.serverNotFound => mailFailServer,
    MailFailure.badCertificate => mailFailCertificate,
    MailFailure.wrongName => mailFailName,
    MailFailure.notEncrypted => mailFailEncryption,
    MailFailure.wrongPassword => mailFailPassword,
    MailFailure.appPasswordNeeded => mailFailAppPassword,
    MailFailure.passwordNotTaken => mailFailNoPassword,
    MailFailure.imapOff => mailFailImapOff,
    MailFailure.passwordOrImapOff => mailFailPasswordOrImap,
    MailFailure.sendingRefused => mailFailSending,
    MailFailure.tooManyAttempts => mailFailAttempts,
    MailFailure.alreadyAdded => mailFailAdded,
    MailFailure.noFolder => mailFailFolder,
    MailFailure.recipientRefused => mailFailRecipient,
    MailFailure.senderRefused => mailFailSender,
    MailFailure.tooLarge => mailFailLarge,
    MailFailure.gone => mailFailGone,
    MailFailure.refused => mailFailRefused,
    MailFailure.otherRecipient => mailFailOther,
    MailFailure.closed || MailFailure.unexpected => mailFailUnexpected,
  };

  /// What is wrong with a server, at the field with its name. Null if nothing is.
  String? mailServerProblem(MailServerFinding finding) {
    final host = foreignName(finding.host);
    return switch (finding.failure) {
      null => null,
      MailFailure.unknownSettings => mailsServerMissing,
      MailFailure.serverNotFound => mailsServerUnknown(host),
      MailFailure.noConnection ||
      MailFailure.portsBlocked => mailsServerSilent(host),
      MailFailure.wrongName => switch (finding.otherName) {
        null => mailsServerOtherName(host),
        final other => mailsServerOther(host, foreignName(other)),
      },
      MailFailure.badCertificate => mailsServerUntrusted(host),
      MailFailure.notEncrypted => mailsServerPlain(host),
      MailFailure.passwordNotTaken => mailsServerNoPassword(host),
      _ => mailsServerOdd(host),
    };
  }

  /// Why a begun text waits for a word of the user. [files] are the names of
  /// those that are missing, and [from] is the address that is gone.
  String? answerTrouble(
    AnswerTrouble? trouble, {
    List<String> files = const [],
    String from = '',
  }) => switch (trouble) {
    null || AnswerTrouble.isSought => null,
    AnswerTrouble.unclear => mailAnswerUnclear,
    AnswerTrouble.gone => mailAnswerGone,
    AnswerTrouble.otherRecipient => mailAnswerChanged,
    AnswerTrouble.doubt => mailAnswerDoubt,
    AnswerTrouble.from => mailFromGone(shownAddress(from)),
    AnswerTrouble.files => mailFilesGone(files.map(foreignName).join(', ')),
  };

  /// With the exact cause where the words alone help nobody.
  String mailFailureWith(MailFailure failure, String? code) =>
      failure == MailFailure.unexpected && code != null
      ? mailFailCode(code)
      : mailFailure(failure);

  String mailAccountState(OwnMailAccount account) => switch (account.state) {
    MailAccountState.connecting when account.isFirstSync => mailsFirstSync,
    MailAccountState.connecting => mailsConnecting,
    MailAccountState.online when account.isFirstSync => mailsFirstSync,
    MailAccountState.online => mailsOnline,
    MailAccountState.offline => mailsOffline,
    MailAccountState.stopped => mailFailure(
      account.problem ?? MailFailure.unexpected,
    ),
  };

  String mailFolderName(MailFolderInfo folder) => switch (folder.kind) {
    MailFolderKind.spam => mailFolderSpam,
    MailFolderKind.trash => mailFolderTrash,
    MailFolderKind.archive => mailFolderArchive,
    MailFolderKind.sent => mailFolderSent,
    MailFolderKind.drafts => mailFolderDrafts,
    MailFolderKind.all => mailFolderAll,
    MailFolderKind.flagged => mailFolderFlagged,
    MailFolderKind.own => foreignName(folder.name),
  };

  /// What it is called to take a mail from a folder of [kind] to [shelf].
  String mailShelfFrom(MailFolderKind kind, MailShelf shelf) => switch (shelf) {
    MailShelf.archive => mailArchive,
    MailShelf.trash => mailTrash,
    MailShelf.spam => mailSpam,
    MailShelf.back => switch (kind) {
      MailFolderKind.spam => mailNotSpam,
      MailFolderKind.trash => mailPutBack,
      _ => mailToInbox,
    },
  };

  String mailTalkName(MailTalk talk) => switch (talk.kind) {
    ConversationKind.unclear => mailUnclear,
    ConversationKind.self => mailSelf,
    _ =>
      (talk.shownName ?? '').trim().isNotEmpty
          ? foreignName(talk.shownName!)
          : readableAddress(talk.address),
  };

  /// What [talk] would be called without the user: as its mails say, or by its
  /// address.
  String mailClaimedName(MailTalk talk) => switch (talk.claimedName) {
    null => readableAddress(talk.address),
    final name => foreignName(name),
  };

  String mailSubject(String subject) =>
      subject.trim().isEmpty ? mailNoSubject : subject;

  /// What stands below the name in the list: trouble first, then the subject
  /// and the first words.
  String mailPreview(MailTalk talk) => [
    // The address stands there, and why it is no name.
    if (talk.isInDoubt) ?mailMark(talk.senderMark ?? SenderMark.none),
    mailLine(talk.newest, sender: talk.name ?? ''),
  ].join(' · ');

  /// The same of one mail. [sender] stands beside it already.
  String mailLine(MailItem mail, {String sender = ''}) {
    final MailItem(:subject, :preview, :sending, :mark, :isOwn) = mail;
    final words = mailPreviewOf(
      preview ?? '',
      subject: subject,
      sender: isOwn ? '' : sender,
    );
    final line = subject.trim().isEmpty
        ? (words.isEmpty ? mailNoSubject : words)
        : words.isEmpty
        ? subject
        : mailListLine(subject, words);
    return [
      ?switch (sending) {
        MailSendState.notSent when isOwn => mailNotSent,
        MailSendState.unknown when isOwn => mailPerhapsSent,
        _ => null,
      },
      if (mark == SenderMark.isFalse) mailIsFalse,
      line,
    ].join(' · ');
  }

  /// How somebody is reached by mail, as [wayInFull] says it of a chat. With
  /// several [accounts] also to which of them they write.
  String mailInFull(MailTalk talk, List<OwnMailAccount> accounts) => [
    mailWith(readableAddress(talk.address)),
    if (talk.addresses.length > 1) mailAddresses(talk.addresses.length),
    if (accounts.length > 1)
      for (final account in accounts)
        if (account.id == talk.accountId)
          mailToOwn(shownAddress(account.address)),
  ].join('\n');

  String mailPerson(MailContact person) => switch (realName(person.name)) {
    null => readableAddress(person.address),
    final name => foreignName(name),
  };

  /// The same with the address, without that of a relay. An office without a name
  /// is called by its domain, which the address has already.
  String mailNoticeSender(MailContact person) => [
    if (realName(person.name) case final name?) foreignName(name),
    readableAddress(person.address),
  ].join(' ');

  /// The name never stands without the address.
  String mailSender(MailContact person) => person.name.trim().isEmpty
      ? shownAddress(person.address)
      : '${foreignName(person.name)} ${shownAddress(person.address)}';

  String? mailMark(SenderMark mark) => switch (mark) {
    SenderMark.none => null,
    SenderMark.notChecked => mailNotChecked,
    SenderMark.notConfirmed => mailNotConfirmed,
    SenderMark.isFalse => mailIsFalse,
  };

  String mailReason(VerdictReason reason, String? domain) => switch (reason) {
    VerdictReason.noClearSender => mailReasonClear,
    VerdictReason.oddStructure => mailReasonOdd,
    VerdictReason.hiddenCharacters => mailReasonHidden,
    VerdictReason.providerDenies => mailReasonDenies,
    VerdictReason.noProof => mailReasonNoProof,
    VerdictReason.otherDomain when domain != null => mailReasonOther(
      foreignName(domain),
    ),
    VerdictReason.otherDomain => mailReasonNoProof,
    VerdictReason.sharedDomain => mailReasonShared,
    VerdictReason.passedOn => mailReasonPassed,
    VerdictReason.changed => mailReasonChanged,
    VerdictReason.expired => mailReasonExpired,
    VerdictReason.noKey ||
    VerdictReason.badKey ||
    VerdictReason.badSignature => mailReasonKey,
    VerdictReason.openHeaders || VerdictReason.openContent => mailReasonOpen,
    VerdictReason.noAnswer => mailReasonSilent,
    VerdictReason.tooMuch => mailReasonMuch,
    VerdictReason.addressInName => mailReasonName,
    VerdictReason.knownName => mailReasonKnown,
    VerdictReason.lookalikeDomain ||
    VerdictReason.disguisedDomain => mailReasonAlike,
    VerdictReason.saysItIsYou => mailReasonYou,
  };
}
