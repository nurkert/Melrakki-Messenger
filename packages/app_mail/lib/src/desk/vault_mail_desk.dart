// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_mail_native/app_mail_native.dart' show askForServers;
import 'package:meta/meta.dart';

import '../content/mail_content.dart';
import '../content/mail_head.dart' show MailPerson;
import '../content/mail_reader.dart';
import '../content/stored_content.dart';
import '../search/vault_mail_search.dart';
import '../search/word_feed.dart' show WordTimes;
import '../sender/key_records.dart';
import '../sender/sender_check.dart';
import '../sender/server_proposals.dart';
import '../sending/formatted.dart';
import '../sending/mail_writer.dart';
import '../sending/recipients.dart';
import '../server/wire.dart';
import '../setup/known_providers.dart';
import '../setup/published_settings.dart';
import '../setup/server_names.dart';
import '../setup/server_search.dart';
import '../store/known_servers.dart';
import '../store/mail_box.dart';
import '../store/mail_entries.dart';
import '../store/mail_limits.dart';
import '../store/mail_news.dart';
import '../store/mail_passwords.dart';
import '../store/mail_ports.dart';
import '../store/mail_store.dart';
import '../store/mail_values.dart';
import '../sync/account_line.dart';
import '../sync/mail_lines.dart';
import '../talks/conversation_values.dart';
import '../talks/filing_rules.dart' show Identities;
import '../talks/kept_talks.dart';
import '../talks/together.dart' show HandsBefore;
import '../unsubscribe/one_click.dart';
import '../web/logo_finder.dart';
import 'failures.dart';
import 'in_turn.dart';
import 'logo_keeper.dart';
import 'open_folder.dart';
import 'open_talk.dart';
import 'talk_items.dart';
import 'vault_order_desk.dart';

/// An account that is open.
final class HeldAccount {
  HeldAccount(this.account, this.box, this.line, this.check, this._store)
    : items = TalkItems(account.id, box);

  MailAccount account;
  final MailBox box;
  final AccountLine line;
  final SenderCheck check;
  final MailStore _store;
  final TalkItems items;

  /// The mails that came into the inbox since the desk was opened and are still
  /// news, each with the conversation in which it was last.
  final arrived = <int, String?>{};

  /// Those of them that nobody was told of yet.
  final fresh = <Arrival, Set<int>>{};

  /// Mails in spam whose sender was looked at since the desk was opened.
  final lookedInSpam = <int>{};

  /// The server that the user can be asked to trust, as it was found last.
  ServerProposal? proposal;
  DateTime? _soughtAt;
  static const _seeksEvery = Duration(hours: 1);

  /// Looks for [proposal] in the mails that are here, at most once in an hour.
  /// With few mails each new one can make the difference. Returns whether it is
  /// another one now.
  Future<bool> seekChecker(DateTime now, {bool isNew = false}) async {
    if (isNew) _soughtAt = null;
    if (_soughtAt case final at?
        when now.difference(at) < _seeksEvery && !now.isBefore(at)) {
      return false;
    }
    final found = await check.proposal();
    final heads = await box.checks.newestHeads(limit: fewestMails);
    final hasEnough = heads.length == fewestMails;
    _soughtAt = hasEnough ? now : null;
    final isOther = found?.server != proposal?.server;
    proposal = found;
    return isOther;
  }

  void forgetProposal() {
    proposal = null;
    _soughtAt = null;
  }

  /// What the user can be told and asked about it, see [OwnMailAccount.checker].
  MailChecker? checkerAt(DateTime now) {
    final host = account.incoming.host;
    if (account.trustedServers.firstOrNull case final server?) {
      return MailChecker(
        server.name,
        isOfProvider: isOfProvider(server.name, host),
        isTrusted: true,
      );
    }
    final found = proposal;
    if (found == null) return null;
    final name = found.server.name;
    final until = account.answeredServers[name];
    return MailChecker(
      name,
      isOfProvider: found.isOfProvider,
      asks: until == null
          ? !account.answeredServers.containsKey(name)
          : !now.isBefore(until),
    );
  }

  /// Of the identity from which everything is written here.
  String get signature => _identity?.signature ?? '';
  MailIdentity? _identity;

  /// The others, which the user has added.
  List<MailIdentity> aliases = const [];

  Future<void> readIdentities() async {
    final all = await box.identities();
    _identity = all.where((one) => one.isDefault).firstOrNull;
    aliases = [
      for (final one in all)
        if (!one.isDefault) one,
    ];
    items.addresses = [account.address, for (final one in aliases) one.address];
  }

  /// Who writes from [address], and what stands below it. Without one it is the
  /// account itself. Fails with [MailFailure.gone] if it has no such address.
  ({MailContact contact, String signature}) writer(String? address) {
    final wanted = Identities().of(address ?? account.address);
    if (wanted == Identities().of(account.address)) {
      return (
        contact: MailContact(account.address, account.name),
        signature: signature,
      );
    }
    for (final one in aliases) {
      if (Identities().of(one.address) == wanted) {
        return (
          contact: MailContact(one.address, one.name),
          signature: one.signature,
        );
      }
    }
    throw const MailException(MailFailure.gone);
  }

  /// Empty also if [address] is not one of the account any more.
  String signatureOf(String? address) {
    try {
      return writer(address).signature;
    } on MailException {
      return '';
    }
  }

  /// Adds [alias], or changes the one with its ID.
  Future<void> saveAlias(OwnMailAddress alias) async {
    final wanted = Identities().of(alias.address);
    final isThere =
        wanted == Identities().of(account.address) ||
        aliases.any(
          (one) => one.id != alias.id && Identities().of(one.address) == wanted,
        );
    if (isThere) throw const MailException(MailFailure.alreadyAdded);
    if (alias.id.isNotEmpty && aliases.every((one) => one.id != alias.id)) {
      throw const MailException(MailFailure.gone);
    }
    // The first one that is stored stands for the account.
    if (_identity == null) await sign('');
    await box.saveIdentity(
      MailIdentity(
        id: alias.id,
        address: alias.address,
        name: alias.name,
        answersTo: aliases
            .where((one) => one.id == alias.id)
            .firstOrNull
            ?.answersTo,
        signature: alias.signature,
      ),
    );
    await readIdentities();
  }

  Future<void> removeAlias(String id) async {
    // Never the one of the account.
    if (aliases.every((one) => one.id != id)) {
      throw const MailException(MailFailure.gone);
    }
    await box.removeIdentity(id);
    await readIdentities();
  }

  Future<void> sign(String signature) async {
    final known = _identity;
    await box.saveIdentity(
      MailIdentity(
        id: known?.id ?? '',
        address: known?.address ?? account.address,
        name: known?.name ?? account.name,
        answersTo: known?.answersTo,
        signature: signature,
        isDefault: true,
      ),
    );
    await readIdentities();
  }

  /// The mailbox from which [account] reads, by its server and the name of the
  /// user there. The port says nothing, and neither does the server for sending.
  String get mailbox => mailboxOf(account);
  static String mailboxOf(MailAccount account) =>
      '${account.incoming.host.toLowerCase()} ${account.userName}';

  Future<void> _saving = Future.value();

  /// Changes the account as it is then: several changes can come at once.
  Future<void> save(MailAccount Function(MailAccount now) change) {
    final saved = _saving.then((_) async {
      final next = change(account);
      Future<void> store() async {
        await _store.saveAccount(next);
        account = next;
      }

      if (mailboxOf(next) == mailbox) return store();
      // The file of the account names its mailbox. If the app ends between the
      // two, they differ when it opens again, and the rest is done then.
      await line.between(() async {
        await store();
        await box.belongTo(mailbox);
        lookedInSpam.clear();
      });
    });
    _saving = saved.onError((_, _) {});
    return saved;
  }

  /// Lets go of what was found out when other servers were trusted, see
  /// [MailAccount.hasOldVerdicts], and has the mails looked at again.
  late final forgetOld = InTurn(_forgetOld);

  Future<void> _forgetOld() async {
    if (!account.hasOldVerdicts) return;
    final trusted = account.trustedServers;
    try {
      await box.checks.forgetVerdicts();
      lookedInSpam.clear();
      await box.checks.wakeResting();
      await save(
        (now) => SenderCheck.trustsSame(now.trustedServers, trusted)
            ? now.withoutOldVerdicts()
            : now,
      );
    } on AccountException {
      // The vault closes, or the account goes. Otherwise it is done when the
      // account opens again.
      return;
    }
    line.checkAgain();
  }

  /// Has the sender of a mail looked at, and loads all of it if that is needed.
  Future<void> look(int mailId, CheckOccasion occasion) async {
    try {
      final (:end, verdict: _) = await check.check(mailId, occasion);
      if (end != CheckEnd.needsWhole) return;
      await line.source(mailId);
      await check.check(mailId, occasion);
    } on Exception {
      // Nobody knows who sent it, as before.
      if (occasion == CheckOccasion.request) rethrow;
    }
  }
}

/// A new place that is being written, or none. Two of the same are two.
final class _Placing {
  _Placing(this.kept);

  final Kept? kept;
}

/// The mail accounts of an open vault, in step with their servers.
final class VaultMailDesk implements MailDesk {
  VaultMailDesk._(
    this._store,
    this._passwords,
    this._keys,
    this._lines,
    this._times,
    this._fetch,
    this._records,
    this._searchTimes,
    this._wordTimes,
    this.undo,
    this._now,
    this._oldest,
    this.oneClick,
    LogoSource? logos,
  ) {
    if (logos == null) return;
    _logos = LogoKeeper(
      logos,
      isOnline: (account) =>
          _held[account.id]?.line.state == MailAccountState.online,
      accounts: () => _held.values.map(_logosOf),
      now: _now,
      tell: _readSoon,
    );
  }

  /// Opens the accounts in [databases] and begins to look for new mail. Nothing
  /// waits for the network. On a workplace device [oldest] is the first day of
  /// which mails may be kept, see [MailStore.open]. Without [logos] there are
  /// no logos.
  ///
  /// The other parameters are there for tests.
  static Future<VaultMailDesk> open({
    required MailDatabases databases,
    required DeviceProfile profile,
    DateTime? oldest,
    LogoSource? logos,
    KeyRecords? keys,
    MailLines lines = const MailLines(),
    SyncTimes times = const SyncTimes(),
    FetchSettings fetch = fetchSettings,
    AskForServers records = askForServers,
    SearchTimes searchTimes = const SearchTimes(),
    WordTimes wordTimes = const WordTimes(),
    Duration undo = const Duration(seconds: 6),
    DateTime Function() now = DateTime.now,
    Future<OneClickEnd> Function(Uri address)? oneClick,
  }) => asMailFailure(() async {
    final passwords = await MailPasswords.open(databases);
    final store = await MailStore.open(
      databases: databases,
      secrets: passwords,
      profile: profile,
      oldest: oldest,
      now: now,
    );
    final desk = VaultMailDesk._(
      store,
      passwords,
      keys ?? KeyRecords(),
      lines,
      times,
      fetch,
      records,
      searchTimes,
      wordTimes,
      undo,
      now,
      oldest,
      oneClick ?? OneClick().send,
      logos,
    );
    for (final account in await store.accounts()) {
      await desk._hold(account);
    }
    desk._listening = store.changes.listen(desk._hear);
    await desk._read();
    for (final held in desk._held.values) {
      held.line.start();
    }
    return desk;
  });

  final MailStore _store;
  final MailPasswords _passwords;
  final KeyRecords _keys;
  final MailLines _lines;
  final SyncTimes _times;
  final FetchSettings _fetch;
  final AskForServers _records;
  final SearchTimes _searchTimes;
  final WordTimes _wordTimes;

  /// How long a change or a mail waits, so that it can be taken back.
  final Duration undo;
  final DateTime Function() _now;
  final DateTime? _oldest;

  /// Leaves a list with one request, after a press.
  final Future<OneClickEnd> Function(Uri address) oneClick;
  late final StreamSubscription<MailChange> _listening;

  final _held = <String, HeldAccount>{};

  @visibleForTesting
  Iterable<HeldAccount> get held => _held.values;

  /// Accounts whose files cannot be opened. They can only be removed.
  final _broken = <MailAccount>[];
  final _open = <OpenTalk>{};
  final _openFolders = <OpenFolder>{};
  final _updates = StreamController<void>.broadcast();
  final _news = StreamController<MailNews>.broadcast();
  LogoKeeper? _logos;
  var _isClosed = false;
  Timer? _soon;
  final _sinceRead = Stopwatch();
  Set<String> _domains = const {};

  static const _bundle = Duration(milliseconds: 120);

  /// As long as change follows change, such as while the texts of many mails are
  /// loaded.
  static const _busyBundle = Duration(milliseconds: 700);
  static const _page = 50;
  var _shown = _page;

  @override
  List<MailTalk> talks = const [];

  @override
  bool hasMoreTalks = false;

  @override
  Stream<void> get updates => _updates.stream;

  @override
  Stream<MailNews> get news => _news.stream;

  @override
  Iterable<String> get knownDomains => _domains;

  @override
  List<OwnMailAccount> get accounts => [
    for (final held in _held.values)
      OwnMailAccount(
        id: held.account.id,
        address: held.account.address,
        name: held.account.name,
        state: held.line.state,
        problem: held.line.problem,
        isFirstSync: held.line.isFirstSync,
        settings: _settingsOf(held.account),
        signature: held.signature,
        aliases: [
          for (final one in held.aliases)
            OwnMailAddress(
              id: one.id,
              address: one.address,
              name: one.name,
              signature: one.signature,
            ),
        ],
        asksForKeys: held.account.checksSenders,
        checker: held.checkerAt(_now()),
      ),
    for (final account in _broken)
      OwnMailAccount(
        id: account.id,
        address: account.address,
        name: account.name,
        state: MailAccountState.stopped,
        problem: MailFailure.unexpected,
      ),
  ];

  Future<HeldAccount?> _hold(MailAccount account) async {
    final MailBox box;
    try {
      box = await _store.box(account.id);
    } on AccountException {
      _broken.add(account);
      return null;
    }
    late final HeldAccount held;
    Future<MailAccount> now() async => held.account;
    final check = SenderCheck(box, now, keys: _keys, now: _now);
    held = HeldAccount(
      account,
      box,
      AccountLine(
        accountId: account.id,
        box: box,
        account: now,
        passwords: _passwords,
        check: check,
        lines: _lines,
        tell: _tell,
        arrived: (arrival, mails) {
          held.fresh.update(
            arrival,
            (waiting) => waiting..addAll(mails),
            ifAbsent: () => {...mails},
          );
          unawaited(_tellNews());
        },
        beforeChecks: () async {
          if (await held.seekChecker(_now())) _tell();
        },
        times: _times,
        now: _now,
        oldest: _oldest,
      ),
      check,
      _store,
    );
    try {
      await box.belongTo(held.mailbox);
    } on AccountException {
      _broken.add(account);
      return null;
    }
    await held.readIdentities();
    search.begin(held, () => _store.openIndex(account.id));
    unawaited(held.forgetOld());
    return _held[account.id] = held;
  }

  @override
  late final VaultOrderDesk orders = VaultOrderDesk(
    () => {for (final held in _held.values) held.account.id: held.box},
    isClosed: () => _isClosed,
  );

  @override
  late final VaultMailSearch search = VaultMailSearch(
    _held,
    isClosed: () => _isClosed,
    talks: () => talks,
    world: (
      now: _now,
      isQuiet: () => !_isClosed && (_isQuiet?.call() ?? false),
      freeSpace: _store.freeSpace,
    ),
    times: _wordTimes,
  );

  bool Function()? _isQuiet;

  @override
  void tidyWhen(bool Function() isQuiet) => _isQuiet = isQuiet;

  void _tell() {
    // An account can have its connection back.
    _logos?.go();
    if (!_updates.isClosed) _updates.add(null);
  }

  void _hear(MailChange change) {
    search.hear(change);
    orders.hear(change);
    for (final talk in _open) {
      talk.hear(change);
    }
    for (final folder in _openFolders) {
      folder.hear(change);
    }
    if (change.hasNewFolders ||
        change.conversations.isNotEmpty ||
        change.mails.isNotEmpty ||
        change.entries.isNotEmpty ||
        change.hasNewSettings) {
      _readSoon();
    }
    if (_held[change.accountId]?.arrived.isNotEmpty ?? false) {
      unawaited(_tellNews());
    }
  }

  /// So many are followed for each account. Of more at once nobody hears one by
  /// one anyway.
  static const _mostNews = 200;

  Future<void> _tellNews() async {
    try {
      await _readNews();
    } on AccountException {
      // The vault closes, or the account goes.
    }
  }

  late final _readNews = InTurn(_readNewsOnce);

  Future<void> _readNewsOnce() async {
    for (final held in [..._held.values]) {
      final fresh = {...held.fresh};
      held.fresh.clear();
      if (held.arrived.isEmpty && fresh.isEmpty) continue;
      final before = {...held.arrived.values.nonNulls};
      for (final mail in fresh.values.expand((mails) => mails)) {
        held.arrived.putIfAbsent(mail, () => null);
      }
      while (held.arrived.length > _mostNews) {
        held.arrived.remove(held.arrived.keys.first);
      }
      final inbox = (await held.box.folders())
          .where((folder) => folder.role == FolderRole.inbox)
          .firstOrNull;
      final unread = <String, List<FiledMail>>{};
      for (final id in [...held.arrived.keys]) {
        final filed = await held.box.conversations.mail(id);
        final isNews =
            filed != null &&
            !filed.isOwn &&
            !filed.flags.has(MailFlag.seen) &&
            filed.mail.senderMark != SenderMark.isFalse &&
            (await held.box.placesOf(
              id,
            )).any((place) => place.folderId == inbox?.id && !place.isLeaving);
        if (!isNews) {
          held.arrived.remove(id);
          continue;
        }
        final talk = TalkItems.talkId(held.account.id, filed.conversationId);
        held.arrived[id] = talk;
        (unread[talk] ??= []).add(filed);
      }
      final talks = <String, List<MailItem>>{
        for (final talk in before) talk: const [],
        for (final MapEntry(:key, :value) in unread.entries)
          key: await held.items.items(
            value..sort((a, b) => b.mail.received.compareTo(a.mail.received)),
          ),
      };
      if (_news.isClosed || talks.isEmpty) continue;
      for (final arrival in fresh.isEmpty ? [Arrival.live] : fresh.keys) {
        _news.add(
          MailNews(arrival, [
            for (final MapEntry(key: talk, value: mails) in talks.entries)
              MailTalkNews(
                talk,
                unread: mails,
                arrived: {for (final id in fresh[arrival] ?? const {}) '$id'},
              ),
          ]),
        );
      }
    }
  }

  /// After something that the user has done: nobody waits for that.
  Future<void> readNow() => _isClosed ? Future.value() : _readAndTell();

  /// Many mails come at once, and the list is read once for all of them.
  void _readSoon() {
    if (_isClosed) return;
    final isBusy =
        _sinceRead.isRunning && _sinceRead.elapsed < const Duration(seconds: 1);
    _soon ??= Timer(isBusy ? _busyBundle : _bundle, () {
      _soon = null;
      unawaited(_readAndTell());
    });
  }

  Future<void> _readAndTell() async {
    try {
      await _read();
    } on AccountException {
      // The vault closes.
      return;
    }
    _sinceRead
      ..reset()
      ..start();
    _tell();
  }

  late final _read = InTurn(_readOnce);

  Future<void> _readOnce() async {
    final all = <MailTalk>[];
    final older = <MailTalk>[];
    final kept = <String, Kept>{};
    final domains = <String>{};
    var hasMore = false;
    for (final held in [..._held.values]) {
      final sends = await held.items.sends();
      ({int time, int id})? after;
      for (var left = _shown; left > 0;) {
        final page = await held.box.conversations.page(
          after: after,
          limit: left.clamp(1, 200),
        );
        for (final one in page.conversations) {
          if (await held.items.talk(one, sends: sends) case final talk?) {
            all.add(talk);
          }
        }
        left -= page.conversations.length;
        after = page.next;
        if (after == null) break;
      }
      if (after != null) hasMore = true;
      final here = {for (final talk in all) talk.id};
      for (final MapEntry(key: number, :value)
          in (await held.box.kept.all()).entries) {
        final id = TalkItems.talkId(held.account.id, number);
        kept[id] = value;
        if (here.contains(id)) continue;
        if (await held.box.conversations.conversation(number) case final one?) {
          if (await held.items.talk(one, sends: sends) case final talk?) {
            older.add(talk);
          }
        }
      }
      domains.addAll(await held.box.checks.knownDomains());
    }
    all.sort((a, b) => b.newest.time.compareTo(a.newest.time));
    // What lies behind the last one of an account that has more is not known.
    hasMoreTalks = hasMore || all.length > _shown;
    _kept = kept;
    _show([
      ...all.take(_shown),
      // What is kept at a place stands there, however old it is.
      ...all.skip(_shown).where((talk) => kept.containsKey(talk.id)),
      ...older,
    ]);
    _domains = Set.unmodifiable(domains);
  }

  /// Where the conversations are kept, as it was read last.
  var _kept = const <String, Kept>{};

  /// What is being written. It holds at once, whatever is read meanwhile.
  final _placing = <String, _Placing>{};

  void _show(Iterable<MailTalk> all) {
    Kept? keptOf(String id) => switch (_placing[id]) {
      final next? => next.kept,
      null => _kept[id],
    };
    final placed = [
      for (final talk in all)
        // It can go while the list is read.
        if (_held.containsKey(talk.accountId))
          talk.keptAt(keptOf(talk.id)?.place, keptOf(talk.id)?.number),
    ]..sort((a, b) => b.newest.time.compareTo(a.newest.time));
    talks = List.unmodifiable(placed);
  }

  Future<void> _place(
    Map<String, Kept?> places,
    Future<void> Function(MailBox box, Map<int, Kept?> places) write,
  ) => _guard(() async {
    final byAccount = <HeldAccount, Map<int, Kept?>>{};
    for (final MapEntry(:key, :value) in places.entries) {
      final (accountId, number) =
          TalkItems.partsOf(key) ??
          (throw const MailException(MailFailure.gone));
      (byAccount[_account(accountId)] ??= {})[number] = value;
    }
    final placing = {
      for (final MapEntry(:key, :value) in places.entries)
        key: _placing[key] = _Placing(value),
    };
    _show(talks);
    _tell();
    try {
      for (final MapEntry(key: held, value: some) in byAccount.entries) {
        await write(held.box, some);
      }
      await _read();
    } finally {
      // Unless it was moved again meanwhile.
      _placing.removeWhere((id, one) => placing[id] == one);
      _show(talks);
      _tell();
    }
  });

  @override
  Future<void> keep(KeptPlace place, Map<String, int> numbers) => _place(
    numbers.map((id, number) => MapEntry(id, (place: place, number: number))),
    (box, places) => box.kept.keep(place, {
      for (final MapEntry(key: id, value: kept) in places.entries)
        id: ?kept?.number,
    }),
  );

  @override
  Future<void> letGo(String talkId) =>
      _place({talkId: null}, (box, places) async {
        for (final id in places.keys) {
          await box.kept.letGo(id);
        }
      });

  @override
  Future<void> loadMoreTalks() => _guard(() async {
    if (!hasMoreTalks) return;
    _shown += _page;
    await _read();
    _tell();
  });

  Future<T> _guard<T>(Future<T> Function() work) => asMailFailure(() {
    if (_isClosed) throw const MailException(MailFailure.closed);
    return work();
  }, isClosed: () => _isClosed);

  HeldAccount _account(String id) =>
      _held[id] ?? (throw const MailException(MailFailure.gone));

  /// What is stored of an account, for tests without a server.
  @visibleForTesting
  MailBox boxOf(String accountId) => _account(accountId).box;

  // Accounts

  static String _domainOf(String address) =>
      address.substring(address.lastIndexOf('@') + 1);

  static String _onWire(String address) =>
      addressOnWire(address) ??
      (throw const MailException(MailFailure.invalidAddress));

  void _refuseTwice(String address) {
    final isThere = [
      for (final held in _held.values) held.account.address,
      for (final account in _broken) account.address,
    ].any((one) => one.toLowerCase() == address.toLowerCase());
    if (isThere) throw const MailException(MailFailure.alreadyAdded);
  }

  @override
  Future<MailProviderHint> hintFor(String address) => _guard(() async {
    final wire = _onWire(address);
    final domain = _domainOf(wire);
    final provider =
        KnownProvider.of(domain) ??
        switch (await _store.servers.of(domain)) {
          null => null,
          final known => KnownProvider.ofServer(known.incoming.host),
        };
    final near = KnownProvider.nearlyNamed(domain);
    return MailProviderHint(
      needsAppPassword: provider?.needsAppPassword ?? false,
      takesPassword: provider?.takesPassword ?? true,
      help: provider?.helpPage,
      didYouMean: near == null
          ? null
          : '${wire.substring(0, wire.lastIndexOf('@'))}@$near',
    );
  });

  /// Which servers a domain has named on its website since the desk was opened.
  final _named = <String, Set<String>>{};
  final _searches = <Ending>{};

  @override
  Future<MailServersFound> findServers(
    String address, {
    String? incoming,
    String? outgoing,
  }) => _guard(() async {
    final wire = _onWire(address);
    final domain = _domainOf(wire);
    final isTyped = incoming != null || outgoing != null;
    if (!isTyped) _refuseTwice(wire);
    final known = await _store.servers.of(domain);
    final listed = KnownProvider.of(domain);
    if (listed case final provider? when !isTyped && known == null) {
      if (!provider.takesPassword) {
        throw const MailException(MailFailure.passwordNotTaken);
      }
      final settings = provider.settingsFor(wire);
      MailServerFinding at(MailServer server) =>
          MailServerFinding(host: server.host, server: server);
      return MailServersFound(
        incoming: at(settings.incoming),
        outgoing: at(settings.outgoing),
        source: MailSettingsSource.builtIn,
        userName: settings.userName,
        needsAppPassword: provider.needsAppPassword,
        help: provider.helpPage,
      );
    }
    // Whoever closes the vault ends only what has begun.
    if (_isClosed) throw const MailException(MailFailure.closed);
    final ending = Ending();
    _searches.add(ending);
    final SearchEnd end;
    try {
      end = await ServerSearch(
        domain,
        tryServer: _lines.takesPasswords,
        fetch: _fetch,
        records: _records,
        known: known,
        listed: listed,
        isMailReachable: _held.values.any(
          (held) => held.line.state == MailAccountState.online,
        ),
        times: _searchTimes,
        ending: ending,
      ).run(incoming: incoming, outgoing: outgoing);
    } finally {
      _searches.remove(ending);
    }
    if (_isClosed) throw const MailException(MailFailure.closed);
    (_named[domain] ??= {}).addAll(end.named);
    final found = end.found;
    return MailServersFound(
      incoming: found.incoming,
      outgoing: found.outgoing,
      source: found.source,
      userName: switch (found.userName) {
        null => null,
        final text => filledIn(text, wire),
      },
      strangers: found.strangers,
      needsAppPassword: found.needsAppPassword,
      help: found.help,
      failure: found.failure,
    );
  });

  /// Whether a password for [domain] may go to [host] without a question: to the
  /// owner of the domain, to whom the domain has named itself, to a provider of
  /// the list, and to where it has gone before. Everywhere else only if the user
  /// has seen the name.
  Future<void> _mayHavePassword(
    String domain,
    MailSettings settings,
    Set<String> confirmed,
  ) async {
    final known = await _store.servers.of(domain);
    for (final host in {settings.incoming.host, settings.outgoing.host}) {
      final isFree =
          isSameOwner(host, domain) ||
          KnownProvider.hasServer(host) ||
          (_named[domain]?.contains(host) ?? false) ||
          known?.incoming.host == host ||
          known?.outgoing.host == host ||
          confirmed.any((one) => one == host || isSameOwner(one, host));
      if (!isFree) throw MailException(MailFailure.refused, 'server-new', host);
    }
  }

  /// Signs in to both servers, so that nothing wrong is ever stored. Tells the
  /// names that they took.
  ///
  /// Where nobody knows the name there are two: the address, and the part before
  /// the `@`. Never more in one go, because servers close an account after a few
  /// wrong ones, and the second only after a plain no to the first.
  Future<({String incoming, String outgoing})> _signIn(
    String address,
    MailSettings settings,
    String password,
  ) async {
    if (password.isEmpty) {
      throw const MailException(MailFailure.wrongPassword);
    }
    final known = await _store.servers.of(_domainOf(address));
    final provider = KnownProvider.ofServer(settings.incoming.host);
    Iterable<String> both(String? first) => {
      ?first,
      for (final form in UserNameForm.values) form.of(address),
    }.take(2);
    final Iterable<String> names, sendNames;
    final given = settings.userName;
    if (given != null) {
      names = [given];
    } else if (provider != null) {
      names = [address];
    } else {
      names = both(
        known?.incoming == settings.incoming
            ? known?.incomingUser?.of(address)
            : null,
      );
    }
    final incoming = await _firstTaken(
      names,
      (name, ending) async => await _lines.imap(
        settings.incoming,
        userName: name,
        password: password,
        ending: ending,
      ),
      settings.incoming.host,
      (fault) => switch (fault.problem) {
        MailProblem.signInRefused when provider?.needsAppPassword ?? false =>
          MailFailure.appPasswordNeeded,
        MailProblem.signInRefused when provider?.startsSwitchedOff ?? false =>
          MailFailure.passwordOrImapOff,
        _ => failureOf(fault),
      },
    );
    if (settings.outgoingUserName case final own?) {
      sendNames = [own];
    } else if (provider != null) {
      sendNames = [incoming];
    } else {
      sendNames = both(
        known?.outgoing == settings.outgoing
            ? known?.outgoingUser?.of(address) ?? incoming
            : incoming,
      );
    }
    final outgoing = await _firstTaken(
      sendNames,
      (name, ending) async => await _lines.smtp(
        settings.outgoing,
        userName: name,
        password: password,
        ending: ending,
      ),
      settings.outgoing.host,
      (fault) => fault.problem == MailProblem.signInRefused
          ? MailFailure.sendingRefused
          : failureOf(fault),
    );
    return (incoming: incoming, outgoing: outgoing);
  }

  Future<String> _firstTaken(
    Iterable<String> names,
    Future<void> Function(String name, Ending ending) open,
    String host,
    MailFailure Function(MailFault fault) told,
  ) async {
    for (final (i, name) in names.indexed) {
      if (_isClosed) throw const MailException(MailFailure.closed);
      final ending = Ending();
      _searches.add(ending);
      try {
        await open(name, ending);
        return name;
      } on MailFault catch (fault) {
        if (_isClosed) throw const MailException(MailFailure.closed);
        if (fault.problem == MailProblem.signInRefused &&
            i + 1 < names.length) {
          continue;
        }
        // Without any connection no name can be found either.
        if (fault.problem == MailProblem.notFound && !await _hasNetwork()) {
          throw const MailException(MailFailure.noConnection);
        }
        throw MailException(told(fault), 'server-${fault.problem.name}', host);
      } finally {
        _searches.remove(ending);
        ending.ask();
      }
    }
    throw const MailException(MailFailure.unexpected);
  }

  static Future<bool> _hasNetwork() async {
    try {
      return (await NetworkInterface.list()).isNotEmpty;
    } on Exception {
      return true;
    }
  }

  /// For the next account there. What the list has needs no memory.
  Future<void> _remember(
    String address,
    MailSettings settings,
    ({String incoming, String outgoing}) names,
  ) async {
    final domain = _domainOf(address);
    final listed = KnownProvider.of(domain)?.settingsFor(address);
    if (listed?.incoming == settings.incoming &&
        listed?.outgoing == settings.outgoing) {
      return;
    }
    await _store.servers.keep(domain, (
      incoming: settings.incoming,
      outgoing: settings.outgoing,
      incomingUser: UserNameForm.from(names.incoming, address),
      outgoingUser: UserNameForm.from(names.outgoing, address),
    ));
  }

  static SentCopy _copyAt(MailServer incoming) =>
      KnownProvider.ofServer(incoming.host)?.keepsCopy ?? false
      ? SentCopy.server
      : SentCopy.app;

  @override
  Future<OwnMailAccount> addAccount({
    required String address,
    required String password,
    required MailSettings settings,
    Set<String> confirmed = const {},
    String name = '',
  }) => _guard(() async {
    final wire = _onWire(address);
    _refuseTwice(wire);
    await _mayHavePassword(_domainOf(wire), settings, confirmed);
    final names = await _signIn(wire, settings, password);
    // Two presses can have begun.
    _refuseTwice(wire);
    if (_isClosed) throw const MailException(MailFailure.closed);
    final account = await _store.addAccount(
      MailAccount(
        address: wire,
        name: name,
        userName: names.incoming,
        outgoingUserName: names.outgoing == names.incoming
            ? null
            : names.outgoing,
        incoming: settings.incoming,
        outgoing: settings.outgoing,
        sentCopy: _copyAt(settings.incoming),
      ),
    );
    try {
      await _passwords.keep(account.id, password);
    } on Object {
      await _store.removeAccount(account.id);
      rethrow;
    }
    final held = await _hold(account);
    if (held == null) throw const MailException(MailFailure.unexpected);
    await _remember(wire, settings, names);
    held.line.start();
    await _showOwnAddresses();
    return accounts.firstWhere((one) => one.id == account.id);
  });

  static MailSettings _settingsOf(MailAccount account) => MailSettings(
    incoming: account.incoming,
    outgoing: account.outgoing,
    userName: account.userName,
    outgoingUserName: account.outgoingUserName,
  );

  @override
  Future<void> renewPassword(String accountId, String password) =>
      _guard(() async {
        final held = _account(accountId);
        final account = held.account;
        await _signIn(
          account.address,
          MailSettings(
            incoming: account.incoming,
            outgoing: account.outgoing,
            userName: account.userName,
            outgoingUserName: account.outgoingUserName ?? account.userName,
          ),
          password,
        );
        await _passwords.keep(accountId, password);
        held.line.signInAgain();
      });

  @override
  Future<void> changeServers(
    String accountId,
    MailSettings settings, {
    Set<String> confirmed = const {},
  }) => _guard(() async {
    final held = _account(accountId);
    final before = held.account;
    await _mayHavePassword(_domainOf(before.address), settings, confirmed);
    final password = await _passwords.of(accountId);
    if (password == null) throw const MailException(MailFailure.wrongPassword);
    final names = await _signIn(before.address, settings, password);
    // It can have gone, or have another name, meanwhile.
    final after = _account(accountId);
    await after.save(
      (now) => now.movedTo(
        incoming: settings.incoming,
        outgoing: settings.outgoing,
        userName: names.incoming,
        outgoingUserName: names.outgoing == names.incoming
            ? null
            : names.outgoing,
        sentCopy: _copyAt(settings.incoming),
        keepsTrust:
            before.incoming.host == settings.incoming.host ||
            isSameOwner(before.incoming.host, settings.incoming.host),
      ),
    );
    after.forgetProposal();
    unawaited(after.forgetOld());
    await _remember(before.address, settings, names);
    held.line.reconnect();
    _tell();
  });

  @override
  Future<void> rename(String accountId, String name) => _guard(() async {
    await _account(accountId).save((now) => now.renamed(name));
    _tell();
  });

  @override
  Future<void> sign(String accountId, String signature) => _guard(() async {
    await _account(accountId).sign(signature.replaceAll('\r\n', '\n').trim());
    _tell();
  });

  /// The user has other addresses than before. What is on the screen says at
  /// once from where an answer goes out, and who gets it: otherwise the next one
  /// would be about what was true before.
  Future<void> _showOwnAddresses() async {
    for (final held in _held.values) {
      held.items.forgetHeads();
    }
    await Future.wait([
      for (final talk in [..._open]) talk.reload(),
      for (final folder in [..._openFolders]) folder.reload(),
    ]);
    _tell();
    _readSoon();
  }

  @override
  Future<void> saveAlias(String accountId, OwnMailAddress alias) =>
      _guard(() async {
        await _account(accountId).saveAlias(
          OwnMailAddress(
            id: alias.id,
            address: _onWire(alias.address.trim()),
            name: alias.name.trim(),
            signature: alias.signature.replaceAll('\r\n', '\n').trim(),
          ),
        );
        await _showOwnAddresses();
      });

  @override
  Future<void> removeAlias(String accountId, String aliasId) =>
      _guard(() async {
        await _account(accountId).removeAlias(aliasId);
        await _showOwnAddresses();
      });

  @override
  Future<List<String>> proposedAliases(String accountId) => _guard(() async {
    final held = _account(accountId);
    // Elsewhere nobody can write from such an address, and some servers put
    // another one in its place without a word.
    if (KnownProvider.ofServer(held.account.incoming.host)?.hidesAddresses !=
        true) {
      return const [];
    }
    return held.box.checks.hiddenRecipients();
  });

  @override
  Future<void> askForKeys(String accountId, {required bool isOn}) =>
      _guard(() async {
        final held = _account(accountId);
        if (held.account.checksSenders == isOn) return;
        await held.save((now) => now.checking(asks: isOn));
        _tell();
        // What has come in the last days is still just arriving.
        if (!isOn) return;
        await held.box.checks.wakeResting();
        held.line.checkAgain();
      });

  /// How long "later" is. Long enough not to be in the way.
  static const _later = Duration(days: 7);

  @override
  Future<void> answerChecker(
    String accountId,
    String server,
    CheckerAnswer answer,
  ) => _guard(() async {
    final held = _account(accountId);
    final checker = held.checkerAt(_now());
    if (checker?.server != server) {
      throw const MailException(MailFailure.gone);
    }
    if (checker!.isTrusted && answer != CheckerAnswer.no) return;
    final proposed = held.proposal?.server;
    await held.save(
      (now) => switch (answer) {
        CheckerAnswer.yes => now.trusting(proposed!),
        CheckerAnswer.no => now.withoutTrustIn(server),
        // Who has said no is not asked again.
        CheckerAnswer.later when !checker.asks => now,
        CheckerAnswer.later => now.withoutTrustIn(
          server,
          until: _now().add(_later),
        ),
      },
    );
    // So that the way back to it is there at once.
    if (checker.isTrusted) await held.seekChecker(_now(), isNew: true);
    unawaited(held.forgetOld());
    _tell();
  });

  @override
  Future<void> removeAccount(String accountId) => _guard(() async {
    final held = _held.remove(accountId);
    final isBroken = _broken.any((account) => account.id == accountId);
    if (held == null && !isBroken) {
      throw const MailException(MailFailure.gone);
    }
    // The list never shows mails of an account that is not there any more.
    _show(talks);
    for (final talk in _open.toList()) {
      if (talk.accountId == accountId) await talk.close();
    }
    for (final folder in _openFolders.toList()) {
      if (folder.accountId == accountId) await folder.close();
    }
    await held?.line.close();
    await search.end(accountId);
    await _store.removeAccount(accountId);
    _broken.removeWhere((account) => account.id == accountId);
    if (held != null && held.arrived.isNotEmpty) {
      _news.add(
        MailNews(Arrival.live, [
          for (final talk in {...held.arrived.values.nonNulls})
            MailTalkNews(talk),
        ]),
      );
    }
    await _read();
    // His address is somebody else for the others now.
    await _showOwnAddresses();
  });

  @override
  Future<int> countUnsent(String accountId) => _guard(() async {
    if (_broken.any((account) => account.id == accountId)) return 0;
    return (await _account(accountId).items.sends()).length;
  });

  // Conversations

  @override
  Future<MailTalk?> talkWith(String accountId, String address) =>
      _guard(() async {
        final held = _account(accountId);
        final found = await held.box.conversations.withPerson(address);
        return found == null ? null : await held.items.talk(found);
      });

  @override
  Future<FalseMails?> falseMailsFrom(
    String accountId,
    Iterable<String> addresses,
  ) => _guard(() async {
    final held = _account(accountId);
    final found = await held.box.conversations.falseFrom(addresses);
    return found == null
        ? null
        : (
            talkId: TalkItems.talkId(held.account.id, found.conversationId),
            mailIds: [for (final id in found.mails) '$id'],
          );
  });

  @override
  Future<String?> talkNow(String talkId, {String? mailId}) => _guard(() async {
    final parts = TalkItems.partsOf(talkId);
    final held = parts == null ? null : _held[parts.$1];
    if (held == null) return null;
    final conversations = held.box.conversations;
    final mail = int.tryParse(mailId ?? '');
    final filed = mail == null ? null : await conversations.mail(mail);
    for (final id in [?filed?.conversationId, parts!.$2]) {
      final found = await conversations.conversation(id);
      if (found != null && found.kind != ConversationKind.unclear) {
        return TalkItems.talkId(held.account.id, found.id);
      }
    }
    return null;
  });

  @override
  Future<OpenMailTalk> openTalk(String talkId) => _guard(() async {
    final parts = TalkItems.partsOf(talkId);
    if (parts == null) throw const MailException(MailFailure.gone);
    final (accountId, id) = parts;
    final talk = OpenTalk(this, _account(accountId), id, _open.remove);
    // Before it is read, or what changes meanwhile would never be heard of.
    _open.add(talk);
    try {
      await talk.load();
    } on Object {
      await talk.close();
      rethrow;
    }
    return talk;
  });

  // Folders

  @override
  Future<List<MailFolderInfo>> folders() => _guard(
    () async => [
      for (final held in [..._held.values])
        ...FolderItems.allOf(held, await held.box.folders()),
    ],
  );

  @override
  Future<void> lookForFolders() => _guard(() async {
    MailFault? failure;
    // One server that does not answer says nothing about the others.
    await Future.wait([
      for (final held in _held.values)
        held.line.lookForFolders().onError<MailFault>(
          (fault, _) => failure = fault,
        ),
    ]);
    _tell();
    if (failure case final fault?) throw fault;
  });

  @override
  Future<OpenMailFolder> openFolder(String folderId) => _guard(() async {
    final (accountId, id) =
        FolderItems.partsOf(folderId) ??
        (throw const MailException(MailFailure.noFolder));
    final folder = OpenFolder(
      this,
      _account(accountId),
      id,
      _openFolders.remove,
    );
    _openFolders.add(folder);
    try {
      await folder.load();
      if (folder.folder == null) {
        throw const MailException(MailFailure.noFolder);
      }
    } on Object {
      await folder.close();
      rethrow;
    }
    unawaited(folder.read());
    return folder;
  });

  @override
  Future<void> chooseSpam(String accountId, String? folderId) =>
      _guard(() async {
        final held = _account(accountId);
        final parts = folderId == null ? null : FolderItems.partsOf(folderId);
        if (folderId != null && parts?.$1 != accountId) {
          throw const MailException(MailFailure.noFolder);
        }
        final chosen = (await held.box.folders())
            .where(
              (folder) => folder.role == FolderRole.junk && folder.isRoleChosen,
            )
            .firstOrNull;
        if (parts != null) {
          await held.box.chooseRole(parts.$2, FolderRole.junk);
        } else if (chosen != null) {
          await held.box.chooseRole(chosen.id, null);
        }
        held.line.hurry();
        _tell();
      });

  static const _newInSpam = Duration(days: 14);

  @override
  Future<List<KnownInSpam>> knownInSpam({Set<String> people = const {}}) =>
      _guard(() async {
        final found = <KnownInSpam>[];
        for (final held in [..._held.values]) {
          final box = held.box;
          final mails = await box.checks.knownInSpam(
            _now().subtract(_newInSpam),
            people: people,
          );
          if (mails.isEmpty) continue;
          final junk = (await box.folders())
              .where((folder) => folder.role == FolderRole.junk)
              .firstOrNull;
          if (junk == null) continue;
          final honest = <FiledMail>[];
          for (final mail in mails) {
            var now = mail;
            if (held.lookedInSpam.add(mail.id)) {
              // By its headers alone: no name server is asked for spam.
              await held.check.check(mail.id, CheckOccasion.arrival);
              now = await box.mail(mail.id) ?? mail;
            }
            if (now.senderMark == SenderMark.isFalse) continue;
            honest.add(
              FiledMail(
                mail: now,
                flags: MailFlags.none,
                conversationId: 0,
                laneId: 0,
                isOwn: false,
                copies: const [],
              ),
            );
          }
          final items = await held.items.items(
            honest,
            sends: const {},
            isSpam: true,
          );
          found.addAll([
            for (final item in items)
              KnownInSpam(
                accountId: held.account.id,
                folderId: FolderItems.folderId(held.account.id, junk.id),
                mail: item,
              ),
          ]);
        }
        return found..sort((a, b) => b.mail.time.compareTo(a.mail.time));
      });

  // Logos

  static LogoAccount _logosOf(HeldAccount held) =>
      (id: held.account.id, logos: held.box.logos);

  @override
  void wantLogo(MailTalk talk) {
    final held = _held[talk.accountId];
    if ((talk.logo, TalkItems.partsOf(talk.id))
        case (SenderLogo(:final domain), (_, final id)) when held != null) {
      unawaited(_logos?.want(_logosOf(held), id, domain));
    }
  }

  @override
  Future<Uint8List?> logo(MailTalk talk) => _guard(() async {
    final domain = talk.logo?.domain;
    return domain == null
        ? null
        : await _account(talk.accountId).box.logos.picture(domain);
  });

  (HeldAccount, int) _talk(String talkId) =>
      switch (TalkItems.partsOf(talkId)) {
        null => throw const MailException(MailFailure.gone),
        (final accountId, final id) => (_account(accountId), id),
      };

  @override
  Future<MailCandidates> candidatesFor(String talkId, {String query = ''}) =>
      _guard(() async {
        final (held, id) = _talk(talkId);
        final found = await held.box.conversations.candidates(id, query: query);
        Future<List<MailTalk>> items(List<MailConversation> some) async => [
          for (final one in some) ?await held.items.talk(one, sends: const {}),
        ];
        return (
          likely: await items(found.likely),
          others: await items(found.others),
        );
      });

  @override
  Future<Future<void> Function()> joinTalks(
    List<String> talkIds, {
    String? name,
  }) => _guard(() async {
    final all = [for (final id in talkIds) _talk(id)];
    final held = {for (final (held, _) in all) held}.singleOrNull;
    if (held == null) throw const MailException(MailFailure.refused);
    return _decided(
      held,
      await held.box.conversations.join([
        for (final (_, id) in all) id,
      ], name: name),
    );
  });

  @override
  Future<Future<void> Function()> renameTalk(String talkId, String? name) =>
      _guard(() async {
        final (held, id) = _talk(talkId);
        return _decided(held, await held.box.conversations.rename(id, name));
      });

  @override
  Future<List<MailGroup>> groupsToTidy() => _guard(
    () async => [
      for (final held in [..._held.values])
        for (final (:likeness, :talks) in await held.box.conversations.alike())
          MailGroup(
            accountId: held.account.id,
            likeness: likeness,
            talks: [
              for (final one in talks)
                ?await held.items.talk(one, sends: const {}),
            ],
          ),
    ],
  );

  @override
  Future<Future<void> Function()> keepApart(MailGroup group) =>
      _guard(() async {
        final held = _account(group.accountId);
        return _decided(
          held,
          await held.box.conversations.keepApart(group.likeness),
        );
      });

  @override
  Future<Future<void> Function()> separateTalk(
    String talkId, {
    String? address,
  }) => _guard(() async {
    final (held, id) = _talk(talkId);
    final conversations = held.box.conversations;
    return _decided(
      held,
      address == null
          ? await conversations.separate(id)
          : await conversations.separateOne(id, address),
    );
  });

  /// Shows what the user has joined or separated. Returns the way back.
  Future<Future<void> Function()> _decided(
    HeldAccount held,
    HandsBefore before,
  ) async {
    Future<void> show() async {
      await _read();
      _tell();
    }

    await show();
    return () => _guard(() async {
      await held.box.conversations.restore(before);
      await show();
    });
  }

  // Writing

  /// Here, so that nothing of this object goes to the other isolate.
  static Future<Uint8List> _writeApart(
    MailDraft draft,
    String id,
    String? html,
  ) => Isolate.run(() => writeMail(draft, messageId: id, html: html));

  /// Stores a mail and has it sent once its time has come. [blind] get a copy and
  /// stand nowhere in it.
  Future<int> compose(
    HeldAccount held,
    MailDraft draft,
    String own, {
    String passedOn = '',
    List<MailContact> blind = const [],
    ({int mailId, MailFlags flags})? about,
  }) async {
    final sender = addressOnWire(draft.from.address);
    final recipients = <String>{
      for (final one in [...draft.to, ...draft.cc, ...blind])
        addressOnWire(one.address) ??
            (throw const MailException(MailFailure.invalidAddress)),
    };
    if (sender == null || recipients.isEmpty) {
      throw const MailException(MailFailure.invalidAddress);
    }
    if (recipients.length > MailLimits.recipients) {
      throw const MailException(MailFailure.tooLarge);
    }
    final size = draft.files.fold(0, (all, file) => all + file.bytes.length);
    if (size > MailFileToSend.most) {
      throw const MailException(MailFailure.tooLarge);
    }
    final id = newMessageId(sender);
    // What stands below the words of the user is not looked at for signs.
    final words = own.trimRight();
    final html = draft.text.startsWith(words)
        ? formattedMail(words, below: draft.text.substring(words.length))
        : null;
    final bytes = size == 0 && draft.files.isEmpty
        ? writeMail(draft, messageId: id, html: html)
        // Large ones would hold up the screen.
        : await _writeApart(draft, id, html);
    final head = headBlockOf(bytes);
    final [read] = await readHeads([head]);
    if (read == null) throw const MailException(MailFailure.unexpected);
    final sent = await held.box.send(
      read.toNewMail(head: head, size: bytes.length, received: draft.written),
      Stream.value(bytes),
      SendWork(sender: sender, recipients: [...recipients], about: about),
      blind: [for (final one in blind) ?MailAddress.of(one.address, one.name)],
      due: _now().add(undo),
    );
    if (draft.files.isEmpty && html == null) {
      final words = [
        for (final part in [own, passedOn])
          if (part.trim().isNotEmpty) part,
      ].join('\n\n');
      await held.box.saveContent(
        sent.mailId,
        preview: words,
        words: searchWords(words),
      );
    } else {
      await AccountLine.readContent(held.box, sent.mailId, bytes);
    }
    held.line.hurry();
    return sent.mailId;
  }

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
  }) => _guard(() async {
    final held = _account(accountId);
    final writer = held.writer(from);
    final people = Recipients.of(
      to: to.map(MailContact.new),
      cc: cc.map(MailContact.new),
      bcc: bcc,
    );
    final mailId = await compose(
      held,
      MailDraft(
        from: writer.contact,
        to: people.to,
        cc: people.cc,
        subject: subject,
        text: withSignature(text, writer.signature, passedOn: passedOn),
        written: _now(),
        files: files,
      ),
      text,
      passedOn: passedOn,
      blind: people.bcc,
      about: switch (int.tryParse(forwards ?? '')) {
        // There is no such mail to be marked, but when this one is taken back it
        // has to be known that somebody else has written a part of it.
        null => passedOn.trim().isEmpty ? null : _passesOn,
        final id => (mailId: id, flags: MailFlags(const [MailFlag.forwarded])),
      },
    );
    final filed = await held.box.conversations.mail(mailId);
    if (filed == null) throw const MailException(MailFailure.unexpected);
    await _read();
    _tell();
    return TalkItems.talkId(accountId, filed.conversationId);
  });

  static const _passesOn = (mailId: 0, flags: MailFlags.none);

  Future<(HeldAccount, int, MailEntry)> _sendOf(
    String accountId,
    String mailId,
  ) async {
    final held = _account(accountId);
    final id = int.tryParse(mailId) ?? 0;
    final entry = (await held.items.sends())[id];
    if (entry == null || entry.state == EntryState.onItsWay) {
      throw const MailException(MailFailure.gone);
    }
    return (held, id, entry);
  }

  @override
  Future<TakenBackMail> takeBackMail(String accountId, String mailId) => _guard(
    () async {
      final (held, id, entry) = await _sendOf(accountId, mailId);
      final raw = await held.box.raw(id);
      if (raw == null) throw const MailException(MailFailure.gone);
      final bytes = await raw.read(0, raw.length);
      final read = await readMail(bytes);
      final stored = await held.box.mail(id);
      // Before it is gone from the queue.
      final files = <MailFileToSend>[], lost = <String>[];
      if (read case MailContent(files: final all)) {
        for (final file in all) {
          try {
            files.add(
              MailFileToSend(
                name: file.name,
                type: file.type,
                bytes: await readFile(bytes, file),
              ),
            );
          } on Exception {
            lost.add(file.name);
          }
        }
      }
      try {
        await held.box.cancel([entry.id]);
      } on AccountException catch (error) {
        // It has begun meanwhile.
        if (error.failure == AccountFailure.wrongState && !_isClosed) {
          throw const MailException(MailFailure.gone);
        }
        rethrow;
      }
      final plain = switch (read) {
        MailContent(:final plain?) => plain,
        _ => '',
      };
      final from = stored?.from?.address ?? held.account.address;
      final (to, cc, count) = switch (read) {
        MailContent(:final head) => (head.to, head.cc, head.peopleCount),
        _ => (const <MailPerson>[], const <MailPerson>[], 1),
      };
      final signature = held.signatureOf(from);
      final isPassedOn = switch (entry.work) {
        SendWork(:final about) => about != null,
        _ => false,
      };
      final (text, passedOn) = isPassedOn
          ? partsAround(plain, signature)
          : (withoutSignature(withoutQuote(plain), signature), '');
      return TakenBackMail(
        text: text,
        passedOn: passedOn,
        from: from,
        to: [for (final one in to) one.address],
        cc: [for (final one in cc) one.address],
        bcc: [
          for (final one in stored?.blind ?? const <MailAddress>[]) one.address,
        ],
        isWhole: count <= to.length + cc.length,
        files: files,
        lostFiles: lost,
      );
    },
  );

  @override
  Future<void> sendAgain(
    String accountId,
    String mailId, {
    bool mayRepeat = false,
  }) => _guard(() async {
    final (held, _, entry) = await _sendOf(accountId, mailId);
    if (entry.state == EntryState.unknown && !mayRepeat) {
      throw const MailException(MailFailure.refused);
    }
    // One that waits for its next try goes at once.
    if (entry.state != EntryState.waiting) {
      await held.box.retry(entry.id, mayRepeat: mayRepeat);
    }
    held.line.hurry();
  });

  @override
  Future<void> refresh() => _guard(() async {
    await Future.wait([for (final held in _held.values) held.line.refresh()]);
    // What it has found is in the list when this ends.
    await _read();
    _tell();
  });

  /// On a workplace device, when a day has passed while it is open.
  Future<void> dropOld(DateTime oldest) => _guard(() async {
    await _store.dropOld(oldest);
    await search.forgetGone();
  });

  DateTime now() => _now();

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    _soon?.cancel();
    _logos?.close();
    for (final ending in _searches.toList()) {
      ending.ask();
    }
    // First of all, and all at once.
    final lines = [for (final held in _held.values) held.line.close()];
    for (final talk in _open.toList()) {
      await talk.close();
    }
    for (final folder in _openFolders.toList()) {
      await folder.close();
    }
    await Future.wait(lines);
    await _listening.cancel();
    await search.close();
    await _store.close();
    await orders.close();
    await _updates.close();
    await _news.close();
  }
}
