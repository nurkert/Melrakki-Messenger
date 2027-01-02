// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

import 'fake_mail_search.dart';
import 'fake_orders.dart';

const ownMail = 'anna@example.org';

/// A plain mail with [files], as another program would write it.
Uint8List plainMail(
  String text, {
  String subject = 'Hut',
  Map<String, List<int>> files = const {},
}) {
  final head =
      'From: Lea <lea@example.net>\r\nTo: Anna <$ownMail>\r\n'
      'Subject: $subject\r\nMIME-Version: 1.0\r\n';
  final body =
      'Content-Type: text/plain; charset=utf-8\r\n'
      'Content-Transfer-Encoding: base64\r\n\r\n'
      '${base64.encode(utf8.encode(text))}\r\n';
  if (files.isEmpty) return utf8.encode('$head$body');
  return utf8.encode(
    '${head}Content-Type: multipart/mixed; boundary="b"\r\n\r\n--b\r\n$body'
    '${[for (final MapEntry(:key, :value) in files.entries) '--b\r\nContent-Type: application/octet-stream; name="$key"\r\n'
          'Content-Disposition: attachment; filename="$key"\r\n'
          'Content-Transfer-Encoding: base64\r\n\r\n${base64.encode(value)}\r\n'].join()}'
    '--b--\r\n',
  );
}

/// A mail in a [FakeMailTalk], with what it holds.
final class FakeMailItem {
  FakeMailItem(
    this.text, {
    Uint8List? raw,
    this.subject = 'Hut',
    required this.time,
    this.isOwn = false,
    this.isUnread = false,
    this.lane = '1',
    this.from,
    this.to = toUser,
    this.others = const [],
    this.mark = SenderMark.none,
    this.reasons = const [],
    this.domain,
    this.passedBy,
    this.answersTo,
    this.canAnswer = true,
    this.sending = MailSendState.sent,
    this.problem,
    this.size,
    this.ways = const [],
    this.doubt,
    this.ended,
    this.answers,
    Map<String, List<int>> files = const {},
  }) : raw = raw ?? plainMail(text, subject: subject, files: files);

  static const toUser = [MailContact(ownMail, 'Anna')];

  final String text;
  final Uint8List raw;
  final String subject;
  DateTime time;
  final bool isOwn;
  bool isUnread;
  final String lane;
  final MailContact? from;
  List<MailContact> to;
  List<MailContact> others;

  /// Those that went out with an own mail.
  List<MailFileToSend> sentFiles = const [];
  String passedOn = '';
  List<MailContact> bcc = const [];
  SenderMark mark;

  /// It lies in the folder for spam, and is still here.
  bool isSpam = false;
  bool isForwarded = false;
  final List<VerdictReason> reasons;
  final String? domain, passedBy;
  MailContact? answersTo;
  final bool canAnswer;
  MailSendState sending;
  MailFailure? problem;
  DateTime? sendsAt;
  final int? size;

  /// How to unsubscribe, or why nothing is offered though the mail names a way.
  final List<UnsubscribeWay> ways;
  final UnsubscribeDoubt? doubt;
  DateTime? ended;
  late String id;

  /// The mail that this one answers.
  final FakeMailItem? answers;
}

/// A conversation by mail that is there from the beginning.
final class FakeMailTalk {
  FakeMailTalk(
    this.id,
    this.address, {
    this.name,
    this.kind = ConversationKind.person,
    this.accountId = 'one',
    required this.mails,
    this.older = const [],
    this.endless,
    this.logoDomain,
    this.logo,
    this.pinOrder,
    this.endOrder,
    List<String>? addresses,
  }) : addresses = addresses ?? [address];

  /// Whose logo it may have, and the one that is here.
  final String? logoDomain;
  Uint8List? logo;

  final String id;
  final String address;
  final String? name;
  String? ownName;
  final ConversationKind kind;
  final String accountId;

  /// All that are one in it.
  List<String> addresses;

  /// The newest first.
  List<FakeMailItem> mails;

  /// Come with each call for older ones.
  List<FakeMailItem> older;

  /// Older still: nobody has loaded them, and only whoever asks for one of them
  /// gets it.
  List<FakeMailItem> beyond = const [];

  /// Gives every page of a conversation that never ends.
  List<FakeMailItem> Function()? endless;

  /// Where the user keeps it, see [MailTalk.pinOrder].
  int? pinOrder, endOrder;
}

MailServer mailServer(String host, int port) => MailServer(
  host: host,
  port: port,
  security: port == 587 ? TransportSecurity.startTls : TransportSecurity.tls,
);

final ownSettings = MailSettings(
  userName: ownMail,
  incoming: mailServer('imap.example.org', 993),
  outgoing: mailServer('smtp.example.org', 465),
);

/// What a search ends with. Without an [incoming] or [outgoing] failure they are
/// good.
MailServersFound foundAt({
  String incoming = 'imap.example.org',
  String outgoing = 'smtp.example.org',
  MailFailure? incomingFailure,
  MailFailure? outgoingFailure,
  MailFailure? failure,
  String? otherName,
  String? didYouMean,
  List<String> strangers = const [],
  Uri? help,
}) => MailServersFound(
  incoming: MailServerFinding(
    host: incoming,
    server: incomingFailure == null ? mailServer(incoming, 993) : null,
    failure: incomingFailure,
    otherName: otherName,
    didYouMean: didYouMean,
  ),
  outgoing: MailServerFinding(
    host: outgoing,
    server: outgoingFailure == null ? mailServer(outgoing, 465) : null,
    failure: outgoingFailure,
  ),
  source: MailSettingsSource.guess,
  failure: failure,
  strangers: strangers,
  help: help,
);

/// A folder with mails that are there from the beginning.
final class FakeMailFolder {
  FakeMailFolder(
    this.kind, {
    String? name,
    this.accountId = 'one',
    this.above = const [],
    this.mails = const [],
    this.older = const [],
    this.beyond = 0,
  }) : name = name ?? kind.name;

  MailFolderKind kind;
  bool isChosen = false;
  final String name;
  final String accountId;
  final List<String> above;

  /// The newest first. Each says itself who sent it.
  List<FakeMailItem> mails;

  /// Come with each call for older ones.
  List<FakeMailItem> older;

  /// Unread ones that only the server has.
  int beyond;

  String get id => '$accountId:${above.join()}$name';

  MailFolderInfo get info => MailFolderInfo(
    id: id,
    accountId: accountId,
    kind: kind,
    isChosen: isChosen,
    name: name,
    above: above,
    unread: kind == MailFolderKind.spam || kind == MailFolderKind.own
        ? beyond + mails.where((mail) => mail.isUnread).length
        : 0,
  );
}

/// Mail without a server. Nothing waits: what the real one does in the
/// background happens when a test says so.
final class FakeMailDesk implements MailDesk {
  FakeMailDesk({
    this.accounts = const [
      OwnMailAccount(
        id: 'one',
        address: ownMail,
        name: 'Anna',
        state: MailAccountState.online,
      ),
    ],
    List<FakeMailTalk> talks = const [],
    this.folderList = const [],
    this.now = DateTime.now,
    this.losesFiles = false,
  }) : stored = [...talks];

  /// The same mail after a start: [before] is closed.
  FakeMailDesk.after(FakeMailDesk before)
    : accounts = before.accounts,
      folderList = before.folderList,
      now = before.now,
      stored = before.stored,
      losesFiles = before.losesFiles {
    _ids = before._ids;
    _next = before._next;
  }

  final DateTime Function() now;

  @override
  late final FakeMailSearch search = FakeMailSearch(this);
  List<FakeMailTalk> stored;
  List<FakeMailFolder> folderList;
  final openedFolders = <FakeOpenFolder>[];

  /// What the next call of these fails with.
  MailFailure? folderFailure, readFailure, moveFailure;

  /// An open folder asks its server until this is done.
  Completer<void>? reads;

  /// IDs of mails in spam that say they are from somebody the user knows.
  final knownSpam = <FakeMailItem>{};
  final opened = <FakeOpenTalk>[];
  final _updates = StreamController<void>.broadcast(sync: true);
  final _news = StreamController<MailNews>.broadcast(sync: true);
  final _arrived = <FakeMailItem>{};
  var _next = 1;

  /// Mails are marked as read, and whoever asked still waits for this.
  Future<void> Function()? reading;

  /// The same for an answer, which is shown already.
  Future<void> Function()? answering;

  /// What the next call of these fails with.
  MailFailure? addFailure, findFailure, sendFailure, sourceFailure, openFailure;
  MailFailure? lookFailure, unsubscribeFailure;
  MailProviderHint hint = const MailProviderHint();

  /// What the search finds, and what it finds of servers that were typed in.
  MailServersFound found = foundAt();
  MailServersFound? typed;

  /// Opening a conversation waits for it.
  Future<void>? opening;

  /// The next search waits for it.
  Future<void>? searching;
  Future<void>? signingIn;

  @override
  late final FakeOrders orders = FakeOrders(this);

  /// What the desk was told, in words.
  final said = <String>[];

  /// How often the bytes of a mail were asked for. Not among what was [said]: a
  /// screen does so by itself, sooner or later.
  var sourcesRead = 0;
  String? password;
  var unsent = 0;
  var isClosed = false;

  @override
  List<OwnMailAccount> accounts;

  @override
  bool hasMoreTalks = false;

  @override
  Iterable<String> knownDomains = const ['example.org'];

  @override
  Stream<void> get updates => _updates.stream;

  @override
  Stream<MailNews> get news => _news.stream;

  /// A mail comes into the inbox.
  void arrive(
    FakeMailTalk talk,
    FakeMailItem mail, {
    Arrival arrival = Arrival.live,
  }) {
    if (!stored.contains(talk)) stored.add(talk);
    talk.mails = [mail, ...talk.mails];
    _arrived.add(mail);
    tell(arrival: arrival, arrived: {idOf(mail)});
  }

  void tell({Arrival arrival = Arrival.live, Set<String> arrived = const {}}) {
    _updates.add(null);
    _news.add(
      MailNews(arrival, [
        for (final talk in stored)
          MailTalkNews(
            talk.id,
            unread: [
              for (final mail in talk.mails)
                if (_arrived.contains(mail) && mail.isUnread)
                  itemOf(talk, mail),
            ],
            arrived: arrived,
          ),
      ]),
    );
    for (final one in opened) {
      one._tell();
    }
    for (final one in openedFolders) {
      one._tell();
    }
  }

  MailItem itemIn(FakeMailFolder folder, FakeMailItem mail) {
    final isSpam = folder.kind == MailFolderKind.spam;
    return MailItem(
      id: mail.id = idOf(mail),
      laneId: '0',
      subject: mail.subject,
      // Spam is not read before somebody opens it.
      preview: isSpam ? null : mail.text,
      time: mail.time,
      size: mail.raw.length,
      from: mail.isOwn ? const MailContact(ownMail, 'Anna') : mail.from,
      to: mail.to,
      peopleCount: mail.to.length,
      isOwn: mail.isOwn,
      isUnread: mail.isUnread,
      mark: mail.mark,
      reasons: mail.reasons,
      isSpam: isSpam,
    );
  }

  @override
  Future<List<MailFolderInfo>> folders() async => [
    for (final folder in folderList) folder.info,
  ];

  @override
  Future<void> lookForFolders() async => said.add('look for folders');

  @override
  Future<OpenMailFolder> openFolder(String folderId) async {
    if (folderFailure case final failure?) throw MailException(failure);
    final folder = folderList.where((one) => one.id == folderId).firstOrNull;
    if (folder == null) throw const MailException(MailFailure.noFolder);
    final open = FakeOpenFolder._(this, folder);
    openedFolders.add(open);
    unawaited(open.read());
    return open;
  }

  @override
  Future<void> chooseSpam(String accountId, String? folderId) async {
    for (final folder in folderList) {
      if (folder.accountId != accountId) continue;
      if (folder.isChosen || folder.id == folderId) {
        folder
          ..isChosen = folder.id == folderId
          ..kind = folder.isChosen ? MailFolderKind.spam : MailFolderKind.own;
      }
    }
    said.add('spam is $folderId');
    tell();
  }

  @override
  Future<List<KnownInSpam>> knownInSpam({
    Set<String> people = const {},
  }) async => [
    for (final folder in folderList)
      if (folder.kind == MailFolderKind.spam)
        for (final mail in folder.mails)
          if (mail.isUnread &&
              (knownSpam.contains(mail) || people.contains(mail.from!.address)))
            KnownInSpam(
              accountId: folder.accountId,
              folderId: folder.id,
              mail: itemIn(folder, mail),
            ),
  ];

  /// What open mails still say although the address is gone.
  String? keepsAnswersFrom;

  /// A new mail is among the others already, and whoever wrote it waits for
  /// this.
  Future<void> Function()? writing;

  MailItem itemOf(FakeMailTalk talk, FakeMailItem mail) {
    mail.id = idOf(mail);
    final other = MailContact(talk.address, talk.name ?? '');
    return MailItem(
      id: mail.id,
      laneId: mail.lane,
      subject: mail.subject,
      preview: mail.text.length > 300 ? mail.text.substring(0, 300) : mail.text,
      time: mail.time,
      size: mail.size ?? mail.raw.length,
      from: mail.isOwn
          ? mail.from ?? const MailContact(ownMail, 'Anna')
          : mail.from ?? (talk.kind == ConversationKind.unclear ? null : other),
      to: mail.isOwn && identical(mail.to, FakeMailItem.toUser)
          ? [other]
          : mail.to,
      cc: mail.others,
      bcc: mail.bcc,
      peopleCount: 1 + mail.others.length,
      isOwn: mail.isOwn,
      isUnread: mail.isUnread,
      isSpam: mail.isSpam,
      isForwarded: mail.isForwarded,
      mark: mail.mark,
      reasons: mail.reasons,
      domain: mail.domain,
      passedBy: mail.passedBy,
      mayCheck: mail.mark == SenderMark.notChecked,
      answersTo: mail.canAnswer && talk.kind != ConversationKind.unclear
          ? mail.answersTo ?? other
          : null,
      answersFrom:
          keepsAnswersFrom ??
          [
            for (final one in accounts)
              if (one.id == talk.accountId)
                one.addresses.firstWhere(
                  (address) => mail.to.any((to) => to.address == address),
                  orElse: () => one.address,
                ),
          ].firstOrNull ??
          '',
      others: mail.others,
      sending: mail.sending,
      sendingProblem: mail.problem,
      sendsAt: mail.sendsAt,
      messageId: '${mail.id}@example.org',
      answeredId: switch (mail.answers) {
        null => null,
        final one => '${idOf(one)}@example.org',
      },
      subscription: mail.ways.isEmpty && mail.doubt == null
          ? null
          : MailSubscription(mail.id, ended: mail.ended),
    );
  }

  var _ids = Expando<String>();
  String idOf(FakeMailItem mail) => _ids[mail] ??= '${_next++}';

  MailTalk? talkOf(FakeMailTalk talk) {
    _were[talk.id] = (talk.accountId, talk.address);
    return _talkOf(talk);
  }

  MailTalk? _talkOf(FakeMailTalk talk) => talk.mails.isEmpty
      ? null
      : MailTalk(
          id: talk.id,
          accountId: talk.accountId,
          kind: talk.kind,
          address: talk.address,
          addresses: talk.addresses,
          name: talk.ownName ?? talk.name,
          ownName: talk.ownName,
          claimedName: talk.name,
          count: talk.mails.length,
          receivedMark: talk.mails.where((one) => !one.isOwn).firstOrNull?.mark,
          hasReceived: talk.mails.any((one) => !one.isOwn),
          unread: talk.mails.where((mail) => mail.isUnread).length,
          newest: itemOf(talk, talk.mails.first),
          subscription: switch (talk.mails.where((one) => !one.isOwn)) {
            final got when got.isEmpty => null,
            final got => itemOf(talk, got.first).subscription,
          },
          logo: switch (talk.logoDomain) {
            null => null,
            final domain => SenderLogo(
              domain,
              talk.logo == null ? null : DateTime(2026),
            ),
          },
          pinOrder: talk.pinOrder,
          endOrder: talk.endOrder,
        );

  @override
  List<MailTalk> get talks =>
      [for (final talk in stored) ?talkOf(talk)]
        ..sort((a, b) => b.newest.time.compareTo(a.newest.time));

  /// The conversations whose logo was asked for.
  final wantedLogos = <String>[];

  @override
  void wantLogo(MailTalk talk) => wantedLogos.add(talk.id);

  @override
  Future<Uint8List?> logo(MailTalk talk) async =>
      stored.where((one) => one.id == talk.id).firstOrNull?.logo;

  @override
  Future<MailProviderHint> hintFor(String address) async => hint;

  @override
  Future<MailServersFound> findServers(
    String address, {
    String? incoming,
    String? outgoing,
  }) async {
    said.add(
      incoming == null ? 'search $address' : 'look at $incoming, $outgoing',
    );
    await searching;
    if (findFailure case final failure?) throw MailException(failure);
    return incoming == null ? found : typed ?? found;
  }

  @override
  Future<OwnMailAccount> addAccount({
    required String address,
    required String password,
    required MailSettings settings,
    Set<String> confirmed = const {},
    String name = '',
  }) async {
    said.add(
      'add $address at ${settings.incoming.host}'
      '${confirmed.isEmpty ? '' : ', seen ${confirmed.join(' ')}'}',
    );
    await signingIn;
    if (addFailure case final failure?) throw MailException(failure);
    this.password = password;
    final added = OwnMailAccount(
      id: 'added',
      address: address,
      name: name,
      state: MailAccountState.connecting,
      isFirstSync: true,
      settings: settings,
    );
    accounts = [...accounts, added];
    tell();
    return added;
  }

  void _change(
    String accountId, {
    String? name,
    MailSettings? settings,
    MailAccountState? state,
    MailChecker? checker,
    bool? asksForKeys,
    String? signature,
    List<OwnMailAddress>? aliases,
  }) {
    accounts = [
      for (final one in accounts)
        one.id != accountId
            ? one
            : OwnMailAccount(
                id: one.id,
                address: one.address,
                name: name ?? one.name,
                state: state ?? one.state,
                settings: settings ?? one.settings,
                checker: checker ?? one.checker,
                asksForKeys: asksForKeys ?? one.asksForKeys,
                signature: signature ?? one.signature,
                aliases: aliases ?? one.aliases,
              ),
    ];
    tell();
  }

  @override
  Future<void> renewPassword(String accountId, String password) async {
    if (addFailure case final failure?) throw MailException(failure);
    this.password = password;
    _change(accountId, state: MailAccountState.online);
  }

  @override
  Future<void> changeServers(
    String accountId,
    MailSettings settings, {
    Set<String> confirmed = const {},
  }) async {
    said.add(
      'move to ${settings.incoming.host} ${settings.outgoing.host} '
      'as ${settings.userName}',
    );
    if (addFailure case final failure?) throw MailException(failure);
    _change(accountId, settings: settings);
  }

  @override
  Future<void> rename(String accountId, String name) async {
    said.add('call $name');
    _change(accountId, name: name);
  }

  @override
  Future<void> sign(String accountId, String signature) async {
    said.add('sign $signature');
    _change(accountId, signature: signature);
  }

  /// What the next call of [saveAlias] fails with.
  MailFailure? aliasFailure;

  /// Mails came to these.
  List<String> proposed = const [];

  OwnMailAccount _accountOf(String id) =>
      accounts.firstWhere((one) => one.id == id);

  @override
  Future<void> saveAlias(String accountId, OwnMailAddress alias) async {
    said.add('alias ${alias.address} "${alias.name}" "${alias.signature}"');
    if (aliasFailure case final failure?) throw MailException(failure);
    final known = _accountOf(accountId).aliases;
    final saved = OwnMailAddress(
      id: alias.id.isEmpty ? 'alias ${_next++}' : alias.id,
      address: alias.address,
      name: alias.name,
      signature: alias.signature,
    );
    _change(
      accountId,
      aliases: [
        for (final one in known) one.id == alias.id ? saved : one,
        if (alias.id.isEmpty) saved,
      ],
    );
  }

  @override
  Future<void> removeAlias(String accountId, String aliasId) async {
    said.add('remove $aliasId');
    _change(
      accountId,
      aliases: [
        for (final one in _accountOf(accountId).aliases)
          if (one.id != aliasId) one,
      ],
    );
  }

  @override
  Future<List<String>> proposedAliases(String accountId) async {
    final known = _accountOf(accountId).addresses;
    return [
      for (final one in proposed)
        if (!known.contains(one)) one,
    ];
  }

  @override
  Future<void> askForKeys(String accountId, {required bool isOn}) async {
    said.add('ask for keys: $isOn');
    _change(accountId, asksForKeys: isOn);
  }

  @override
  Future<void> answerChecker(
    String accountId,
    String server,
    CheckerAnswer answer,
  ) async {
    said.add('${answer.name} to $server');
    if (answerFailure case final failure?) throw MailException(failure);
    final before = accounts.firstWhere((one) => one.id == accountId).checker!;
    _change(
      accountId,
      checker: MailChecker(
        server,
        isOfProvider: before.isOfProvider,
        isTrusted: answer == CheckerAnswer.yes,
      ),
    );
  }

  /// What the next answer about a checker fails with.
  MailFailure? answerFailure;

  @override
  Future<void> removeAccount(String accountId) async {
    said.add('remove $accountId');
    accounts = [
      for (final one in accounts)
        if (one.id != accountId) one,
    ];
    stored = [
      for (final one in stored)
        if (one.accountId != accountId) one,
    ];
    tell();
    await removing?.call();
  }

  /// An account is gone from the list, and its files still have to go.
  Future<void> Function()? removing;

  @override
  Future<int> countUnsent(String accountId) async => unsent;

  FakeMailTalk _talk(String id) => stored.firstWhere(
    (one) => one.id == id,
    orElse: () => throw const MailException(MailFailure.gone),
  );

  /// The list shows a place already, and the desk answers only after this.
  Completer<void>? keeping;

  @override
  Future<void> keep(KeptPlace place, Map<String, int> numbers) async {
    said.add('keep ${place.name} ${numbers.keys.join(' ')}');
    for (final MapEntry(key: id, value: number) in numbers.entries) {
      _talk(id)
        ..pinOrder = place == KeptPlace.top ? number : null
        ..endOrder = place == KeptPlace.end ? number : null;
    }
    tell();
    await keeping?.future;
  }

  @override
  Future<void> letGo(String talkId) async {
    said.add('let go $talkId');
    _talk(talkId)
      ..pinOrder = null
      ..endOrder = null;
    tell();
    await keeping?.future;
  }

  /// Come with the next call for more.
  List<FakeMailTalk> older = [];

  @override
  Future<void> loadMoreTalks() async {
    said.add('more talks');
    stored.addAll(older);
    older = [];
    hasMoreTalks = false;
    tell();
  }

  @override
  Future<MailTalk?> talkWith(String accountId, String address) async =>
      [...stored, ...older]
          .where((one) => one.address == address && one.accountId == accountId)
          .map(talkOf)
          .firstOrNull;

  @override
  Future<FalseMails?> falseMailsFrom(
    String accountId,
    Iterable<String> addresses,
  ) async {
    final wanted = addresses.map(mailContact).toSet();
    for (final talk in stored) {
      if (talk.accountId != accountId) continue;
      if (talk.kind != ConversationKind.unclear) continue;
      final ids = [
        for (final mail in talk.mails)
          if (mail.mark == SenderMark.isFalse &&
              wanted.contains(mailContact(mail.from?.address ?? '')))
            idOf(mail),
      ];
      if (ids.isNotEmpty) return (talkId: talk.id, mailIds: ids);
    }
    return null;
  }

  /// The address of each conversation that was ever there, by its ID.
  final _were = <String, (String, String)>{};

  @override
  Future<String?> talkNow(String talkId, {String? mailId}) async {
    final all = [
      for (final talk in [...stored, ...older])
        if (talk.kind != ConversationKind.unclear) talk,
    ];
    for (final talk in all) {
      if (mailId != null &&
          talk.accountId == _were[talkId]?.$1 &&
          talk.mails.any((mail) => idOf(mail) == mailId)) {
        return talk.id;
      }
    }
    for (final talk in all) {
      if (talk.id == talkId) return talkId;
    }
    for (final talk in all) {
      if (talk.accountId == _were[talkId]?.$1 &&
          talk.addresses.contains(_were[talkId]?.$2)) {
        return talk.id;
      }
    }
    return null;
  }

  @override
  Future<OpenMailTalk> openTalk(String talkId) async {
    await opening;
    if (openFailure case final failure?) throw MailException(failure);
    final talk = [
      ...stored,
      ...older,
    ].where((one) => one.id == talkId).firstOrNull;
    if (talk == null) throw const MailException(MailFailure.gone);
    final open = FakeOpenTalk._(this, talk);
    opened.add(open);
    return open;
  }

  /// What the next call of [joinTalks] or [separateTalk] fails with.
  MailFailure? joinFailure;

  FakeMailTalk _stored(String id) => stored.firstWhere(
    (one) => one.id == id,
    orElse: () => throw const MailException(MailFailure.gone),
  );

  @override
  Future<MailCandidates> candidatesFor(
    String talkId, {
    String query = '',
  }) async {
    final talk = _stored(talkId);
    final found = [
      for (final one in talks)
        if (one.id != talkId &&
            one.accountId == talk.accountId &&
            one.kind != ConversationKind.unclear &&
            '${one.name} ${one.address}'.toLowerCase().contains(
              query.trim().toLowerCase(),
            ))
          one,
    ];
    return (
      likely: [
        for (final one in found)
          if (one.name == talk.name) one,
      ],
      others: [
        for (final one in found)
          if (one.name != talk.name) one,
      ],
    );
  }

  @override
  Future<Future<void> Function()> joinTalks(
    List<String> talkIds, {
    String? name,
  }) async {
    if (joinFailure case final failure?) throw MailException(failure);
    said.add('join ${talkIds.join(' ')}${name == null ? '' : ' as $name'}');
    final [one, ...others] = [for (final id in talkIds) _stored(id)]
      ..sort((a, b) => a.id.compareTo(b.id));
    final before = (one.mails, one.addresses, one.ownName);
    one
      ..ownName = name ?? one.ownName
      ..mails = ([...one.mails, for (final other in others) ...other.mails]
        ..sort((a, b) => b.time.compareTo(a.time)))
      ..addresses = [
        ...one.addresses,
        for (final other in others) ...other.addresses,
      ];
    stored = [
      for (final talk in stored)
        if (!others.contains(talk)) talk,
    ];
    tell();
    return () async {
      // In whichever order things are taken back.
      stored = [...stored, ...others];
      one
        ..mails = before.$1
        ..addresses = before.$2
        ..ownName = before.$3;
      tell();
    };
  }

  /// Without the mails of the others, which the test does not ask for.
  @override
  Future<Future<void> Function()> separateTalk(
    String talkId, {
    String? address,
  }) async {
    if (joinFailure case final failure?) throw MailException(failure);
    said.add('separate $talkId${address == null ? '' : ' $address'}');
    final talk = _stored(talkId);
    final before = talk.addresses;
    talk.addresses = address == null
        ? [talk.address]
        : [
            for (final one in before)
              if (one != address) one,
          ];
    tell();
    return () async {
      talk.addresses = before;
      tell();
    };
  }

  @override
  Future<Future<void> Function()> renameTalk(
    String talkId,
    String? name,
  ) async {
    if (joinFailure case final failure?) throw MailException(failure);
    said.add('rename $talkId $name');
    final talk = _stored(talkId);
    final before = talk.ownName;
    talk.ownName = name;
    tell();
    return () async {
      talk.ownName = before;
      tell();
    };
  }

  /// By name. Those that the user keeps apart are in [apart].
  final apart = <String>{};

  @override
  Future<List<MailGroup>> groupsToTidy() async {
    final byName = <(String, String), List<MailTalk>>{};
    for (final talk in talks) {
      if (talk.claimedName case final name? when !apart.contains(name)) {
        (byName[(talk.accountId, name)] ??= []).add(talk);
      }
    }
    return [
      for (final MapEntry(key: (account, name), value: some) in byName.entries)
        if (some.length > 1)
          MailGroup(accountId: account, likeness: {name}, talks: some),
    ];
  }

  @override
  Future<Future<void> Function()> keepApart(MailGroup group) async {
    said.add('apart ${group.likeness.join(' ')}');
    final fresh = group.likeness.difference(apart);
    apart.addAll(fresh);
    tell();
    return () async {
      apart.removeAll(fresh);
      tell();
    };
  }

  FakeMailItem _own(
    String text,
    String subject,
    String lane, {
    String? from,
    FakeMailItem? answers,
  }) => FakeMailItem(
    text,
    answers: answers,
    from: from == null ? null : MailContact(from, 'Anna'),
    subject: subject,
    time: now(),
    isOwn: true,
    lane: lane,
    sending: MailSendState.waiting,
  )..sendsAt = now().add(const Duration(seconds: 5));

  @override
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
  }) async {
    if (sendFailure case final failure?) throw MailException(failure);
    for (final file in files) {
      said.add('file ${file.name} ${file.type}');
    }
    said.add(
      'write ${to.join(' ')} "$subject" "$text"'
      '${passedOn.isEmpty ? '' : ' passes on "$passedOn"'}${_copies(cc, bcc)}'
      '${from == _accountOf(accountId).address ? '' : ' from $from'}'
      '${forwards == null ? '' : ' forwards $forwards'}',
    );
    if (forwards != null) _find(forwards).$2.isForwarded = true;
    final mail =
        _own(
            text,
            subject,
            'new ${_next++}',
            from: from ?? _accountOf(accountId).address,
          )
          ..others = [
            for (final one in [...to.skip(1), ...cc]) MailContact(one),
          ]
          ..bcc = [for (final one in bcc) MailContact(one)]
          ..passedOn = passedOn;
    final known = stored
        .where((one) => one.address == to.first && one.accountId == accountId)
        .firstOrNull;
    known?.mails = [mail, ...known.mails];
    final talk =
        known ??
        FakeMailTalk(
          'mail:$accountId:${_next++}',
          to.first,
          accountId: accountId,
          mails: [mail],
        );
    if (known == null) stored.add(talk);
    tell();
    await writing?.call();
    return talk.id;
  }

  (FakeMailTalk, FakeMailItem) _find(String mailId) {
    for (final talk in stored) {
      for (final mail in talk.mails) {
        if (idOf(mail) == mailId) return (talk, mail);
      }
    }
    throw const MailException(MailFailure.gone);
  }

  /// Files cannot be had back from a mail that is taken back.
  bool losesFiles;

  @override
  Future<TakenBackMail> takeBackMail(String accountId, String mailId) async {
    final (talk, mail) = _find(mailId);
    if (mail.sending == MailSendState.onItsWay) {
      throw const MailException(MailFailure.gone);
    }
    talk.mails = [...talk.mails]..remove(mail);
    tell();
    final item = itemOf(talk, mail);
    return TakenBackMail(
      text: mail.text,
      passedOn: mail.passedOn,
      from: item.from!.address,
      to: [for (final one in item.to) one.address],
      cc: [for (final one in item.cc) one.address],
      bcc: [for (final one in item.bcc) one.address],
      files: losesFiles ? const [] : mail.sentFiles,
      lostFiles: [
        if (losesFiles)
          for (final file in mail.sentFiles) file.name,
      ],
    );
  }

  @override
  Future<void> sendAgain(
    String accountId,
    String mailId, {
    bool mayRepeat = false,
  }) async {
    final (_, mail) = _find(mailId);
    said.add('send again${mayRepeat ? ', may repeat' : ''}');
    mail.sending = MailSendState.onItsWay;
    tell();
  }

  @override
  void tidyWhen(bool Function() isQuiet) {}

  @override
  Future<void> refresh() async {
    said.add('refresh');
    await looks?.future;
  }

  /// Holds [refresh] until it is completed.
  Completer<void>? looks;

  @override
  Future<void> close() async {
    isClosed = true;
    await _updates.close();
    await _news.close();
  }
}

String _copies(List<String> cc, List<String> bcc) => [
  if (cc.isNotEmpty) ' cc ${cc.join(' ')}',
  if (bcc.isNotEmpty) ' bcc ${bcc.join(' ')}',
].join();

final class FakeOpenTalk implements OpenMailTalk {
  FakeOpenTalk._(this._desk, this._talk);

  final FakeMailDesk _desk;
  final FakeMailTalk _talk;
  final _changes = StreamController<void>.broadcast(sync: true);
  var isClosed = false;

  void _tell() {
    if (!_changes.isClosed) _changes.add(null);
  }

  @override
  MailTalk? get talk => _desk.talkOf(_talk);

  @override
  List<MailItem> get mails => [
    for (final mail in _talk.mails) _desk.itemOf(_talk, mail),
  ];

  @override
  bool get hasOlder => _talk.older.isNotEmpty || _talk.endless != null;

  @override
  Future<bool> reach(String mailId) async =>
      _talk.mails.any((mail) => _desk.idOf(mail) == mailId);

  @override
  Stream<void> get updates => _changes.stream;

  @override
  Future<void> loadOlder() async {
    _talk
      ..mails = [..._talk.mails, ..._talk.older, ...?_talk.endless?.call()]
      ..older = const [];
    _tell();
  }

  @override
  Future<Uint8List> source(String mailId) async {
    _desk.sourcesRead++;
    if (_desk.sourceFailure case final failure?) throw MailException(failure);
    return _desk._find(mailId).$2.raw;
  }

  @override
  Future<void> checkSender(String mailId) async {
    _desk._find(mailId).$2.mark = SenderMark.none;
    _desk.tell();
  }

  @override
  Future<void> answer(
    String mailId,
    String text, {
    required String to,
    List<String>? others,
    String? from,
    List<String> cc = const [],
    List<String> bcc = const [],
    List<MailFileToSend> files = const [],
  }) async {
    if (_desk.sendFailure case final failure?) throw MailException(failure);
    final answered = _desk._find(mailId).$2;
    final item = _desk.itemOf(_talk, answered);
    if (mailContact(item.answersTo!.address) != mailContact(to) ||
        others != null &&
            '${[for (final one in answered.others) one.address]..sort()}' !=
                '${[...others]..sort()}') {
      throw const MailException(MailFailure.otherRecipient);
    }
    final toAll = others != null;
    for (final file in files) {
      _desk.said.add('file ${file.name} ${file.type}');
    }
    _desk.said.add(
      'answer "${answered.subject}" "$text"${toAll ? ' to all' : ''}${_copies(cc, bcc)}'
      '${from == null || from == item.answersFrom ? '' : ' from $from'}',
    );
    final subject = answered.subject.startsWith('Re: ')
        ? answered.subject
        : 'Re: ${answered.subject}';
    final answer =
        _desk._own(
            text,
            subject,
            answered.lane,
            from: from ?? item.answersFrom,
            answers: answered,
          )
          ..to = [item.answersTo!]
          ..sentFiles = files
          ..others = [
            if (toAll) ...answered.others,
            for (final one in cc) MailContact(one),
          ]
          ..bcc = [for (final one in bcc) MailContact(one)];
    _talk.mails = [answer, ..._talk.mails];
    _desk.tell();
    await _desk.answering?.call();
  }

  @override
  Future<MailItem?> find(String mailId, {String? messageId}) async {
    final all = [
      for (final mail in [..._talk.mails, ..._talk.older, ..._talk.beyond])
        _desk.itemOf(_talk, mail),
    ];
    return all.where((mail) => mail.id == mailId).firstOrNull ??
        all
            .where((mail) => messageId != null && mail.messageId == messageId)
            .firstOrNull;
  }

  @override
  Future<UnsubscribeOffer> unsubscribeWays(String mailId) async {
    _desk.said.add('look');
    if (_desk.lookFailure case final failure?) throw MailException(failure);
    final mail = _desk._find(mailId).$2;
    return switch (mail.doubt) {
      final doubt? => UnsubscribeOffer.doubtful(doubt),
      null => UnsubscribeOffer(mail.ways),
    };
  }

  @override
  Future<MailStep?> unsubscribe(String mailId, UnsubscribeWay way) async {
    _desk.said.add(
      'unsubscribe ${switch (way) {
        UnsubscribeByClick(:final address) => 'at ${address.host}',
        UnsubscribeByMail(:final address) => 'by $address',
        UnsubscribeOnPage(:final page) => 'on ${page.host}',
      }}',
    );
    if (_desk.unsubscribeFailure case final failure?) {
      throw MailException(failure);
    }
    final mail = _desk._find(mailId).$2..ended = _desk.now();
    _desk.tell();
    return way is! UnsubscribeByMail
        ? null
        : _FakeStep(1, _desk.now(), () {
            mail.ended = null;
            _desk
              ..said.add('taken back')
              ..tell();
          });
  }

  @override
  Future<void> markRead({
    String? upTo,
    bool Function(MailContact? from)? whose,
  }) async {
    final from = upTo == null
        ? 0
        : _talk.mails.indexWhere((mail) => _desk.idOf(mail) == upTo);
    for (final mail in _talk.mails.skip(from)) {
      if (whose?.call(_desk.itemOf(_talk, mail).from) ?? true) {
        mail.isUnread = false;
      }
    }
    _desk.tell();
    await _desk.reading?.call();
  }

  @override
  Future<void> markUnread({String? mailId}) async {
    _talk.mails
            .firstWhere(
              (mail) =>
                  mailId == null ? !mail.isOwn : _desk.idOf(mail) == mailId,
            )
            .isUnread =
        true;
    _desk.tell();
  }

  @override
  Future<MailStep> putAway(MailShelf shelf, {String? mailId}) async {
    final before = _talk.mails;
    _talk.mails = [
      for (final mail in before)
        if (mailId != null && _desk.idOf(mail) != mailId) mail,
    ];
    _desk.said.add('${shelf.name} ${before.length - _talk.mails.length}');
    _desk.tell();
    return _FakeStep(before.length - _talk.mails.length, _desk.now(), () {
      _talk.mails = before;
      _desk.tell();
    });
  }

  @override
  Future<void> close() async {
    isClosed = true;
    _desk.opened.remove(this);
    await _changes.close();
  }
}

final class FakeOpenFolder implements OpenMailFolder {
  FakeOpenFolder._(this._desk, this._folder);

  final FakeMailDesk _desk;
  final FakeMailFolder _folder;
  final _changes = StreamController<void>.broadcast(sync: true);
  var isClosed = false;

  void _tell() {
    if (!_changes.isClosed) _changes.add(null);
  }

  FakeMailItem _mail(String id) => _folder.mails.firstWhere(
    (mail) => _desk.idOf(mail) == id,
    orElse: () => throw const MailException(MailFailure.gone),
  );

  @override
  MailFolderInfo? get folder => _folder.info;

  SearchQuery? _query;

  @override
  List<MailItem> get mails => [
    for (final mail in _folder.mails)
      if (_query == null || _foundIn(mail) != null) _desk.itemIn(_folder, mail),
  ];

  MailFound? _foundIn(FakeMailItem mail) => switch (_query) {
    null => null,
    final query => FakeMailSearch.foundIn(
      query,
      _desk.itemIn(_folder, mail),
      mail.text,
    ),
  };

  @override
  Future<void> find(SearchQuery? query) async {
    _query = query == null || query.isTooShort ? null : query;
    _tell();
  }

  @override
  MailFound? foundIn(String mailId) => _foundIn(_mail(mailId));

  @override
  bool get hasOlder => _folder.older.isNotEmpty;

  @override
  bool isReading = false;

  @override
  MailFailure? problem;

  @override
  Stream<void> get updates => _changes.stream;

  @override
  Future<void> read() async {
    isReading = true;
    problem = null;
    await _desk.reads?.future;
    isReading = false;
    problem = _desk.readFailure;
    _tell();
  }

  @override
  Future<void> loadOlder() async {
    _folder
      ..mails = [..._folder.mails, ..._folder.older]
      ..older = const [];
    _tell();
  }

  @override
  Future<Uint8List> source(String mailId) async {
    if (_desk.sourceFailure case final failure?) throw MailException(failure);
    return _mail(mailId).raw;
  }

  @override
  Future<void> checkSender(String mailId) async => _desk.said.add('check');

  @override
  Future<void> mark(String mailId, {required bool isRead}) async {
    _mail(mailId).isUnread = !isRead;
    _desk
      ..said.add(isRead ? 'read' : 'unread')
      ..tell();
  }

  @override
  List<MailShelf> shelvesFor(String mailId) => switch (_folder.kind) {
    MailFolderKind.spam => const [MailShelf.back, MailShelf.trash],
    MailFolderKind.trash => const [MailShelf.back],
    MailFolderKind.sent || MailFolderKind.drafts => const [MailShelf.trash],
    _ => const [MailShelf.back, MailShelf.spam, MailShelf.trash],
  };

  @override
  Future<MailStep> move(String mailId, MailShelf shelf) async {
    if (_desk.moveFailure case final failure?) throw MailException(failure);
    final before = _folder.mails, mail = _mail(mailId);
    _folder.mails = [...before]..remove(mail);
    _desk
      ..said.add('${shelf.name} "${mail.subject}"')
      ..tell();
    return _FakeStep(1, _desk.now(), () {
      _folder.mails = before;
      _desk
        ..said.add('taken back')
        ..tell();
    });
  }

  @override
  Future<void> close() async {
    isClosed = true;
    _desk.openedFolders.remove(this);
    await _changes.close();
  }
}

final class _FakeStep implements MailStep {
  _FakeStep(this.count, this.until, this._back);

  final void Function() _back;

  @override
  final int count;

  @override
  final DateTime until;

  @override
  Future<void> takeBack() async => _back();
}
