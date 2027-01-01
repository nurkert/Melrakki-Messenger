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
  Future<List<MailSettingsProposal>> proposeSettings(
    String address, {
    bool asksProvider = false,
  }) => _time.run(
    () => _desk.proposeSettings(address, asksProvider: asksProvider),
  );

  @override
  Future<OwnMailAccount> addAccount({
    required String address,
    required String password,
    required MailSettings settings,
    String name = '',
  }) => _time.run(
    () => _desk.addAccount(
      address: address,
      password: password,
      settings: settings,
      name: name,
    ),
  );

  @override
  Future<void> renewPassword(String accountId, String password) =>
      _time.run(() => _desk.renewPassword(accountId, password));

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
  Future<OpenMailTalk> openTalk(String talkId) async =>
      _RealTimeTalk(await _time.run(() => _desk.openTalk(talkId)), _time);

  @override
  void wantLogo(MailTalk talk) => _time.now(() => _desk.wantLogo(talk));

  @override
  Future<Uint8List?> logo(MailTalk talk) => _time.run(() => _desk.logo(talk));

  @override
  Future<MailCandidates> candidatesFor(String talkId, {String query = ''}) =>
      _time.run(() => _desk.candidatesFor(talkId, query: query));

  @override
  Future<Future<void> Function()> joinTalks(
    String talkId,
    String otherId,
  ) async {
    final back = await _time.run(() => _desk.joinTalks(talkId, otherId));
    return () => _time.run(back);
  }

  @override
  Future<Future<void> Function()> separateTalk(String talkId) async {
    final back = await _time.run(() => _desk.separateTalk(talkId));
    return () => _time.run(back);
  }

  @override
  Future<String> write({
    required String accountId,
    required String to,
    required String subject,
    required String text,
    List<MailFileToSend> files = const [],
  }) => _time.run(
    () => _desk.write(
      accountId: accountId,
      to: to,
      subject: subject,
      text: text,
      files: files,
    ),
  );

  @override
  Future<String> takeBackMail(String accountId, String mailId) =>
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
  Future<Uint8List> source(String mailId) =>
      _time.run(() => _talk.source(mailId));

  @override
  Future<void> checkSender(String mailId) =>
      _time.run(() => _talk.checkSender(mailId));

  @override
  Future<void> answer(
    String mailId,
    String text, {
    bool toAll = false,
    List<MailFileToSend> files = const [],
  }) => _time.run(() => _talk.answer(mailId, text, toAll: toAll, files: files));

  @override
  Future<void> markRead() => _time.run(_talk.markRead);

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
