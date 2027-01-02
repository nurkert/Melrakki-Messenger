// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';

/// The real mail below the screens of a widget test.
///
/// Widgets live in a time that a test makes, servers in the real one. If the
/// mail ran in the time of the widgets, ten seconds of animations would end the
/// wait for a server that has answered in none. So everything of [_desk] runs in
/// a zone of its own, with real timers and sockets, and only what it says comes
/// back. It gets on while the test waits with `runAsync`.
final class RealTimeDesk implements MailDesk {
  RealTimeDesk._(this._desk, this._time);

  static Future<RealTimeDesk> open(
    RealTime time,
    Future<MailDesk> Function() open,
  ) async => RealTimeDesk._(await time.run(open), time);

  final MailDesk _desk;
  final RealTime _time;

  @override
  List<OwnMailAccount> get accounts => _desk.accounts;

  @override
  List<MailTalk> get talks => _desk.talks;

  @override
  bool get hasMoreTalks => _desk.hasMoreTalks;

  @override
  Stream<void> get updates => _desk.updates;

  @override
  Stream<MailNews> get news => _desk.news;

  @override
  Iterable<String> get knownDomains => _desk.knownDomains;

  @override
  late final OrderDesk orders = _Orders(_desk.orders, _time);

  @override
  Future<MailProviderHint> hintFor(String address) =>
      _time.run(() => _desk.hintFor(address));

  @override
  Future<MailServersFound> findServers(
    String address, {
    String? incoming,
    String? outgoing,
  }) => _time.run(
    () => _desk.findServers(address, incoming: incoming, outgoing: outgoing),
  );

  @override
  Future<OwnMailAccount> addAccount({
    required String address,
    required String password,
    required MailSettings settings,
    Set<String> confirmed = const {},
    String name = '',
  }) => _time.run(
    () => _desk.addAccount(
      address: address,
      password: password,
      settings: settings,
      confirmed: confirmed,
      name: name,
    ),
  );

  @override
  Future<void> changeServers(
    String accountId,
    MailSettings settings, {
    Set<String> confirmed = const {},
  }) => _time.run(
    () => _desk.changeServers(accountId, settings, confirmed: confirmed),
  );

  @override
  Future<void> rename(String accountId, String name) =>
      _time.run(() => _desk.rename(accountId, name));

  @override
  Future<void> renewPassword(String accountId, String password) =>
      _time.run(() => _desk.renewPassword(accountId, password));

  @override
  Future<void> sign(String accountId, String signature) =>
      _time.run(() => _desk.sign(accountId, signature));

  @override
  Future<void> saveAlias(String accountId, OwnMailAddress alias) =>
      _time.run(() => _desk.saveAlias(accountId, alias));

  @override
  Future<void> removeAlias(String accountId, String aliasId) =>
      _time.run(() => _desk.removeAlias(accountId, aliasId));

  @override
  Future<List<String>> proposedAliases(String accountId) =>
      _time.run(() => _desk.proposedAliases(accountId));

  @override
  Future<void> askForKeys(String accountId, {required bool isOn}) =>
      _time.run(() => _desk.askForKeys(accountId, isOn: isOn));

  @override
  Future<void> answerChecker(
    String accountId,
    String server,
    CheckerAnswer answer,
  ) => _time.run(() => _desk.answerChecker(accountId, server, answer));

  @override
  Future<void> removeAccount(String accountId) =>
      _time.run(() => _desk.removeAccount(accountId));

  @override
  Future<int> countUnsent(String accountId) =>
      _time.run(() => _desk.countUnsent(accountId));

  @override
  Future<void> loadMoreTalks() => _time.run(_desk.loadMoreTalks);

  @override
  Future<void> keep(KeptPlace place, Map<String, int> numbers) =>
      _time.run(() => _desk.keep(place, numbers));

  @override
  Future<void> letGo(String talkId) => _time.run(() => _desk.letGo(talkId));

  @override
  Future<MailTalk?> talkWith(String accountId, String address) =>
      _time.run(() => _desk.talkWith(accountId, address));

  @override
  Future<FalseMails?> falseMailsFrom(
    String accountId,
    Iterable<String> addresses,
  ) => _time.run(() => _desk.falseMailsFrom(accountId, addresses));

  @override
  Future<String?> talkNow(String talkId, {String? mailId}) =>
      _time.run(() => _desk.talkNow(talkId, mailId: mailId));

  @override
  Future<OpenMailTalk> openTalk(String talkId) async =>
      _RealTimeTalk(await _time.run(() => _desk.openTalk(talkId)), _time);

  @override
  Future<List<MailFolderInfo>> folders() => _time.run(_desk.folders);

  @override
  Future<void> lookForFolders() => _time.run(_desk.lookForFolders);

  @override
  MailSearch get search => _RealTimeSearch(_desk.search, _time);

  @override
  Future<OpenMailFolder> openFolder(String folderId) async =>
      _RealTimeFolder(await _time.run(() => _desk.openFolder(folderId)), _time);

  @override
  Future<void> chooseSpam(String accountId, String? folderId) =>
      _time.run(() => _desk.chooseSpam(accountId, folderId));

  @override
  Future<List<KnownInSpam>> knownInSpam({Set<String> people = const {}}) =>
      _time.run(() => _desk.knownInSpam(people: people));

  @override
  void wantLogo(MailTalk talk) => _time.now(() => _desk.wantLogo(talk));

  @override
  Future<Uint8List?> logo(MailTalk talk) => _time.run(() => _desk.logo(talk));

  @override
  Future<MailCandidates> candidatesFor(String talkId, {String query = ''}) =>
      _time.run(() => _desk.candidatesFor(talkId, query: query));

  Future<Future<void> Function()> _withBack(
    Future<Future<void> Function()> Function() work,
  ) async {
    final back = await _time.run(work);
    return () => _time.run(back);
  }

  @override
  Future<Future<void> Function()> joinTalks(
    List<String> talkIds, {
    String? name,
  }) => _withBack(() => _desk.joinTalks(talkIds, name: name));

  @override
  Future<Future<void> Function()> renameTalk(String talkId, String? name) =>
      _withBack(() => _desk.renameTalk(talkId, name));

  @override
  Future<List<MailGroup>> groupsToTidy() => _time.run(_desk.groupsToTidy);

  @override
  Future<Future<void> Function()> keepApart(MailGroup group) =>
      _withBack(() => _desk.keepApart(group));

  @override
  Future<Future<void> Function()> separateTalk(
    String talkId, {
    String? address,
  }) => _withBack(() => _desk.separateTalk(talkId, address: address));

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
  }) => _time.run(
    () => _desk.write(
      accountId: accountId,
      to: to,
      cc: cc,
      bcc: bcc,
      subject: subject,
      text: text,
      passedOn: passedOn,
      from: from,
      forwards: forwards,
      files: files,
    ),
  );

  @override
  Future<TakenBackMail> takeBackMail(String accountId, String mailId) =>
      _time.run(() => _desk.takeBackMail(accountId, mailId));

  @override
  Future<void> sendAgain(
    String accountId,
    String mailId, {
    bool mayRepeat = false,
  }) =>
      _time.run(() => _desk.sendAgain(accountId, mailId, mayRepeat: mayRepeat));

  @override
  Future<void> refresh() => _time.run(_desk.refresh);

  @override
  void tidyWhen(bool Function() isQuiet) => _desk.tidyWhen(isQuiet);

  @override
  Future<void> close() => _time.run(_desk.close);
}

final class _RealTimeTalk implements OpenMailTalk {
  _RealTimeTalk(this._talk, this._time);

  final OpenMailTalk _talk;
  final RealTime _time;

  @override
  MailTalk? get talk => _talk.talk;

  @override
  List<MailItem> get mails => _talk.mails;

  @override
  bool get hasOlder => _talk.hasOlder;

  @override
  Stream<void> get updates => _talk.updates;

  @override
  Future<void> loadOlder() => _time.run(_talk.loadOlder);

  @override
  Future<bool> reach(String mailId) => _time.run(() => _talk.reach(mailId));

  @override
  Future<Uint8List> source(String mailId) =>
      _time.run(() => _talk.source(mailId));

  @override
  Future<void> checkSender(String mailId) =>
      _time.run(() => _talk.checkSender(mailId));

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
  }) => _time.run(
    () => _talk.answer(
      mailId,
      text,
      to: to,
      others: others,
      from: from,
      cc: cc,
      bcc: bcc,
      files: files,
    ),
  );

  @override
  Future<MailItem?> find(String mailId, {String? messageId}) =>
      _time.run(() => _talk.find(mailId, messageId: messageId));

  @override
  Future<void> markRead({
    String? upTo,
    bool Function(MailContact? from)? whose,
  }) => _time.run(() => _talk.markRead(upTo: upTo, whose: whose));

  @override
  Future<void> markUnread({String? mailId}) =>
      _time.run(() => _talk.markUnread(mailId: mailId));

  @override
  Future<MailStep> putAway(MailShelf shelf, {String? mailId}) async =>
      _RealTimeStep(
        await _time.run(() => _talk.putAway(shelf, mailId: mailId)),
        _time,
      );

  @override
  Future<UnsubscribeOffer> unsubscribeWays(String mailId) =>
      _time.run(() => _talk.unsubscribeWays(mailId));

  @override
  Future<MailStep?> unsubscribe(String mailId, UnsubscribeWay way) async {
    final step = await _time.run(() => _talk.unsubscribe(mailId, way));
    return step == null ? null : _RealTimeStep(step, _time);
  }

  @override
  Future<void> close() => _time.run(_talk.close);
}

final class _RealTimeFolder implements OpenMailFolder {
  _RealTimeFolder(this._folder, this._time);

  final OpenMailFolder _folder;
  final RealTime _time;

  @override
  MailFolderInfo? get folder => _folder.folder;

  @override
  List<MailItem> get mails => _folder.mails;

  @override
  bool get hasOlder => _folder.hasOlder;

  @override
  bool get isReading => _folder.isReading;

  @override
  MailFailure? get problem => _folder.problem;

  @override
  Stream<void> get updates => _folder.updates;

  @override
  Future<void> read() => _time.run(_folder.read);

  @override
  Future<void> loadOlder() => _time.run(_folder.loadOlder);

  @override
  Future<Uint8List> source(String mailId) =>
      _time.run(() => _folder.source(mailId));

  @override
  Future<void> checkSender(String mailId) =>
      _time.run(() => _folder.checkSender(mailId));

  @override
  Future<void> mark(String mailId, {required bool isRead}) =>
      _time.run(() => _folder.mark(mailId, isRead: isRead));

  @override
  Future<void> find(SearchQuery? query) => _time.run(() => _folder.find(query));

  @override
  MailFound? foundIn(String mailId) => _folder.foundIn(mailId);

  @override
  List<MailShelf> shelvesFor(String mailId) => _folder.shelvesFor(mailId);

  @override
  Future<MailStep> move(String mailId, MailShelf shelf) async =>
      _RealTimeStep(await _time.run(() => _folder.move(mailId, shelf)), _time);

  @override
  Future<void> close() => _time.run(_folder.close);
}

final class _RealTimeSearch implements MailSearch {
  _RealTimeSearch(this._search, this._time);

  final MailSearch _search;
  final RealTime _time;

  @override
  SearchStatus get status => _search.status;

  @override
  Stream<SearchStatus> get statuses => _search.statuses;

  @override
  Future<MailHitPage> find(
    SearchQuery query, {
    MailSearchCursor? after,
    int limit = 30,
  }) => _time.run(() => _search.find(query, after: after, limit: limit));

  @override
  Future<TalkHits> findIn(String talkId, SearchQuery query) =>
      _time.run(() => _search.findIn(talkId, query));

  @override
  Future<ChatReach> reachOf(String talkId) =>
      _time.run(() => _search.reachOf(talkId));

  @override
  Future<List<String>> accountsWithOlder() =>
      _time.run(_search.accountsWithOlder);

  @override
  MailsAtServer findAtServers(SearchQuery query, Iterable<String> accounts) =>
      _RealTimeFound(
        _time.now(() => _search.findAtServers(query, accounts)),
        _time,
      );
}

final class _RealTimeFound implements MailsAtServer {
  _RealTimeFound(this._found, this._time);

  final MailsAtServer _found;
  final RealTime _time;

  @override
  List<MailItem> get mails => _found.mails;

  @override
  bool get hasOlder => _found.hasOlder;

  @override
  bool get isReading => _found.isReading;

  @override
  Map<String, MailFailure> get failures => _found.failures;

  @override
  Stream<void> get updates => _found.updates;

  @override
  String accountOf(String mailId) => _found.accountOf(mailId);

  @override
  Future<void> loadOlder() => _time.run(_found.loadOlder);

  @override
  Future<Uint8List> source(String mailId) =>
      _time.run(() => _found.source(mailId));

  @override
  Future<void> checkSender(String mailId) =>
      _time.run(() => _found.checkSender(mailId));

  @override
  Future<void> close() => _time.run(_found.close);
}

final class _RealTimeStep implements MailStep {
  _RealTimeStep(this._step, this._time);

  final MailStep _step;
  final RealTime _time;

  @override
  int get count => _step.count;

  @override
  DateTime get until => _step.until;

  @override
  Future<void> takeBack() => _time.run(_step.takeBack);
}

/// Where time passes by itself.
final class RealTime {
  /// What nobody has caught. In the app it would be lost, or worse.
  final faults = <String>[];

  late final _zone = Zone.root.fork(
    specification: ZoneSpecification(
      handleUncaughtError: (_, _, _, error, stack) =>
          faults.add('$error\n$stack'),
    ),
  );

  T now<T>(T Function() work) => _zone.run(work);

  /// An error cannot leave a zone by itself, so it is carried out.
  Future<T> run<T>(Future<T> Function() work) {
    final result = Completer<T>();
    Future<void> go() async {
      try {
        result.complete(await work());
      } on Object catch (error, stack) {
        result.completeError(error, stack);
      }
    }

    unawaited(_zone.run(go));
    return result.future;
  }
}

final class _Orders implements OrderDesk {
  const _Orders(this._orders, this._time);

  final OrderDesk _orders;
  final RealTime _time;

  @override
  Stream<void> get updates => _orders.updates;

  @override
  Future<List<OrderCard>> cardsIn(String talkId) =>
      _time.run(() => _orders.cardsIn(talkId));

  @override
  Future<OrderSuggestion?> suggestionFor(String talkId) =>
      _time.run(() => _orders.suggestionFor(talkId));

  @override
  Future<List<OrderRule>> rules() => _time.run(_orders.rules);

  @override
  Future<OrderPreview> preview(OrderRule rule) =>
      _time.run(() => _orders.preview(rule));

  Future<OrderUndo> _change(Future<OrderUndo> Function() work) async {
    final back = await _time.run(work);
    return () => _time.run(back);
  }

  @override
  Future<OrderUndo> save(OrderRule rule) => _change(() => _orders.save(rule));

  @override
  Future<OrderUndo> remove(OrderRule rule) =>
      _change(() => _orders.remove(rule));

  @override
  Future<OrderUndo> decline(OrderSuggestion suggestion) =>
      _change(() => _orders.decline(suggestion));

  @override
  Future<OrderUndo> put(String mailId, OrderCard card) =>
      _change(() => _orders.put(mailId, card));

  @override
  Future<OrderUndo> takeOut(String mailId, OrderCard card) =>
      _change(() => _orders.takeOut(mailId, card));

  @override
  Future<OrderUndo> takeApart(OrderCard card) =>
      _change(() => _orders.takeApart(card));

  @override
  Future<List<OrderCard>> apartIn(String talkId) =>
      _time.run(() => _orders.apartIn(talkId));

  @override
  Future<OrderUndo> putTogether(OrderCard card) =>
      _change(() => _orders.putTogether(card));

  @override
  Future<List<DeclinedOrders>> declined() => _time.run(_orders.declined);

  @override
  Future<OrderUndo> allow(DeclinedOrders declined) =>
      _change(() => _orders.allow(declined));
}
