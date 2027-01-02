// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import 'mail_limits.dart';

export 'package:app_core/app_core.dart'
    show MailServer, SenderMark, TransportSecurity, VerdictReason;

enum SignInKind { password, oauth }

/// Who puts a copy of a sent mail into the folder for sent ones.
enum SentCopy { server, app }

/// A server whose `Authentication-Results` count for an account: that of the
/// provider, and only if it takes the same name out of the mails that arrive.
final class TrustedServer {
  TrustedServer(String name, {this.receivedAbove = 0})
    : name = nameOrRefuse(name, 255) {
    if (receivedAbove < 0 || receivedAbove > 100) refuse();
  }

  /// As it writes itself. No other way to write it counts, but for capitals.
  final String name;

  /// How many `Received` stand above its header at most. A sender can only write
  /// below all of those that the provider adds, so for most servers this alone
  /// already shuts out a header that somebody has brought along.
  final int receivedAbove;

  @override
  bool operator ==(Object other) =>
      other is TrustedServer &&
      other.name == name &&
      other.receivedAbove == receivedAbove;

  @override
  int get hashCode => Object.hash(name, receivedAbove);
}

/// A mail account as the user has set it up. It holds no password and no token:
/// they are in the `MailSecrets` under [id].
final class MailAccount {
  MailAccount({
    this.id = '',
    required String address,
    String name = '',
    required String userName,
    String? outgoingUserName,
    required this.incoming,
    required this.outgoing,
    this.signIn = SignInKind.password,
    this.sentCopy = SentCopy.server,
    List<TrustedServer> trustedServers = const [],
    Map<String, DateTime?> answeredServers = const {},
    this.hasOldVerdicts = false,
    this.checksSenders = true,
  }) : address = nameOrRefuse(address, MailLimits.address),
       name = cleanName(name),
       userName = nameOrRefuse(userName, MailLimits.address),
       outgoingUserName = outgoingUserName == null
           ? null
           : nameOrRefuse(outgoingUserName, MailLimits.address),
       trustedServers = List.unmodifiable(trustedServers),
       answeredServers = Map.unmodifiable(answeredServers) {
    if (trustedServers.length > MailLimits.trustedServers ||
        answeredServers.length > MailLimits.trustedServers) {
      refuse(RefusalReason.tooLong);
    }
  }

  /// Random, for good, and never given again. Empty before it is stored.
  final String id;
  final String address;
  final String name;
  final String userName;

  /// For sending, if it is another one.
  final String? outgoingUserName;
  final MailServer incoming;
  final MailServer outgoing;
  final SignInKind signIn;
  final SentCopy sentCopy;

  /// Those of the provider that the user has confirmed. After a change the old
  /// verdicts have to go, see [hasOldVerdicts].
  final List<TrustedServer> trustedServers;

  /// Servers that the user does not trust, by their names, and until when he is
  /// not asked about them. Null is for good.
  final Map<String, DateTime?> answeredServers;

  /// [trustedServers] have changed, and there are verdicts from before. Two files
  /// cannot change in one step, so it stands here until they have gone, see
  /// `MailChecks.forgetVerdicts`.
  final bool hasOldVerdicts;

  /// Whether the name server of a sender is asked for the key of a signature by
  /// itself when a mail arrives. It can learn from that that the mail did.
  final bool checksSenders;

  /// The same account under another [name].
  MailAccount renamed(String name) => _with(name: name);

  /// The same account, where a mail that arrives [asks] the name server of its
  /// sender or not.
  MailAccount checking({required bool asks}) => _with(checksSenders: asks);

  /// The same account, which goes by the word of [server] from now on.
  MailAccount trusting(TrustedServer server) => _with(
    trustedServers: [server],
    answeredServers: {...answeredServers}..remove(server.name),
    hasOldVerdicts: true,
  );

  /// The same account without trust in the server called [name]. Nobody asks
  /// about it again before [until], or ever.
  MailAccount withoutTrustIn(String name, {DateTime? until}) {
    final answered = {...answeredServers}..remove(name);
    // The oldest answer goes first.
    while (answered.length >= MailLimits.trustedServers) {
      answered.remove(answered.keys.first);
    }
    final left = [
      for (final server in trustedServers)
        if (server.name != name) server,
    ];
    return _with(
      trustedServers: left,
      answeredServers: {...answered, name: until},
      hasOldVerdicts: hasOldVerdicts || left.length < trustedServers.length,
    );
  }

  /// The same account once no verdict from before is left.
  MailAccount withoutOldVerdicts() => _with(hasOldVerdicts: false);

  /// The same account at other servers. Whoever has checked senders at the former
  /// ones says nothing any more if they belong to somebody else.
  MailAccount movedTo({
    required MailServer incoming,
    required MailServer outgoing,
    required String userName,
    required String? outgoingUserName,
    required SentCopy sentCopy,
    required bool keepsTrust,
  }) => _with(
    incoming: incoming,
    outgoing: outgoing,
    userName: userName,
    outgoingUserName: outgoingUserName,
    isMoved: true,
    sentCopy: sentCopy,
    trustedServers: keepsTrust ? trustedServers : const [],
    answeredServers: keepsTrust ? answeredServers : const {},
    hasOldVerdicts: hasOldVerdicts || !keepsTrust && trustedServers.isNotEmpty,
  );

  MailAccount _with({
    String? name,
    MailServer? incoming,
    MailServer? outgoing,
    String? userName,
    String? outgoingUserName,
    bool isMoved = false,
    SentCopy? sentCopy,
    List<TrustedServer>? trustedServers,
    Map<String, DateTime?>? answeredServers,
    bool? hasOldVerdicts,
    bool? checksSenders,
  }) => MailAccount(
    id: id,
    address: address,
    name: name ?? this.name,
    userName: userName ?? this.userName,
    outgoingUserName: isMoved ? outgoingUserName : this.outgoingUserName,
    incoming: incoming ?? this.incoming,
    outgoing: outgoing ?? this.outgoing,
    signIn: signIn,
    sentCopy: sentCopy ?? this.sentCopy,
    trustedServers: trustedServers ?? this.trustedServers,
    answeredServers: answeredServers ?? this.answeredServers,
    hasOldVerdicts: hasOldVerdicts ?? this.hasOldVerdicts,
    checksSenders: checksSenders ?? this.checksSenders,
  );
}

/// An address the user writes from.
final class MailIdentity {
  MailIdentity({
    this.id = '',
    required String address,
    String name = '',
    String? answersTo,
    this.signature = '',
    this.isDefault = false,
  }) : address = nameOrRefuse(address, MailLimits.address),
       name = cleanName(name),
       answersTo = answersTo == null
           ? null
           : nameOrRefuse(answersTo, MailLimits.address) {
    if (signature.length > MailLimits.signature) refuse(RefusalReason.tooLong);
  }

  /// Random. Empty before it is stored.
  final String id;
  final String address;
  final String name;

  /// Where answers go (`Reply-To`), if not to [address].
  final String? answersTo;
  final String signature;

  /// One of each account is.
  final bool isDefault;
}

/// What a folder is for. The names are in the database.
enum FolderRole { inbox, drafts, sent, archive, junk, trash, all, flagged }

/// A folder as the server lists it.
final class ListedFolder {
  ListedFolder({
    required String path,
    String? delimiter,
    this.role,
    String? serverId,
    this.canOpen = true,
  }) : path = nameOrRefuse(path, MailLimits.folderPath),
       delimiter = nameOrNull(delimiter, 1),
       serverId = nameOrNull(serverId, MailLimits.providerId);

  /// The whole name, as the server wants to hear it.
  final String path;
  final String? delimiter;

  /// From SPECIAL-USE.
  final FolderRole? role;

  /// MAILBOXID of RFC 8474: with it a folder that was renamed stays the same.
  final String? serverId;

  /// Not with `\Noselect`.
  final bool canOpen;
}

final class MailFolder {
  const MailFolder({
    required this.id,
    required this.path,
    required this.delimiter,
    required this.role,
    required this.isRoleChosen,
    required this.canOpen,
    required this.uidValidity,
    required this.uidNext,
    required this.modSeq,
    required this.count,
    required this.unread,
  });

  /// Only on this device.
  final int id;
  final String path;
  final String? delimiter;

  /// What the user chose, otherwise what the server says. No two folders of an
  /// account have the same one.
  final FolderRole? role;
  final bool isRoleChosen;
  final bool canOpen;

  /// Null until the folder was opened for the first time.
  final int? uidValidity;

  /// How far this folder is known. Null means that nobody knows: everything has
  /// to be compared.
  final int? uidNext;
  final int? modSeq;

  /// What a list shows, so without what is about to be moved away.
  final int count;
  final int unread;
}

/// Marks of a mail in one folder. Their numbers are in the database and never
/// change.
enum MailFlag {
  seen(1),
  answered(2),
  flagged(4),
  draft(8),
  deleted(16),
  forwarded(32),
  junk(64),
  notJunk(128);

  const MailFlag(this.bit);

  final int bit;
}

/// A set of [MailFlag]s.
extension type const MailFlags._(int bits) {
  const MailFlags.fromBits(int bits) : this._(bits & 0xFF);

  factory MailFlags(Iterable<MailFlag> flags) =>
      MailFlags._(flags.fold(0, (all, flag) => all | flag.bit));

  static const none = MailFlags._(0);
  static const seen = MailFlags._(1);

  bool has(MailFlag flag) => bits & flag.bit != 0;
  MailFlags operator +(MailFlags other) => MailFlags._(bits | other.bits);
  MailFlags operator -(MailFlags other) => MailFlags._(bits & ~other.bits);
}

final class MailAddress {
  const MailAddress._(this.address, this.name);

  /// Null if [address] cannot be stored whole. It is never cut: the rest could
  /// be the address of somebody else.
  static MailAddress? of(String address, [String name = '']) =>
      switch (nameOrNull(address, MailLimits.address)) {
        null => null,
        final address => MailAddress._(address, cleanName(name)),
      };

  final String address;

  /// Only a label, which the sender has chosen.
  final String name;

  @override
  bool operator ==(Object other) =>
      other is MailAddress && other.address == address && other.name == name;

  @override
  int get hashCode => Object.hash(address, name);
}

/// What the header block says about the mails and people that a mail belongs to.
/// All of it is what the sender claims.
final class MailLinks {
  /// [answersTo] are identities, see `MailPerson.identity`.
  MailLinks({
    Iterable<String> references = const [],
    String? listId,
    String listName = '',
    Iterable<String> answersTo = const [],
    this.isMachineMade = false,
  }) : isLate = false,
       references = List.unmodifiable(_few(references)),
       listId = nameOrNull(listId, 255),
       listName = cleanName(listName),
       answersTo = List.unmodifiable(
         {for (final one in answersTo) ?nameOrNull(one, MailLimits.address)}
             .take(MailLimits.answersTo),
       );

  const MailLinks.none() : this._empty(isLate: false);

  /// Of a mail whose headers could not be read in time.
  const MailLinks.late() : this._empty(isLate: true);

  const MailLinks._empty({required this.isLate})
    : references = const [],
      listId = null,
      listName = '',
      answersTo = const [],
      isMachineMade = false;

  /// Nobody knows yet what the mail says. It is read again, see
  /// `MailBox.readLate`.
  final bool isLate;

  /// Message IDs of earlier mails: `References`, then `In-Reply-To`.
  final List<String> references;

  /// `List-Id`, in small letters. Null of a newsletter, see
  /// `MailList.isForMany`.
  final String? listId;
  final String listName;

  /// See `MailHead.isMachineMade`.
  final bool isMachineMade;

  /// Where answers go besides the sender: `Reply-To`, and the address of the
  /// list. For writing only, never to tell who somebody is.
  final List<String> answersTo;

  static List<String> _few(Iterable<String> references) {
    // The last place of an ID counts, that is where the thread goes on.
    final all = {
      for (final one in [...references].reversed)
        ?nameOrNull(one, MailLimits.messageId),
    }.toList().reversed.toList();
    const most = MailLimits.references;
    return all.length <= most
        ? all
        : [all.first, ...all.skip(all.length - most + 1)];
  }
}

/// A mail that is not stored yet, with what its header block says. Texts are
/// cleaned and cut here, see [MailLimits].
final class NewMail {
  NewMail({
    required Uint8List head,
    required int size,
    required this.received,
    this.written,
    String? messageId,
    String? providerId,
    this.from,
    List<MailAddress> to = const [],
    List<MailAddress> cc = const [],
    String subject = '',
    this.links = const MailLinks.none(),
  }) : headSize = head.length,
       head = head.length > MailLimits.head
           ? Uint8List.sublistView(head, 0, MailLimits.head)
           : head,
       size = size.clamp(0, 1 << 52),
       messageId = nameOrNull(messageId, MailLimits.messageId),
       providerId = nameOrNull(providerId, MailLimits.providerId),
       to = List.unmodifiable(to.take(MailLimits.people)),
       cc = List.unmodifiable(cc.take(MailLimits.people)),
       peopleCount = to.length + cc.length,
       subject = cleanName(subject, longest: MailLimits.subject) {
    if (head.isEmpty) refuse();
  }

  /// Everything before the text, byte for byte as the server gave it, with the
  /// empty line at its end.
  final Uint8List head;

  /// How long the whole one was.
  final int headSize;

  /// Of the whole mail, as the server says (RFC822.SIZE).
  final int size;

  /// When the server got it (INTERNALDATE). Lists are ordered by it.
  final DateTime received;

  /// What the sender claims in `Date`, or null. It orders nothing. One before
  /// 1970 or after the year 9999 is not stored.
  final DateTime? written;

  /// What the sender claims. Any number of mails can have the same one.
  final String? messageId;

  /// How the provider names this mail in all folders: `X-GM-MSGID`, or EMAILID
  /// of RFC 8474. No sender can choose it. A server can be wrong about it, so it
  /// makes two mails one only if their size and header block agree.
  final String? providerId;

  /// Null unless there is exactly one, see "Who really sent it" in the plan.
  final MailAddress? from;
  final List<MailAddress> to;
  final List<MailAddress> cc;
  final int peopleCount;
  final String subject;
  final MailLinks links;
}

enum VerdictResult {
  /// The domain in `From` stands for this mail, and nothing else speaks against
  /// it. That it is the person whom the user means only the address can say.
  verified,

  /// Nobody knows. Many honest mails are like this, so it is no accusation.
  unverified,

  /// The provider says that it is false, and the domain in `From` wants such
  /// mails to be refused.
  failed,
}

/// What a verdict rests on.
enum VerdictBasis { providerHeader, ownCheck }

/// Who really sent a mail, as far as that was found out.
final class SenderVerdict {
  SenderVerdict(
    this.result, {
    this.basis,
    String? domain,
    Iterable<VerdictReason> reasons = const [],
    Iterable<String> covered = const [],
    required this.checked,
    this.wasAskedFor = false,
  }) : domain = nameOrNull(domain, 255),
       reasons = List.unmodifiable({...reasons}),
       covered = Set.unmodifiable(covered);

  final VerdictResult result;

  /// Null if there was nothing to go by.
  final VerdictBasis? basis;

  /// The one that stands for the mail, or that has signed it without being that
  /// of the sender.
  final String? domain;

  /// Why it is not verified, the most important one first.
  final List<VerdictReason> reasons;

  /// The headers that a signature of the sender's domain covers, by their names
  /// in small letters. What is not in it, such as `reply-to`, somebody else may
  /// have written, also in a verified mail. Empty if the provider has confirmed
  /// the mail without saying by which signature.
  final Set<String> covered;
  final DateTime checked;

  /// The user has asked for the check. It did not come by itself.
  final bool wasAskedFor;

  /// Whether one request may leave the list (RFC 8058): the sender is confirmed,
  /// and has signed where the request goes.
  bool get coversUnsubscribe =>
      result == VerdictResult.verified &&
      covered.containsAll(const ['list-unsubscribe', 'list-unsubscribe-post']);

  @override
  bool operator ==(Object other) =>
      other is SenderVerdict &&
      other.result == result &&
      other.basis == basis &&
      other.domain == domain &&
      '${other.reasons}' == '$reasons' &&
      other.covered.length == covered.length &&
      other.covered.containsAll(covered) &&
      other.checked == checked &&
      other.wasAskedFor == wasAskedFor;

  @override
  int get hashCode => Object.hash(result, basis, domain, checked, wasAskedFor);
}

/// A mail in the vault: what a list shows of it.
final class StoredMail {
  const StoredMail({
    required this.id,
    required this.received,
    required this.written,
    required this.size,
    required this.messageId,
    required this.providerId,
    required this.from,
    required this.to,
    required this.cc,
    this.blind = const [],
    required this.peopleCount,
    required this.subject,
    required this.preview,
    required this.attachments,
    required this.verdict,
    required this.wasSent,
  });

  /// Only on this device. Never given again, also not after the mail is gone.
  final int id;
  final DateTime received;
  final DateTime? written;
  final int size;
  final String? messageId;
  final String? providerId;
  final MailAddress? from;
  final List<MailAddress> to;
  final List<MailAddress> cc;

  /// Who got a blind copy of a mail that was written here.
  final List<MailAddress> blind;
  final int peopleCount;
  final String subject;

  /// The first words. Null until the mail was read, see
  /// `MailBox.saveContent`.
  final String? preview;
  final int? attachments;

  /// Null until somebody has looked, see `SenderCheck`.
  final SenderVerdict? verdict;

  /// It was in the folder for sent mails, or was sent from here: it is known to
  /// be from the user, and needs no verdict.
  final bool wasSent;

  SenderMark get senderMark => wasSent
      ? SenderMark.none
      : switch (verdict?.result) {
          null => SenderMark.notChecked,
          VerdictResult.verified => SenderMark.none,
          VerdictResult.unverified => SenderMark.notConfirmed,
          VerdictResult.failed => SenderMark.isFalse,
        };
}

/// One place of a mail on the server.
final class MailPlace {
  const MailPlace({
    required this.folderId,
    required this.uidValidity,
    required this.uid,
    required this.flags,
    required this.shownFlags,
    required this.isLeaving,
  });

  final int folderId;
  final int uidValidity;
  final int uid;

  /// As the server says.
  final MailFlags flags;

  /// With what the user has changed and the server does not know yet.
  final MailFlags shownFlags;

  /// A move away from here waits, so no list shows it here.
  final bool isLeaving;
}

/// Behind which mail a page begins. It holds wherever mails come and go,
/// because a mail never changes its place in the order.
typedef MailCursor = ({int time, int id});

typedef ListedMail = ({StoredMail mail, MailFlags flags});

/// [next] is null if there is nothing more in the vault.
typedef MailPage = ({List<ListedMail> mails, MailCursor? next});

final _path = RegExp(r'^[1-9]\d{0,4}(\.[1-9]\d{0,4}){0,63}$');
final _contentType = RegExp(r"^[a-z0-9!#$&^_.+'*-]+/[a-z0-9!#$&^_.+'*-]+$");

/// One part of a mail that is a file, or a picture within the text.
final class MailPart {
  MailPart({
    required this.path,
    required String type,
    String name = '',
    required int size,
    String? contentId,
    this.isInline = false,
  }) : type = _typeOf(type),
       name = cleanFileName(name),
       size = size.clamp(0, 1 << 52),
       contentId = nameOrNull(contentId, MailLimits.messageId) {
    if (!_path.hasMatch(path)) refuse();
  }

  static String _typeOf(String type) {
    final small = type.toLowerCase();
    return small.length <= MailLimits.contentType &&
            _contentType.hasMatch(small)
        ? small
        : 'application/octet-stream';
  }

  /// The place in the mail, as IMAP counts: `2.1`.
  final String path;

  /// What the sender claims.
  final String type;
  final String name;

  /// As it is in the mail, usually in base64.
  final int size;
  final String? contentId;
  final bool isInline;
}
