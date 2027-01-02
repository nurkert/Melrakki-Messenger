// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import '../chat/address_book.dart';
import '../chat/chat.dart';
import '../chat/pins.dart';
import '../notices/news.dart';
import '../search/search_query.dart';
import 'mail_search.dart';
import 'mail_words.dart';
import 'order_desk.dart';
import 'unsubscribe.dart';

/// What can go wrong with mail. Each has a sentence of its own on the screen.
enum MailFailure {
  /// Not an address that mail can have.
  invalidAddress,

  /// Nobody knows the servers of this address. They can be typed in by hand.
  unknownSettings,

  /// The name servers know no such domain.
  domainNotFound,

  /// The device has no connection, or the server does not answer.
  noConnection,

  /// There are servers with names for mail, and none of them answers at a port for
  /// mail, though the network works otherwise. Some networks block these ports.
  portsBlocked,

  /// There is no server with this name.
  serverNotFound,

  /// The certificate of the server does not hold. Nothing was sent to it.
  badCertificate,

  /// The certificate is for a server with another name. Nothing was sent to it.
  wrongName,

  /// The server offers no encryption. Nothing was sent to it.
  notEncrypted,

  /// Address, user name or password are not right.
  wrongPassword,

  /// The provider takes only a password made for apps.
  appPasswordNeeded,

  /// The provider takes no password at all, only its own page.
  passwordNotTaken,

  /// The server says that IMAP has to be switched on first.
  imapOff,

  /// The password is not right, or IMAP is not switched on yet: with this
  /// provider it is off at first, and its server says the same to both.
  passwordOrImapOff,

  /// Receiving works, but the server for sending refuses the same password.
  sendingRefused,
  tooManyAttempts,

  /// This address is there already.
  alreadyAdded,

  /// The server lists no such folder, such as one for the trash.
  noFolder,

  /// The server does not take somebody to whom a mail goes.
  recipientRefused,

  /// The server does not let this account write from that address.
  senderRefused,
  tooLarge,

  /// It is not there any more.
  gone,
  refused,

  /// An answer would go to somebody else than whoever wrote it has seen. Nothing
  /// was sent.
  otherRecipient,

  /// The vault is closing or closed.
  closed,
  unexpected,
}

/// Carries no words of a server, which could hold an address or a subject.
final class MailException implements Exception {
  const MailException(this.failure, [this.code, this.host]);

  final MailFailure failure;

  /// The name of the server that it is about, where the screen has to say it.
  final String? host;

  /// What exactly went wrong, from a fixed list of ours, for whoever looks for
  /// the cause. Shown with a failure that says nothing else.
  final String? code;

  @override
  String toString() => 'MailException(${failure.name})';
}

/// How the servers of an account are reached.
final class MailSettings {
  const MailSettings({
    required this.incoming,
    required this.outgoing,
    this.userName,
    this.outgoingUserName,
  });

  /// IMAP.
  final MailServer incoming;

  /// SMTP.
  final MailServer outgoing;

  /// Null while nobody knows it: then the whole address is tried, and after that
  /// the part before the `@`.
  final String? userName;

  /// For sending, if it is another one than [userName].
  final String? outgoingUserName;
}

/// Where the app has the servers of an address from, the best first.
enum MailSettingsSource {
  /// Somebody has signed in there for this domain on this device.
  remembered,

  /// From the list within the app.
  builtIn,

  /// The name server names them. Mostly nobody signs what it says.
  nameServer,

  /// The provider has published them on its website.
  provider,

  /// Names that are usual, and a server answers there.
  guess,

  /// Typed in by the user.
  hand,
}

/// What is known of the provider of an address before anybody is asked.
final class MailProviderHint {
  const MailProviderHint({
    this.needsAppPassword = false,
    this.takesPassword = true,
    this.help,
    this.didYouMean,
  });

  /// The provider takes only a password that was made for an app.
  final bool needsAppPassword;

  /// False if only a sign-in on its own page works.
  final bool takesPassword;

  /// The page of the provider about that, always `https`. Opened only after a
  /// press.
  final Uri? help;

  /// The address at a large provider whose name is nearly the same, such as
  /// `anna@gmail.com` for `anna@gmial.com`.
  final String? didYouMean;
}

/// What became of the search for one server.
final class MailServerFinding {
  const MailServerFinding({
    required this.host,
    this.server,
    this.failure,
    this.otherName,
    this.didYouMean,
  });

  /// Its name, or the best guess.
  final String host;

  /// Null if it was not found. Otherwise it has answered, with a certificate that
  /// holds, and takes passwords.
  final MailServer? server;
  final MailFailure? failure;

  /// With [MailFailure.wrongName]: for whom the certificate is, if that can be
  /// said. The server has chosen it.
  final String? otherName;

  /// A server with nearly the same name is there.
  final String? didYouMean;
}

/// The servers of an address. Nobody has signed in there yet, and they have
/// learned neither the address nor the password.
final class MailServersFound {
  const MailServersFound({
    required this.incoming,
    required this.outgoing,
    required this.source,
    this.userName,
    this.strangers = const [],
    this.needsAppPassword = false,
    this.help,
    this.failure,
  });

  final MailServerFinding incoming;
  final MailServerFinding outgoing;

  /// The less certain one of both.
  final MailSettingsSource source;

  /// If the provider has published another one than the address.
  final String? userName;

  /// Names of servers that belong neither to the domain of the address nor to a
  /// provider that the app knows, and that nobody but a name server has named. The
  /// user has to see them before the password goes there, see
  /// [MailDesk.addAccount].
  final List<String> strangers;
  final bool needsAppPassword;
  final Uri? help;

  /// Why nothing was found, if it is about both.
  final MailFailure? failure;

  MailSettings? get settings => switch ((incoming.server, outgoing.server)) {
    (final incoming?, final outgoing?) => MailSettings(
      incoming: incoming,
      outgoing: outgoing,
      userName: userName,
    ),
    _ => null,
  };
}

enum MailAccountState {
  /// Signing in or catching up.
  connecting,
  online,

  /// It tries again by itself.
  offline,

  /// It waits for the user, see [OwnMailAccount.problem].
  stopped,
}

/// A mail account of the user, as the settings show it.
final class OwnMailAccount {
  const OwnMailAccount({
    required this.id,
    required this.address,
    this.name = '',
    required this.state,
    this.problem,
    this.isFirstSync = false,
    this.settings,
    this.signature = '',
    this.aliases = const [],
    this.asksForKeys = true,
    this.checker,
  });

  /// Random, and never given again.
  final String id;
  final String address;

  /// What others see beside [address].
  final String name;
  final MailAccountState state;

  /// Why it is not online, if that is known.
  final MailFailure? problem;

  /// The mails of the last weeks are still coming.
  final bool isFirstSync;

  /// Its servers. Null if the account cannot be opened.
  final MailSettings? settings;

  /// What stands below each mail that is written from here. Empty without one.
  final String signature;

  /// The other addresses that the user writes from with this account, in the
  /// order in which they were added. [address] is none of them.
  final List<OwnMailAddress> aliases;

  /// From which mails can go out, [address] first.
  List<String> get addresses => [
    address,
    for (final alias in aliases) alias.address,
  ];

  /// When a mail arrives, the name server of its sender is asked for the key of
  /// its signature. It can learn from that when the mail came.
  final bool asksForKeys;

  /// The one server whose notes about senders count, or could. Null if none
  /// marks the mails of this account in a way that can be relied on.
  final MailChecker? checker;
}

/// Another address of an account that the user writes from, such as
/// `shop@example.org` beside `anna@example.org`. Nobody knows whether the server
/// takes mails from it before one was sent.
final class OwnMailAddress {
  const OwnMailAddress({
    this.id = '',
    required this.address,
    this.name = '',
    this.signature = '',
  });

  /// Random. Empty before it is stored.
  final String id;
  final String address;

  /// What others see beside [address].
  final String name;

  /// What stands below each mail from here. Empty without one.
  final String signature;
}

/// A server that looks who sent the mails of an account, and writes into each
/// what it has found. Anybody can write such a note, so it counts only once the
/// user has agreed to that server.
final class MailChecker {
  const MailChecker(
    this.server, {
    required this.isOfProvider,
    this.isTrusted = false,
    this.asks = false,
  });

  /// The name by which it calls itself. It is what the mails say, and a stranger
  /// can have chosen it.
  final String server;

  /// The name belongs to the owner of the server from which the mails are read.
  /// Large providers use several, so otherwise it need not be wrong.
  final bool isOfProvider;
  final bool isTrusted;

  /// The user has not been asked yet, or wanted to be asked later.
  final bool asks;

  @override
  bool operator ==(Object other) =>
      other is MailChecker &&
      other.server == server &&
      other.isOfProvider == isOfProvider &&
      other.isTrusted == isTrusted &&
      other.asks == asks;

  @override
  int get hashCode => Object.hash(server, isOfProvider, isTrusted, asks);
}

/// What the user says about a [MailChecker].
enum CheckerAnswer {
  yes,

  /// Also takes back an earlier yes. This server is never asked about again.
  no,

  /// Asks again in some days.
  later,
}

/// Somebody who writes or gets a mail.
final class MailContact {
  const MailContact(this.address, [this.name = '']);

  /// As it is written. For showing and for writing.
  final String address;

  /// Only a label that the sender has chosen. Never shown without [address]
  /// where it matters who somebody is.
  final String name;

  @override
  bool operator ==(Object other) =>
      other is MailContact && other.address == address && other.name == name;

  @override
  int get hashCode => Object.hash(address, name);
}

/// A conversation by mail with one person, one service or one list, as a line of
/// the list. A service can write from several addresses.
final class MailTalk {
  const MailTalk({
    required this.id,
    required this.accountId,
    required this.kind,
    required this.address,
    this.addresses = const [],
    this.name,
    this.ownName,
    this.claimedName,
    required this.count,
    required this.unread,
    required this.newest,
    this.subscription,
    this.logo,
    this.pinOrder,
    this.endOrder,
    this.entry,
    this.receivedMark,
    this.hasReceived = true,
    this.isInDoubt = false,
  });

  /// Stays the same on this device for as long as the conversation has a mail,
  /// and is never given again. It begins with [idPrefix], so no Matrix chat can
  /// have the same one. Whatever joins several chats of a person keeps this.
  final String id;
  static const idPrefix = 'mail:';
  static bool isIdOf(String id) => id.startsWith(idPrefix);

  final String accountId;
  final ConversationKind kind;

  /// Of the person, as in the newest mail, or the ID of the list. Empty for the
  /// other kinds. Always the real one, also behind a relay.
  final String address;

  /// All that are one here. With more than one, [MailDesk.separateTalk] works.
  final List<String> addresses;

  /// What the user calls it, otherwise a name that the newest mails have, or else
  /// the domain of an office or whom a relay hides. Senders choose theirs freely,
  /// so [address] always stands somewhere beside it. Null if [address] says it
  /// best.
  final String? name;

  /// What the user calls it, if he does. It is [name] then, so whoever shows it
  /// says [claimedName] and [address] somewhere beside it.
  final String? ownName;

  /// The name as the mails have it, in full. Null without one.
  final String? claimedName;
  final int count;
  final int unread;
  final MailItem newest;

  /// What was found out about the sender of the newest mail that the user has
  /// got, if [newest] is his own. Null if nobody knows it. An answer of the user
  /// proves nothing about who wrote.
  final SenderMark? receivedMark;

  /// False if every mail is from the user, so nobody claims to be anybody.
  final bool hasReceived;

  /// The same for whoever wrote last, also if that is [newest].
  SenderMark? get senderMark => newest.isOwn ? receivedMark : newest.mark;

  /// Whether what the newest mail from others says about its sender may stand
  /// for somebody elsewhere.
  bool get isConfirmed => senderMark == SenderMark.none;

  /// Somebody in the address book has [address], and it is not confirmed that
  /// they wrote. Then the name that the mail gives itself is not shown: it would
  /// look like them.
  final bool isInDoubt;

  /// Null where a logo would claim too much, see `logoOwner` in `app_mail`.
  final SenderLogo? logo;

  /// Of the newest mail that the user has got. Null if it names no way out.
  final MailSubscription? subscription;

  /// See [Chat.pinOrder] and [Chat.endOrder]: chats and mail have one order.
  /// Only in the vault of this device; no server learns of it.
  final int? pinOrder;
  final int? endOrder;

  /// Whom it is with in the address book of this device. That proves nothing, and
  /// a mail that is not confirmed stays so, see [Chat.entry].
  final BookEntry? entry;

  /// What the user calls it, then the address book, then [name]. Only to be
  /// shown: what is stored with the mails never has a name from the address book.
  String? get shownName => ownName ?? (isInDoubt ? null : entry?.name ?? name);

  /// The same conversation with [number] at [place], or in the ordinary list.
  MailTalk keptAt(KeptPlace? place, int? number) => _with(
    entry,
    pinOrder: place == KeptPlace.top ? number : null,
    endOrder: place == KeptPlace.end ? number : null,
  );

  /// The same with what [book] says about the person. Nothing for an address that
  /// several entries have, and while the newest mail from there is not
  /// confirmed: whoever forges the address of a friend must not look like them,
  /// also not once the user has answered.
  MailTalk inBook(AddressBook book) {
    if (kind != ConversationKind.person) return this;
    final entry = book.withAddress(address);
    if (entry == null) return this;
    final isDoubtful = switch (senderMark) {
      SenderMark.notConfirmed || SenderMark.isFalse => true,
      SenderMark.none || SenderMark.notChecked || null => false,
    };
    return isConfirmed || !hasReceived
        ? _with(entry, pinOrder: pinOrder, endOrder: endOrder)
        : isDoubtful
        ? _with(null, pinOrder: pinOrder, endOrder: endOrder, isInDoubt: true)
        : this;
  }

  MailTalk _with(
    BookEntry? entry, {
    required int? pinOrder,
    required int? endOrder,
    bool? isInDoubt,
  }) => MailTalk(
    id: id,
    accountId: accountId,
    kind: kind,
    address: address,
    addresses: addresses,
    name: name,
    ownName: ownName,
    claimedName: claimedName,
    count: count,
    unread: unread,
    newest: newest,
    subscription: subscription,
    logo: logo,
    pinOrder: pinOrder,
    endOrder: endOrder,
    entry: entry,
    receivedMark: receivedMark,
    hasReceived: hasReceived,
    isInDoubt: isInDoubt ?? this.isInDoubt,
  );

  KeptPlace? get kept => pinOrder != null
      ? KeptPlace.top
      : endOrder != null
      ? KeptPlace.end
      : null;
  int? orderAt(KeptPlace place) => switch (place) {
    KeptPlace.top => pinOrder,
    KeptPlace.end => endOrder,
  };
}

/// Whose logo may stand for a conversation by mail. It speaks for a domain and
/// never for a person, and says nothing about a single mail.
final class SenderLogo {
  const SenderLogo(this.domain, [this.loaded]);

  /// The part of a domain that belongs to somebody.
  final String domain;

  /// When the one that is on this device came. Null if none is here.
  final DateTime? loaded;

  @override
  bool operator ==(Object other) =>
      other is SenderLogo && other.domain == domain && other.loaded == loaded;

  @override
  int get hashCode => Object.hash(domain, loaded);
}

/// What became of a mail of the user.
enum MailSendState {
  /// Waits for its time, or for a connection. It can be taken back.
  waiting,
  onItsWay,

  /// The server took it.
  sent,

  /// It did not go out, and nothing tries again by itself.
  notSent,

  /// The connection broke off at the end, so it may have gone out. It never
  /// goes again by itself.
  unknown,
}

/// A mail within its conversation. What the text says comes from
/// [OpenMailTalk.source].
final class MailItem {
  const MailItem({
    required this.id,
    required this.laneId,
    required this.subject,
    this.preview,
    required this.time,
    required this.size,
    this.from,
    this.to = const [],
    this.cc = const [],
    this.bcc = const [],
    this.peopleCount = 0,
    required this.isOwn,
    this.isUnread = false,
    this.mark = SenderMark.none,
    this.reasons = const [],
    this.domain,
    this.passedBy,
    this.mayCheck = false,
    this.answersTo,
    this.answersFrom = '',
    this.others = const [],
    this.fileCount,
    this.sending = MailSendState.sent,
    this.sendingProblem,
    this.sendsAt,
    this.subscription,
    this.isSpam = false,
    this.isForwarded = false,
    this.messageId,
    this.answeredId,
  });

  /// Within its account. Never given again. A later one has a larger number.
  final String id;

  /// What its sender calls it, and the mail that it says it answers. Claims like
  /// every other header: good for finding that mail among those of the same
  /// conversation, and for nothing else.
  final String? messageId, answeredId;

  /// Mails that answer each other have the same one. A new subject begins
  /// another lane.
  final String laneId;
  final String subject;

  /// The first words. Null until the mail was read.
  final String? preview;

  /// When the server got it. Conversations are ordered by it.
  final DateTime time;

  /// Of the whole mail in bytes.
  final int size;

  /// Null if it is not clear who wrote it.
  final MailContact? from;

  /// The first ones; [peopleCount] are all of both.
  final List<MailContact> to;
  final List<MailContact> cc;

  /// Who got a blind copy of an own mail that was written here. They stand
  /// nowhere in the mail, so no other program and nobody else knows of them, and
  /// [peopleCount] is without them.
  final List<MailContact> bcc;
  final int peopleCount;

  /// From the user, and not only by its own words unless [mark] says so.
  final bool isOwn;
  final bool isUnread;

  /// What has to stand on the mail about its sender, and why, the most important
  /// reason first.
  final SenderMark mark;
  final List<VerdictReason> reasons;

  /// The domain that stands for the mail, or has signed it.
  final String? domain;

  /// Another domain than that of the sender, if the provider of the user has
  /// confirmed that this one has signed the mail, such as a service that sends
  /// letters for others. It says nothing for the sender.
  final String? passedBy;

  /// A press can ask for the sender now, see [OpenMailTalk.checkSender].
  final bool mayCheck;

  /// Where an answer goes: `Reply-To`, the list, or the sender. Of an own mail
  /// whoever got it. Null if nobody can be answered.
  final MailContact? answersTo;

  /// The address of the user from which an answer goes out: the one that the mail
  /// was written to. That of the account if it was none of them.
  final String answersFrom;

  /// Who else gets an answer to all, without the user.
  final List<MailContact> others;

  /// Null until the mail was read.
  final int? fileCount;

  /// Only of an own mail.
  final MailSendState sending;
  final MailFailure? sendingProblem;

  /// Until then it can be taken back without a trace, with
  /// [MailSendState.waiting].
  final DateTime? sendsAt;

  /// Null unless it names a way to get no more of its kind.
  final MailSubscription? subscription;

  /// Whether it may stand beside the chats of a person. Not if its sender was
  /// found to be false, and no spam: nobody may look like somebody whom the user
  /// knows.
  bool get mayStandWithPerson => mark != SenderMark.isFalse && !isSpam;

  /// It lies in the folder for spam. Nothing of it is loaded from the web then,
  /// not even after a press.
  final bool isSpam;

  /// The user has passed it on, here or in another program.
  final bool isForwarded;
}

/// A file that goes out with a mail.
final class MailFileToSend {
  const MailFileToSend({
    required this.name,
    this.type = 'application/octet-stream',
    required this.bytes,
  });

  /// Whoever gets the mail sees it.
  final String name;

  /// Such as `image/png`.
  final String type;
  final Uint8List bytes;

  /// Bytes of all files of one mail together. On their way they are a third
  /// larger, and many servers take mails of up to 25 MB only.
  static const most = 18 * 1000 * 1000;
}

/// A mail of the user that did not go out after all, with everything that he had
/// written down for it. All of it comes from the mail itself.
final class TakenBackMail {
  const TakenBackMail({
    required this.text,
    this.passedOn = '',
    required this.from,
    required this.to,
    this.cc = const [],
    this.bcc = const [],
    this.isWhole = true,
    this.files = const [],
    this.lostFiles = const [],
  });

  /// Only his own words, without signature and quote.
  final String text;

  /// What it passes on, which somebody else has written.
  final String passedOn;
  final String from;

  /// The addresses of everybody who would have got it.
  final List<String> to, cc, bcc;

  /// False if there were more people than [to] and [cc] have.
  final bool isWhole;
  final List<MailFileToSend> files;

  /// The names of those that cannot be read any more.
  final List<String> lostFiles;
}

/// Something that waits a few seconds before the server hears of it.
abstract interface class MailStep {
  /// How many mails it is about.
  int get count;

  /// Until then [takeBack] leaves no trace. After that it moves them back.
  DateTime get until;
  Future<void> takeBack();
}

/// Mails with a false sender, the newest first, and the conversation in which
/// they stand, see [MailDesk.falseMailsFrom].
typedef FalseMails = ({String talkId, List<String> mailIds});

/// With whom a conversation can be one. [likely] have the same name or a domain
/// of the same owner, which proves nothing.
typedef MailCandidates = ({List<MailTalk> likely, List<MailTalk> others});

/// Conversations of one account that probably belong together, such as those of
/// one company with two domains. Only the user can know.
final class MailGroup {
  const MailGroup({
    required this.accountId,
    required this.likeness,
    required this.talks,
  });

  final String accountId;

  /// By what they are alike, for [MailDesk.keepApart].
  final Set<String> likeness;

  /// Two or more, the one with the newest mail first.
  final List<MailTalk> talks;
}

/// Where mails can be put. Nothing is ever deleted for good.
enum MailShelf {
  archive,
  trash,

  /// Also tells the server that it is spam, where that takes such a mark.
  spam,

  /// Where it belongs: the inbox, or for an own mail the folder for those.
  back,
}

/// What a folder is for.
enum MailFolderKind {
  spam,
  trash,
  archive,
  sent,
  drafts,

  /// Every mail of the account, at some providers in place of an archive.
  all,

  /// Mails with a star, wherever they are.
  flagged,

  /// One that the user has made.
  own,
}

/// A folder on the server, without the inbox: that is what the conversations
/// are.
final class MailFolderInfo {
  const MailFolderInfo({
    required this.id,
    required this.accountId,
    required this.kind,
    required this.name,
    this.above = const [],
    this.unread = 0,
    this.isChosen = false,
  });

  /// Only on this device.
  final String id;
  final String accountId;
  final MailFolderKind kind;

  /// The user has said what it is for, because the server does not.
  final bool isChosen;

  /// As the server calls it, in letters that people read. Anybody who can write
  /// into the account can choose it.
  final String name;

  /// The names of the folders in which it lies, the outermost first.
  final List<String> above;

  /// Only of spam and of [MailFolderKind.own], otherwise 0.
  final int unread;
}

/// A mail in spam that says it is from somebody whom the user knows. That is a
/// claim and no more.
final class KnownInSpam {
  const KnownInSpam({
    required this.accountId,
    required this.folderId,
    required this.mail,
  });

  final String accountId;
  final String folderId;
  final MailItem mail;
}

/// Mails on the screen. Reading one shows nothing to its sender.
abstract interface class OpenMails {
  /// The newest first. Each [updates] has a new list.
  List<MailItem> get mails;
  bool get hasOlder;

  /// After anything of the above has changed.
  Stream<void> get updates;

  /// Loads the next older ones, from the vault and then from the server.
  /// Completes when they are in [mails].
  Future<void> loadOlder();

  /// The whole mail as it came, for the reading view. Loads it if it is not
  /// here. Whoever calls it opens the mail: if the rules in section 4 of the
  /// plan allow it, the sender is checked then too.
  Future<Uint8List> source(String mailId);

  /// Asks for the key of the sender, after a press.
  Future<void> checkSender(String mailId);

  Future<void> close();
}

/// A folder that is on the screen. It shows at once what is on this device, and
/// asks the server for the rest.
abstract interface class OpenMailFolder implements OpenMails {
  /// Null once the server has it no more.
  MailFolderInfo? get folder;

  /// The server is asked now, so what is here may not be all.
  bool get isReading;

  /// Why the server could not be asked. What is here stays.
  MailFailure? get problem;

  /// Asks the server again.
  Future<void> read();

  Future<void> mark(String mailId, {required bool isRead});

  /// From now on [mails] are only those with the words of [query], as far as
  /// they are on this device. With null all of the folder again. Completes when
  /// they are there.
  Future<void> find(SearchQuery? query);

  /// Where the words of [find] stand in a mail of [mails].
  MailFound? foundIn(String mailId);

  /// Where [mailId] can go from here.
  List<MailShelf> shelvesFor(String mailId);

  /// Fails with [MailFailure.noFolder] if the account has none for it.
  Future<MailStep> move(String mailId, MailShelf shelf);
}

/// A conversation that is on the screen.
abstract interface class OpenMailTalk implements OpenMails {
  /// Null once it has no mails any more.
  MailTalk? get talk;

  /// Has [mails] go back as far as [mailId], if this device has it. Says whether
  /// it is there then. No server is asked.
  Future<bool> reach(String mailId);

  /// Answers in the lane of [mailId]: the subject, the quote and the headers
  /// come from it. Goes to [MailItem.answersTo] and [cc], without a word of it
  /// also to [bcc], and out from [MailItem.answersFrom], or from another one of
  /// [OwnMailAccount.addresses]. Completes once the mail is safe in the vault; it
  /// is in [mails] then, and waits until [MailItem.sendsAt]. Fails with
  /// [MailFailure.tooLarge] if [files] are more than [MailFileToSend.most].
  ///
  /// [to] is the address that the user has seen, and with [others] the answer
  /// goes to all, whom he has seen as well. If the mail says something else by
  /// now, this fails with [MailFailure.otherRecipient]. [mailId] need not be
  /// among [mails].
  Future<void> answer(
    String mailId,
    String text, {
    required String to,
    List<String>? others,
    String? from,
    List<String> cc = const [],
    List<String> bcc = const [],
    List<MailFileToSend> files = const [],
  });

  /// The mail [mailId] of this conversation, also if it is older than [mails].
  /// If it is gone, one that calls itself [messageId]: anybody can claim that, so
  /// whoever takes it compares what matters. Null without any.
  Future<MailItem?> find(String mailId, {String? messageId});

  /// Every mail of the conversation has been seen up to [upTo], or up to the
  /// newest of [mails]. With [whose] only those of which it says so for the
  /// sender: nobody has seen what is hidden between them.
  Future<void> markRead({
    String? upTo,
    bool Function(MailContact? from)? whose,
  });

  /// Marks the mail [mailId] as unread again, or the newest one that the user
  /// has got.
  Future<void> markUnread({String? mailId});

  /// Of one mail, or of the whole conversation. Own mails are never spam.
  Future<MailStep> putAway(MailShelf shelf, {String? mailId});

  /// How to unsubscribe by [mailId]. Only after a press: if nobody has looked at
  /// the sender yet, this does, and may ask its name server. Nothing else
  /// leaves the device.
  Future<UnsubscribeOffer> unsubscribeWays(String mailId);

  /// Goes [way], which has to be one that [unsubscribeWays] offers now. Fails
  /// with [MailFailure.refused] if the server did not say yes, and with
  /// [MailFailure.noConnection] if it did not answer. Returns what takes back a
  /// mail that waits. For a page there is nothing to do here.
  Future<MailStep?> unsubscribe(String mailId, UnsubscribeWay way);
}

/// The mail accounts of the user, with their conversations. Everything is in the
/// vault; whoever locks it closes this first. All methods throw only
/// [MailException].
abstract interface class MailDesk {
  /// In the order in which they were added.
  List<OwnMailAccount> get accounts;

  /// The newest first, from all accounts. Without those that show no mail. What
  /// the user keeps at a place of the list is always there, however old it is.
  List<MailTalk> get talks;

  /// Whether the vault has more than [talks], see [loadMoreTalks].
  bool get hasMoreTalks;

  /// After [accounts] or [talks] have changed. Bundled: not for every mail.
  Stream<void> get updates;

  /// New mails in the inboxes, and then every change of them, such as when one
  /// is read or put away elsewhere. Nothing comes of what an account has when it
  /// is read for the first time after [MailDesk] was opened.
  Stream<MailNews> get news;

  /// Cards for orders, and the rules for them.
  OrderDesk get orders;

  /// What the app knows about the provider of [address]. Nobody is asked.
  Future<MailProviderHint> hintFor(String address);

  /// Looks for the servers of [address], which takes a few seconds: what has
  /// worked before, the list within the app, the name server, the website of the
  /// domain, and usual names. All of them learn the domain and no address.
  /// Anything that does not work is part of the answer.
  ///
  /// With [incoming] and [outgoing] only these are looked at, as the user has
  /// typed them: a name with or without a port. An empty one is looked for.
  Future<MailServersFound> findServers(
    String address, {
    String? incoming,
    String? outgoing,
  });

  /// Signs in to both servers, and only then stores the account. [password]
  /// goes nowhere but into the vault and, encrypted, to the two servers.
  ///
  /// It goes without a question only to servers of the owner of the domain, to
  /// those that the domain names on its website, to those in the list within the
  /// app, and to those where it worked before for this domain. For every other one
  /// this fails with [MailFailure.refused], unless its name is among [confirmed]:
  /// those that the user has typed or agreed to.
  Future<OwnMailAccount> addAccount({
    required String address,
    required String password,
    required MailSettings settings,
    Set<String> confirmed = const {},
    String name = '',
  });

  /// Changes the password, and goes on with everything that waits.
  Future<void> renewPassword(String accountId, String password);

  /// Signs in to other servers with the password that is there, and only then
  /// uses them. [confirmed] as in [addAccount].
  Future<void> changeServers(
    String accountId,
    MailSettings settings, {
    Set<String> confirmed = const {},
  });

  /// What others see beside the address, from the next mail on.
  Future<void> rename(String accountId, String name);

  /// See [OwnMailAccount.signature]. From the next mail on. Fails with
  /// [MailFailure.tooLarge] if it is no signature any more but a letter.
  Future<void> sign(String accountId, String signature);

  /// Adds [alias] without an ID to an account, otherwise changes the one with
  /// it. Fails with [MailFailure.invalidAddress], and with
  /// [MailFailure.alreadyAdded] if the account has this address. Mails from it
  /// are the user's own from then on.
  Future<void> saveAlias(String accountId, OwnMailAddress alias);

  /// Nothing goes out from it any more. What was sent stays.
  Future<void> removeAlias(String accountId, String aliasId);

  /// Addresses of "Hide My Email" to which mails of an account came, and that
  /// are none of its own yet. Only to be shown: anybody can write to an address
  /// that looks like one, so the user has to know it.
  Future<List<String>> proposedAliases(String accountId);

  /// See [OwnMailAccount.asksForKeys]. Opening a mail from somebody to whom the
  /// user has written, and a press for it, ask in any case.
  Future<void> askForKeys(String accountId, {required bool isOn});

  /// Whether what [server] writes into the mails of an account counts, see
  /// [OwnMailAccount.checker]. After a change the mails are looked at again in
  /// the background. Fails with [MailFailure.gone] if it is another one by now.
  Future<void> answerChecker(
    String accountId,
    String server,
    CheckerAnswer answer,
  );

  /// Deletes the account with everything of it on this device, also what was not
  /// sent. On the server nothing changes.
  Future<void> removeAccount(String accountId);

  /// How many mails of an account have not gone out. To ask before removing it.
  Future<int> countUnsent(String accountId);

  /// Domains that the user deals with. A link that looks like one of them is
  /// shown with a warning.
  Iterable<String> get knownDomains;

  /// Finds single mails, in all accounts.
  MailSearch get search;

  Future<void> loadMoreTalks();

  /// Keeps conversations at [place] of the list with these [numbers], and
  /// nowhere else. Also moves them there. [talks] change at once. If another
  /// conversation takes one in, the place goes along.
  Future<void> keep(KeptPlace place, Map<String, int> numbers);

  /// The conversation goes back into the ordinary list.
  Future<void> letGo(String talkId);

  /// The conversation with [address] in an account, if there is one.
  Future<MailTalk?> talkWith(String accountId, String address);

  /// The mails that say they come from one of [addresses], and whose sender was
  /// found to be false. They stand with the unclear senders and never with the
  /// person. Null without any.
  Future<FalseMails?> falseMailsFrom(
    String accountId,
    Iterable<String> addresses,
  );

  Future<OpenMailTalk> openTalk(String talkId);

  /// The conversation in which the mail [mailId] stands now, or without one what
  /// [talkId] has become: others can have been joined to it, or taken out of it.
  /// The unclear senders are nobody's conversation and do not count. Null if all
  /// of it is gone.
  Future<String?> talkNow(String talkId, {String? mailId});

  /// The folders of all accounts as far as they are known here. In the order of
  /// the accounts: first those with a purpose, then the user's own by their
  /// names.
  Future<List<MailFolderInfo>> folders();

  /// Asks the servers which folders there are and how much is unread in them.
  /// [updates] says when something is known.
  Future<void> lookForFolders();

  Future<OpenMailFolder> openFolder(String folderId);

  /// The folder of [accountId] that is for spam, where its server does not say
  /// so. With null none is.
  Future<void> chooseSpam(String accountId, String? folderId);

  /// Mails in spam that nobody has read and that came in the last two weeks,
  /// from an address to which the user has written, or that is one of [people].
  /// Without those of which the provider says that the sender is false. The
  /// newest first.
  Future<List<KnownInSpam>> knownInSpam({Set<String> people = const {}});

  /// The list shows [talk], so its [MailTalk.logo] is of use. If none is here or
  /// it is old, the website of the domain is asked for it in the background, at
  /// most once a month whatever comes of it. [updates] says when it is there.
  ///
  /// Never to be called for a conversation that is opened: the website would
  /// learn when somebody reads.
  void wantLogo(MailTalk talk);

  /// The logo of [talk] as a small picture that was drawn here. Null if none is
  /// on this device.
  Future<Uint8List?> logo(MailTalk talk);

  /// The conversations of the same account with which [talkId] can be one, in
  /// each group the newest first. With [query] only those with it in their name or
  /// an address. Not all if there are many: then the search finds the rest.
  Future<MailCandidates> candidatesFor(String talkId, {String query = ''});

  /// Makes one of several conversations of an account. Returns the way back. It
  /// stays so, and whoever belongs to one of them by name and domain comes along.
  /// With [name] the user calls it so.
  Future<Future<void> Function()> joinTalks(
    List<String> talkIds, {
    String? name,
  });

  /// What the user calls a conversation, only here and for nobody else. With null
  /// it has the name from the mails again. Returns the way back.
  Future<Future<void> Function()> renameTalk(String talkId, String? name);

  /// Conversations that probably belong together, the largest groups first.
  Future<List<MailGroup>> groupsToTidy();

  /// Never proposes [group] again. Returns the way back.
  Future<Future<void> Function()> keepApart(MailGroup group);

  /// Takes back what the user has joined, or else what the app has. Returns the
  /// way back. It never joins them by itself again.
  ///
  /// With [address], one of [MailTalk.addresses], only this one leaves the
  /// others.
  Future<Future<void> Function()> separateTalk(
    String talkId, {
    String? address,
  });

  /// A new mail to [to], one address at least, that begins a lane of its own.
  /// Everybody sees who gets a copy by [cc], and nobody who gets one by [bcc].
  /// Who stands there twice gets it once, and in sight if one of them is. Returns the ID of its
  /// conversation, where it waits like [OpenMailTalk.answer]. Goes out from
  /// [OwnMailAccount.address], or from [from], one of its addresses.
  ///
  /// [forwards] is the mail of [accountId] that it passes on, which is marked
  /// once this one has gone out. Its words are [passedOn] and stand below
  /// [text]: no sign in them is read, as somebody else has written them.
  Future<String> write({
    required String accountId,
    required List<String> to,
    List<String> cc = const [],
    List<String> bcc = const [],
    required String subject,
    required String text,
    String passedOn = '',
    String? from,
    String? forwards,
    List<MailFileToSend> files = const [],
  });

  /// Takes back a mail that waits, or gives up one that was not sent. Returns
  /// its text, so that nothing is lost. Fails with [MailFailure.gone] if it is
  /// on its way.
  Future<TakenBackMail> takeBackMail(String accountId, String mailId);

  /// Sends one again that was not sent. Of one that is unknown only with
  /// [mayRepeat]: it may arrive twice then, which the user was told.
  Future<void> sendAgain(
    String accountId,
    String mailId, {
    bool mayRepeat = false,
  });

  /// Work that is in everybody's way is only done while [isQuiet] says so: the
  /// app is in front and nobody uses it. Without this it is never done. Nothing
  /// that is deleted can be read or found until then either.
  void tidyWhen(bool Function() isQuiet);

  /// Looks for new mail now, such as when the app comes to the front. Ends once
  /// every account has looked, or cannot.
  Future<void> refresh();

  /// Ends all connections and closes every [OpenMailTalk].
  Future<void> close();
}
