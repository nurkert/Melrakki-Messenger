// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:collection';
import 'dart:io' hide BytesBuilder;
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:meta/meta.dart';

import '../content/mail_content.dart';
import '../content/mail_reader.dart' show isSameMail;
import '../content/stored_content.dart';
import '../orders/data_reader.dart';
import '../sender/sender_check.dart';
import '../server/imap.dart';
import '../server/smtp.dart';
import '../server/wire.dart';
import '../store/mail_box.dart';
import '../store/mail_limits.dart';
import '../store/mail_passwords.dart';
import '../store/mail_values.dart';
import '../view/mail_view.dart';
import 'folder_names.dart';
import 'folder_reader.dart';
import 'mail_lines.dart';
import 'queue_runner.dart';
import 'signal.dart';

/// How often and how far mails are fetched.
final class SyncTimes {
  const SyncTimes({
    this.first = const Duration(days: 90),
    this.idle = const Duration(minutes: 9),
    this.inbox = const Duration(minutes: 1),
    this.sent = const Duration(minutes: 2),
    this.others = const Duration(minutes: 10),
    this.pauses = const [
      Duration(seconds: 1), Duration(seconds: 3), Duration(seconds: 10), //
      Duration(seconds: 30), Duration(minutes: 1), Duration(minutes: 3),
      Duration(minutes: 5),
    ],
    this.lost = const Duration(days: 1),
    this.look = const Duration(seconds: 20),
  });

  /// How far back the first round goes.
  final Duration first;

  /// How long one IDLE lasts. Routers forget a silent connection sooner than the
  /// 29 minutes that the standard allows, and nobody would notice.
  final Duration idle;

  /// How often the inbox is asked for where there is no IDLE.
  final Duration inbox;
  final Duration sent;
  final Duration others;

  /// Before the next try, the longer the more have failed.
  final List<Duration> pauses;

  /// How long a mail that is in no folder any more is kept: it may be on its way
  /// to another one.
  final Duration lost;

  /// How often the device is asked whether it has slept or has another network.
  final Duration look;
}

typedef _Request = ({
  Future<void> Function(ImapSession session) run,
  void Function(Object error) fail,
});

/// Keeps one account in step with its servers for as long as the vault is open:
/// one connection waits at the inbox, one does everything else, and one sends
/// when there is something to send.
final class AccountLine {
  AccountLine({
    required this.accountId,
    required this._box,
    required this._account,
    required this._passwords,
    required this._check,
    required this._lines,
    required this._tell,
    required this._arrived,
    required this._beforeChecks,
    this.times = const SyncTimes(),
    DateTime Function()? now,
    DateTime? oldest,
  }) : _now = now ?? DateTime.now,
       _oldest = oldest,
       _reader = FolderReader(_box, now: now, oldest: oldest),
       _queue = QueueRunner(_box, _account, now: now);

  final String accountId;
  final MailBox _box;
  final Future<MailAccount> Function() _account;
  final MailPasswords _passwords;
  final SenderCheck _check;
  final MailLines _lines;
  final SyncTimes times;
  final DateTime Function() _now;
  final DateTime? _oldest;
  final FolderReader _reader;
  final QueueRunner _queue;

  /// Called after [state], [problem] or [isFirstSync] has changed.
  final void Function() _tell;

  /// Called with the IDs of mails that are new in the inbox. Not after the first
  /// round: what it brings has come while the vault was closed.
  final void Function(Arrival arrival, Set<int> mails) _arrived;

  /// Looks who else says something about senders, before this device does.
  final Future<void> Function() _beforeChecks;

  /// The last mail that was stored when the inbox was read, and when that was.
  ({int mail, DateTime time})? _lastRound;

  MailAccountState get state => _state;
  MailAccountState _state = MailAccountState.connecting;
  MailFailure? get problem => _problem;
  MailFailure? _problem;
  bool get isFirstSync => _isFirstSync;
  bool _isFirstSync = false;

  /// Larger mails are loaded when somebody opens them: nearly all of their bytes
  /// are files, and a phone may pay for each.
  static const _small = 200 << 10;

  var _isClosed = false;
  var _isStopped = false;
  var _hasSignedIn = false;
  var _refusals = 0;

  /// A server that has once answered too much is asked in portions from then on.
  var _resyncs = true;

  final _endings = <Ending>{};
  Ending? _sendEnding;
  final _inboxSignal = Signal(), _workSignal = Signal();
  final _sendSignal = Signal(), _checkSignal = Signal();
  final _requests = Queue<_Request>();

  /// When each folder was read the last time.
  final _polled = <int, DateTime>{};

  /// How many mails nobody has read are in a folder beyond those that are here,
  /// as the server has counted.
  final _beyond = <int, int>{};

  /// Mails that came into spam or the trash first. If one goes to the inbox from
  /// there, it is no news.
  final _elsewhere = <int>{};
  final _hasFolders = Completer<void>();
  var _hasInbox = false;

  /// Mails that could not be loaded since the start.
  final _unloadable = <int>{};

  /// What the server answers about a part of a mail could not be read. From then
  /// on it is asked for whole mails.
  var _asksWhole = false;
  Future<void>? _running;

  void start() {
    if (_running != null || _isClosed) return;
    _running = Future.wait([
      _forEver(_inboxSignal, _watchInbox),
      _forEver(_workSignal, _work),
      _forEver(_sendSignal, _send),
    ]);
    unawaited(_checkAll());
    _looking = Timer.periodic(times.look, (_) => unawaited(_look()));
  }

  Timer? _looking;
  DateTime _looked = DateTime.now();
  String? _network;

  /// After a sleep or in another network the connections are dead, and neither
  /// side says so. Whoever asks them finds out.
  Future<void> _look() async {
    // The real time, whatever the app shows.
    final now = DateTime.now(), before = _looked;
    _looked = now;
    final String network;
    try {
      network = ([
        for (final one in await NetworkInterface.list())
          for (final address in one.addresses) address.address,
      ]..sort()).join(' ');
    } on Exception {
      return;
    }
    final isOther = _network != null && _network != network;
    _network = network;
    if (_isClosed) return;
    if (isOther || now.difference(before) > times.look * 3) {
      unawaited(refresh());
    }
  }

  /// What was written just before a lock should not have to wait for the next
  /// unlock. But a lock waits for no more than two seconds, and a mail that is
  /// interrupted is one of which nobody knows whether it went.
  static const _lastStart = Duration(seconds: 1);
  static const _lastWait = Duration(milliseconds: 1700);
  Stopwatch? _sinceEnd;

  /// Ends every connection at once, but for a mail that waits only to be taken
  /// back: it gets a moment to go out. Completes when nothing uses the vault any
  /// more.
  Future<void> close() async {
    if (_sinceEnd != null) return;
    final clock = _sinceEnd = Stopwatch()..start();
    for (final ending in _endings.toList()) {
      if (ending != _sendEnding) ending.ask();
    }
    if (_state == MailAccountState.online) {
      try {
        if (await _box.sendWithoutWaiting() > 0) {
          _sendSignal.give();
          while (clock.elapsed < _lastWait &&
              (_sendEnding != null || (await _queue.toSend()).isNotEmpty)) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
        }
      } on AccountException {
        // It waits in the vault until the next time.
      }
    }
    _isClosed = true;
    _endLooks();
    _looking?.cancel();
    _cut(const MailFault(MailProblem.cancelled));
    // Whoever still reads a mail finds the vault closed afterwards.
    await Future.any([
      ?_running,
      Future<void>.delayed(const Duration(seconds: 1)),
    ]);
  }

  void _cut(MailFault why) {
    for (final ending in _endings.toList()) {
      ending.ask();
    }
    _failRequests(why);
    _wakeAll();
  }

  void _wakeAll() {
    for (final signal in [
      _inboxSignal, _workSignal, _sendSignal, _checkSignal, //
    ]) {
      signal.give();
    }
  }

  void _failRequests(Object why) {
    while (_requests.isNotEmpty) {
      _requests.removeFirst().fail(why);
    }
  }

  /// Something waits in the queue.
  void hurry() {
    _workSignal.give();
    _sendSignal.give();
  }

  /// Looks for new mail now, also if the next try was to be later.
  /// Ends once the inbox was looked at, or when that cannot be done now.
  Future<void> refresh() {
    if (_isClosed || _isStopped) return Future.value();
    _polled.clear();
    final look = Completer<void>();
    _looks.add(look);
    _wakeAll();
    return look.future;
  }

  /// Who waits for the next look at the inbox.
  final _looks = <Completer<void>>[];
  void _endLooks() {
    for (final look in _looks) {
      look.complete();
    }
    _looks.clear();
  }

  /// There is another password. Everything goes on.
  void signInAgain() {
    _isStopped = false;
    _refusals = 0;
    _hasSignedIn = false;
    _show(MailAccountState.connecting, null);
    _wakeAll();
  }

  /// So many connections work now.
  var _turns = 0;
  var _isResting = false;
  Completer<void>? _quiet;
  static const _untilQuiet = Duration(seconds: 15);

  /// Ends every connection, runs [work] once nothing of them writes into the
  /// vault any more, and begins anew. The account reads from another mailbox
  /// afterwards, and no late word of the former one may be stored for it. Fails
  /// without [work] if a connection does not end.
  Future<void> between(Future<void> Function() work) async {
    _isResting = true;
    try {
      _cut(const MailFault(MailProblem.lost));
      if (_turns > 0) {
        await (_quiet = Completer<void>()).future.timeout(
          _untilQuiet,
          onTimeout: () => throw const MailFault(MailProblem.lost),
        );
      }
      await work();
      _reader.forget();
      _beyond.clear();
      _elsewhere.clear();
      _changedFolders.clear();
      _unloadable.clear();
      _lastRound = null;
      _hasInbox = false;
      _lost = _sought = const {};
    } finally {
      _quiet = null;
      _isResting = false;
      reconnect();
    }
  }

  /// There are other servers. Nothing stays with the former ones.
  void reconnect() {
    _polled.clear();
    _resyncs = true;
    _asksWhole = false;
    _cut(const MailFault(MailProblem.lost));
    signInAgain();
  }

  void _show(MailAccountState state, MailFailure? problem) {
    // Nothing is tried any more until the user has done something. Whatever ends
    // after that, such as the other connections, must not say that it goes on by
    // itself.
    if (_isStopped && state != MailAccountState.stopped) return;
    if (_isClosed || _state == state && _problem == problem) return;
    _state = state;
    _problem = problem;
    _tell();
  }

  /// What the connection at the inbox waits for, in words of ours, for a test
  /// that gives up. It holds no address and no word of a mail.
  @visibleForTesting
  String get inboxWaitsFor =>
      '$_inboxAt for ${_inboxSince.elapsed.inMilliseconds} ms'
      '${_isStopped ? ', stopped' : ''}${_isClosed ? ', closed' : ''}'
      '${_sinceEnd == null ? '' : ', ending'}, last fault $_lastFault';
  String _inboxAt = 'not begun';
  String? _lastFault;
  final _inboxSince = Stopwatch();

  void _inboxGoesTo(String step) {
    _inboxAt = step;
    _inboxSince
      ..reset()
      ..start();
  }

  void _noteFault(Signal signal, String fault) {
    if (signal != _inboxSignal) return;
    _lastFault = '$fault at "$_inboxAt"';
    _inboxGoesTo('the next try');
  }

  /// Runs [turn] again and again. Each has a connection of its own, and one that
  /// has failed waits before the next.
  Future<void> _forEver(Signal signal, Future<void> Function() turn) async {
    var failures = 0;
    while (!_isClosed) {
      // Nothing begins any more, but for what is sent at the end.
      if (_isResting ||
          _isStopped ||
          _sinceEnd != null && signal != _sendSignal) {
        if (signal == _inboxSignal) _inboxGoesTo('a word of the user');
        await signal.wait();
        continue;
      }
      final began = Stopwatch()..start();
      _turns++;
      try {
        await turn();
        failures = 0;
        continue;
      } on MailFault catch (fault) {
        if (_isClosed) return;
        _noteFault(signal, '${fault.problem.name} ${fault.code}');
        if (signal != _sendSignal || _isAboutSignIn(fault)) {
          _failed(
            fault,
            isInbox: signal == _inboxSignal,
            // Servers end connections now and then. The next one comes at once,
            // and nobody needs to hear of it.
            isUsual:
                failures == 0 &&
                fault.problem == MailProblem.lost &&
                _state == MailAccountState.online,
          );
        }
        if (signal == _workSignal) _failRequests(fault);
      } on AccountException catch (error) {
        // The vault closes, or something was taken away under our hands. What is
        // not done is done the next time.
        _noteFault(signal, '$error');
        if (signal == _workSignal) {
          _failRequests(const MailFault(MailProblem.lost));
        }
      } finally {
        if (--_turns == 0 && !(_quiet?.isCompleted ?? true)) {
          _quiet!.complete();
        }
      }
      if (_isClosed) return;
      // One that has held for a while was a good one.
      if (began.elapsed > const Duration(minutes: 1)) failures = 0;
      final pause = times.pauses[min(failures++, times.pauses.length - 1)];
      await signal.wait(pause);
    }
  }

  static bool _isAboutSignIn(MailFault fault) => const {
    MailProblem.signInRefused, MailProblem.appPasswordNeeded, //
    MailProblem.imapOff,
  }.contains(fault.problem);

  void _failed(
    MailFault fault, {
    required bool isInbox,
    required bool isUsual,
  }) {
    if (_isAboutSignIn(fault)) {
      _refusals++;
      // Servers also refuse for other reasons, such as too many connections, and
      // not all of them say so.
      if (!_hasSignedIn ||
          fault.code == 'AUTHENTICATIONFAILED' ||
          _refusals >= 3) {
        _isStopped = true;
        _show(MailAccountState.stopped, failureOf(fault));
        _endLooks();
        _cut(fault);
        return;
      }
    }
    if (!isInbox || isUsual) return;
    _show(MailAccountState.offline, failureOf(fault));
    _endLooks();
    // Nothing else can begin yet.
    if (!_hasFolders.isCompleted) _failRequests(fault);
  }

  /// Gives a connection to [use], and ends it in any case.
  Future<void> _withEnding(Future<void> Function(Ending ending) use) async {
    final ending = Ending();
    _endings.add(ending);
    try {
      await use(ending);
    } finally {
      _endings.remove(ending);
      ending.ask();
    }
  }

  Future<T> _open<T>(
    Future<T> Function(MailAccount account, String password) open,
  ) async {
    final account = await _account();
    final password = await _passwords.of(accountId);
    if (password == null) throw const MailFault(MailProblem.signInRefused);
    final session = await open(account, password);
    _hasSignedIn = true;
    _refusals = 0;
    return session;
  }

  Future<ImapSession> _imap(Ending ending) => _open(
    (account, password) => _lines.imap(
      account.incoming,
      userName: account.userName,
      password: password,
      ending: ending,
    ),
  );

  DateTime get _since {
    final day = _now().subtract(times.first);
    final oldest = _oldest;
    return oldest != null && oldest.isAfter(day) ? oldest : day;
  }

  Future<MailFolder?> _folderFor(FolderRole role) async =>
      (await _box.folders(isCounted: false))
          .where((folder) => folder.role == role)
          .firstOrNull;

  Future<void> _readFolders(ImapSession session) async {
    await _box.setFolders(withUsualRoles(await session.folders()));
    if (!_hasFolders.isCompleted) _hasFolders.complete();
  }

  // The inbox

  Future<void> _watchInbox() => _withEnding((ending) async {
    _inboxGoesTo('the folders of the vault');
    final known = await _folderFor(FolderRole.inbox);
    if (known != null && !_hasFolders.isCompleted) _hasFolders.complete();
    if (known?.uidNext == null && !_isFirstSync) {
      _isFirstSync = true;
      _tell();
    }
    if (_state != MailAccountState.online) {
      _show(MailAccountState.connecting, _problem);
    }
    _inboxGoesTo('the sign-in');
    final session = await _imap(ending);
    _inboxGoesTo('the folders of the server');
    await _readFolders(session);
    var isLate = true;
    while (!_isClosed) {
      final inbox = await _folderFor(FolderRole.inbox);
      if (inbox == null) throw const MailFault(MailProblem.unreadable);
      // Whoever has signed in is there, also while mails are still coming.
      _show(MailAccountState.online, null);
      _inboxGoesTo('the mails of the inbox');
      await _catchUp(session, inbox.id);
      await _seekLost();
      await _noteArrivals(inbox.id, isLate: isLate);
      _endLooks();
      isLate = false;
      _hasInbox = true;
      if (_isFirstSync) {
        _isFirstSync = false;
        _tell();
      }
      _workSignal.give();
      _checkSignal.give();
      _inboxGoesTo('news');
      if (session.canIdle) {
        final news = _inboxSignal.wait(times.idle);
        try {
          await session.idle(times.idle, stop: news);
        } finally {
          // Also if the line breaks: otherwise its timer stays, and wakes the
          // one who waits at the next line.
          _inboxSignal.release();
        }
        await news;
      } else {
        await _inboxSignal.wait(times.inbox);
      }
    }
  });

  /// Mails that are in no folder, as far as it is known.
  var _lost = const <int>{};

  /// Those of them for which the other folders are looked through now.
  var _sought = const <int>{};

  /// Another program has put them somewhere else, or deleted them. Until that is
  /// found out they stand in their conversations, so nobody waits for the next
  /// round.
  Future<void> _seekLost() async {
    final lost = await _box.lost();
    if (!_lost.containsAll(lost)) {
      for (final folder in await _box.folders(isCounted: false)) {
        if (_readByItself.contains(folder.role)) _polled.remove(folder.id);
      }
      _sought = lost;
    }
    _lost = lost;
  }

  /// Every folder was read since [sought] were seen nowhere. Whatever became of
  /// them, they are not where anybody would read them.
  Future<void> _giveUp(Set<int> sought) async {
    if (sought.isEmpty) return;
    _sought = _sought.difference(sought);
    await _box.hideLost(sought);
  }

  Future<void> _noteArrivals(int folderId, {required bool isLate}) async {
    final before = _lastRound, now = _now();
    final (:mails, :last) = await _box.storedAfter(folderId, before?.mail ?? 0);
    _lastRound = (mail: last, time: now);
    final fresh = mails.difference(_elsewhere);
    _elsewhere.removeWhere((id) => id <= last);
    if (before == null || fresh.isEmpty) return;
    // A connection can outlast the sleep of the device.
    final hasSlept =
        now.difference(before.time) > times.idle + const Duration(minutes: 1);
    _arrived(isLate || hasSlept ? Arrival.late : Arrival.live, fresh);
  }

  /// What conversations are made of by themselves.
  static const _ofTalks = {
    FolderRole.inbox, FolderRole.sent, FolderRole.archive, //
  };

  /// What the app reads without anybody looking into it.
  static const _readByItself = {
    ..._ofTalks, FolderRole.junk, FolderRole.trash, //
  };

  Future<void> _catchUp(ImapSession session, int folderId) async {
    final role = (await _box.folders(isCounted: false))
        .where((folder) => folder.id == folderId)
        .firstOrNull
        ?.role;
    try {
      await _reader.catchUp(
        session,
        folderId,
        // Of the others the newest portion, and more when somebody scrolls.
        since: _ofTalks.contains(role) ? _since : _now(),
        resyncs: _resyncs,
        isLook: !_readByItself.contains(role),
      );
    } on MailFault catch (fault) {
      if (fault.problem == MailProblem.tooMuch) _resyncs = false;
      rethrow;
    } finally {
      if (!_isClosed) await _noteElsewhere(folderId, role);
    }
  }

  Future<void> _noteElsewhere(int folderId, FolderRole? role) async {
    if (role != FolderRole.junk && role != FolderRole.trash) return;
    final (:mails, last: _) = await _box.storedAfter(
      folderId,
      _lastRound?.mail ?? 0,
    );
    _elsewhere.addAll(mails);
  }

  // Everything else

  Future<void> _work() => _withEnding((ending) async {
    await Future.any([_hasFolders.future, ending.asked]);
    if (_isClosed || ending.isAsked) {
      throw const MailFault(MailProblem.cancelled);
    }
    final session = await _imap(ending);
    _pollAgain(await _queue.resolve(session));
    while (!_isClosed) {
      if (_requests.isNotEmpty) {
        await _requests.removeFirst().run(session);
        if (!session.isOpen) throw const MailFault(MailProblem.lost);
        continue;
      }
      if (await _queue.doNext(session) case final changed?) {
        _pollAgain(changed);
        // A server that does not say where it has put a mail leaves it to the
        // next round. Of the inbox that is the other connection's.
        final inbox = await _folderFor(FolderRole.inbox);
        if (changed.contains(inbox?.id) && (await _box.lost()).isNotEmpty) {
          _inboxSignal.give();
        }
        continue;
      }
      final sought = _sought;
      if (await _pollNext(session)) continue;
      if (await _loadNext(session)) continue;
      // Spam for the first time only now: the words of other mails come first.
      if (await _pollNext(session, isFirstSpam: true)) continue;
      await _giveUp(sought);
      _checkSignal.give();
      var pause = times.sent;
      if (await _box.nextDue(ofSending: false) case final due?) {
        final left = due.difference(_now());
        if (left < pause) pause = left.isNegative ? Duration.zero : left;
      }
      await _workSignal.wait(pause + const Duration(milliseconds: 20));
    }
  });

  final _changedFolders = <int>{};
  void _pollAgain(Set<int> folders) => _changedFolders.addAll(folders);

  /// Runs [work] on the connection for everything, before all that is not asked
  /// for. Fails with the connection.
  Future<T> ask<T>(Future<T> Function(ImapSession session) work) {
    final result = Completer<T>();
    if (_isClosed || _isStopped || _isResting) {
      return Future.error(const MailFault(MailProblem.cancelled));
    }
    _requests.add((
      run: (session) async {
        try {
          result.complete(await work(session));
        } on Object catch (error) {
          result.completeError(error);
        }
      },
      fail: (error) => result.completeError(error),
    ));
    _workSignal.give();
    return result.future;
  }

  /// Reads the folder that has waited longest beyond its time.
  Future<bool> _pollNext(
    ImapSession session, {
    bool isFirstSpam = false,
  }) async {
    final now = _now();
    final folders = await _box.folders(isCounted: false);
    for (final folder in [
      for (final role in _first)
        ...folders.where((folder) => folder.role == role),
      // Those that were looked at once, or where something was put from here.
      for (final folder in folders)
        if (folder.role != FolderRole.inbox &&
            !_first.contains(folder.role) &&
            (folder.uidValidity != null || folder.role == FolderRole.trash))
          folder,
    ]) {
      if (!folder.canOpen) continue;
      final role = folder.role;
      if (role == FolderRole.junk && folder.uidNext == null && !isFirstSpam) {
        continue;
      }
      // The trash matters only for what is put there from now on, here or in
      // another program, until somebody looks there.
      if (role == FolderRole.trash && folder.uidNext == null) {
        await _reader.beginAtEnd(session, folder.id);
        return true;
      }
      final often = role == FolderRole.sent ? times.sent : times.others;
      final before = _polled[folder.id];
      final isChanged = _changedFolders.remove(folder.id);
      if (!isChanged &&
          before != null &&
          now.difference(before) < often &&
          !now.isBefore(before)) {
        continue;
      }
      _polled[folder.id] = now;
      try {
        await _counted(session, folder.id, () => _catchUp(session, folder.id));
      } on MailFault catch (fault) {
        // One that cannot be opened must not hold up all others.
        final canWait =
            role != FolderRole.sent && fault.problem == MailProblem.refused;
        if (!canWait || !session.isOpen) rethrow;
      }
      if (role == FolderRole.sent) {
        _pollAgain(await _queue.resolve(session));
      }
      if (_hasInbox) await _box.forgetLost(now.subtract(times.lost));
      return true;
    }
    return false;
  }

  static const _first = [
    FolderRole.sent, FolderRole.archive, FolderRole.junk, //
  ];

  /// Of spam and of the user's own the list of folders says how much is unread.
  static bool isCounted(FolderRole? role) =>
      role == null || role == FolderRole.junk;

  /// Asks the server how many are unread, unless all of the folder is here.
  Future<void> _count(ImapSession session, MailFolder folder) async {
    if (!isCounted(folder.role) || !folder.canOpen) return;
    if (folder.uidNext != null && !hasOlder(folder.id)) {
      _beyond.remove(folder.id);
      return;
    }
    final int? told;
    try {
      told = await session.unseenIn(folder.path);
    } on MailFault catch (fault) {
      if (fault.problem != MailProblem.refused || !session.isOpen) rethrow;
      return;
    }
    if (told == null) return;
    final here = (await _box.folders())
        .where((one) => one.id == folder.id)
        .firstOrNull;
    if (here == null) return;
    final beyond = max(0, told - here.unread);
    if (_beyond[folder.id] == beyond) return;
    _beyond[folder.id] = beyond;
    _tell();
  }

  /// What [unreadIn] says while a folder is read: what comes was counted by the
  /// server already.
  final _steady = <int, int>{};

  int unreadIn(MailFolder folder) =>
      _steady[folder.id] ??
      folder.unread + (hasOlder(folder.id) ? _beyond[folder.id] ?? 0 : 0);

  /// Runs [read] for a folder, and counts it anew then.
  Future<void> _counted(
    ImapSession session,
    int folderId,
    Future<void> Function() read,
  ) async {
    final folder = await _folder(folderId);
    if (!isCounted(folder.role)) return read();
    _steady[folderId] = unreadIn(folder);
    try {
      await read();
      await _count(session, await _folder(folderId));
    } finally {
      _steady.remove(folderId);
    }
    _tell();
  }

  /// Nobody waits for the numbers of more than these.
  static const _mostCounted = 100;

  /// Learns which folders there are, and how much is unread in them. Others can
  /// have their turn between two of them.
  Future<void> lookForFolders() async {
    await ask((session) async {
      try {
        await _readFolders(session);
      } on AccountException {
        // A list that is not whole. The one from before stays.
      }
    });
    final counted = (await _box.folders())
        .where((folder) => isCounted(folder.role))
        .take(_mostCounted);
    for (final folder in counted) {
      if (_isClosed) return;
      await ask((session) => _count(session, folder));
    }
  }

  /// Reads a folder that somebody looks at, until [fewest] mails of it are here
  /// or all of them. From then on it is followed.
  Future<void> readFolder(int folderId, {required int fewest}) =>
      ask((session) async {
        _polled[folderId] = _now();
        await _counted(session, folderId, () async {
          await _catchUp(session, folderId);
          for (var i = 0; i < 5 && hasOlder(folderId); i++) {
            final folder = await _folder(folderId);
            if (folder.count >= fewest) break;
            await _readOlder(session, folder);
          }
        });
      });

  /// The next older ones of one folder. False if there are none.
  Future<bool> loadOlderIn(int folderId) => ask((session) async {
    final folder = await _folder(folderId);
    var isMore = false;
    await _counted(session, folderId, () async {
      isMore = hasOlder(folderId) && await _readOlder(session, folder);
    });
    return isMore;
  });

  Future<bool> _readOlder(ImapSession session, MailFolder folder) async {
    final isMore = await _reader.readOlder(session, folder.id, isLook: true);
    await _noteElsewhere(folder.id, folder.role);
    return isMore;
  }

  Future<MailFolder> _folder(int id) async =>
      (await _box.folders()).where((folder) => folder.id == id).firstOrNull ??
      (throw const MailException(MailFailure.noFolder));

  /// Loads the newest mail whose text nobody has read yet.
  Future<bool> _loadNext(ImapSession session) async {
    final some = await _box.unreadContents(
      most: _small,
      limit: 1,
      except: _unloadable,
    );
    if (some.isEmpty) return false;
    final mail = some.single;
    try {
      await _load(session, mail.id);
    } on AccountException {
      // Its bytes do not fit to it, or it has gone.
      _unloadable.add(mail.id);
    } on MailException {
      _unloadable.add(mail.id);
    } on MailFault catch (fault) {
      // The connection has ended with it, and would do so for ever.
      if (_isAboutAnswer(fault) && _asksWhole) _unloadable.add(mail.id);
      _learn(fault);
      rethrow;
    }
    return true;
  }

  /// The whole mail, from the vault or from the server.
  Future<Uint8List> source(int mailId) async {
    if (await _stored(mailId) case final bytes?) return bytes;
    Future<Uint8List> load() => ask((session) => _load(session, mailId));
    final hasOtherWay = !_asksWhole;
    Uint8List bytes;
    try {
      bytes = await load();
    } on MailFault catch (fault) {
      _learn(fault);
      if (!hasOtherWay || !_isAboutAnswer(fault)) rethrow;
      bytes = await load();
    }
    _checkSignal.give();
    return bytes;
  }

  static bool _isAboutAnswer(MailFault fault) => const {
    MailProblem.unreadable,
    MailProblem.tooMuch,
    MailProblem.refused,
  }.contains(fault.problem);

  /// A server that is asked for what it does not know can also say nothing.
  void _learn(MailFault fault) {
    if (_isAboutAnswer(fault) || fault.problem == MailProblem.silent) {
      _asksWhole = true;
    }
  }

  Future<Uint8List?> _stored(int mailId) async {
    final raw = await _box.raw(mailId);
    if (raw == null) return null;
    try {
      return await raw.read(0, raw.length);
    } on AccountException catch (error) {
      // It can go at any time to make room.
      if (error.reason != RefusalReason.notFound) rethrow;
      return null;
    }
  }

  Future<Uint8List> _load(ImapSession session, int mailId) async {
    var bytes = await _stored(mailId);
    if (bytes == null) {
      bytes = await _download(session, mailId);
      await _box.saveRaw(mailId, Stream.value(bytes), isSame: true);
    }
    await readContent(_box, mailId, bytes);
    return bytes;
  }

  /// Notes the first words and the files of a mail, and what it says about
  /// orders. That is read by itself, so a mail never loses its view to it.
  static Future<void> readContent(
    MailBox box,
    int mailId,
    Uint8List bytes,
  ) async {
    final viewed = await viewMail(bytes);
    await box.saveContent(
      mailId,
      preview: viewed.view?.preview ?? '',
      words: viewed.view?.words ?? '',
      parts: switch (viewed.mail) {
        final MailContent content => content.parts,
        _ => const [],
      },
      orders: viewed.mayHaveData ? await readOrders(bytes) : const [],
    );
  }

  Future<Uint8List> _download(ImapSession session, int mailId) async {
    final mail = await _box.mail(mailId);
    final head = await _box.head(mailId);
    if (mail == null || head == null) {
      throw const MailException(MailFailure.gone);
    }
    if (mail.size > MailLimits.bytes) {
      throw const MailException(MailFailure.tooLarge);
    }
    final folders = {
      for (final folder in await _box.folders(isCounted: false))
        folder.id: folder,
    };
    // Some servers are a little wrong about the size, none by this much.
    final most = min(MailLimits.bytes, mail.size * 2 + (1 << 20));
    final fitsInOne = mail.size < session.limits.answer ~/ 4 * 3;
    String? wrong;
    for (final place in await _box.placesOf(mailId)) {
      final folder = folders[place.folderId];
      if (folder == null ||
          !await QueueRunner.open(session, folder, place.uidValidity, [
            place.uid,
          ])) {
        continue;
      }
      for (final inParts in [
        if (!_asksWhole || !fitsInOne) true,
        if (fitsInOne) false,
      ]) {
        final bytes = inParts
            ? await _inParts(session, place.uid, most)
            : await session.wholeMail(place.uid);
        if (bytes == null) break;
        // Some servers forget what follows the headers.
        if (bytes.length <= head.length && mail.size > head.length + 2) {
          wrong = 'mail-cut';
        } else if (!await isSameMail(head, bytes)) {
          wrong = 'mail-other';
        } else {
          return bytes;
        }
      }
    }
    throw MailException(
      wrong == null ? MailFailure.gone : MailFailure.unexpected,
      wrong,
    );
  }

  /// The whole of a mail of [folder] that is not stored here. [isFormer] says
  /// whether the account reads from another mailbox than the one it lies in.
  Future<Uint8List> sourceAt(
    MailFolder folder, {
    required int uidValidity,
    required int uid,
    required int size,
    required bool Function() isFormer,
  }) => ask((session) async {
    if (isFormer()) throw const MailException(MailFailure.gone);
    if (size > MailLimits.bytes) {
      throw const MailException(MailFailure.tooLarge);
    }
    if (!await QueueRunner.open(session, folder, uidValidity, [uid])) {
      throw const MailException(MailFailure.gone);
    }
    final bytes = _asksWhole && size < session.limits.answer ~/ 4 * 3
        ? await session.wholeMail(uid)
        : await _inParts(
            session,
            uid,
            min(MailLimits.bytes, size * 2 + (1 << 20)),
          );
    return bytes ?? (throw const MailException(MailFailure.gone));
  });

  /// Null when the mail is gone.
  Future<Uint8List?> _inParts(ImapSession session, int uid, int most) async {
    const portion = 512 << 10;
    final all = BytesBuilder(copy: false);
    while (true) {
      final piece = await session.bytes(
        uid,
        offset: all.length,
        length: portion,
      );
      if (piece == null) return null;
      all.add(piece);
      if (all.length > most) throw const MailException(MailFailure.tooLarge);
      if (piece.length != portion) return all.takeBytes();
    }
  }

  bool hasOlder(int folderId) => _reader.hasOlder(folderId);

  /// Loads a portion of older mails from each folder that has some. False if
  /// none has.
  Future<bool> loadOlder() => ask((session) async {
    var isMore = false;
    for (final role in [
      FolderRole.inbox, FolderRole.sent, FolderRole.archive, //
    ]) {
      final folder = await _folderFor(role);
      if (folder == null || !folder.canOpen) continue;
      // Somebody has looked there, so they are here already.
      if (await _box.looked(folder.id) case final looked
          when looked.isNotEmpty) {
        await _box.showLooked(folder.id, looked);
        isMore = true;
        continue;
      }
      if (!hasOlder(folder.id)) continue;
      if (await _reader.readOlder(session, folder.id)) isMore = true;
    }
    return isMore;
  });

  /// Not on a workplace device: what is older than what is here must not be
  /// there.
  bool get keepsAll => _oldest == null;

  /// Whether the server may have mails that are older than what is here.
  Future<bool> get mayHaveOlder async {
    for (final folder in await _box.folders(isCounted: false)) {
      if (const {
            FolderRole.inbox, FolderRole.sent, FolderRole.archive, //
          }.contains(folder.role) &&
          folder.uidNext != null &&
          (hasOlder(folder.id) ||
              (await _box.looked(folder.id, limit: 1)).isNotEmpty)) {
        return true;
      }
    }
    return false;
  }

  // Sending

  Future<void> _send() async {
    final waiting = await _queue.toSend();
    if (waiting.isEmpty) {
      final due = await _box.nextDue(ofSending: true);
      final left = due?.difference(_now());
      await _sendSignal.wait(
        left == null
            ? null
            : (left.isNegative ? Duration.zero : left) +
                  const Duration(milliseconds: 20),
      );
      return;
    }
    await _withEnding((ending) async {
      _sendEnding = ending;
      if (_sinceEnd == null) await _makeSentFolder();
      final SmtpSession session = await _open(
        (account, password) => _lines.smtp(
          account.outgoing,
          userName: account.outgoingUserName ?? account.userName,
          password: password,
          ending: ending,
        ),
      );
      for (final entry in waiting) {
        if (_isClosed || !session.isOpen) break;
        if (_sinceEnd case final clock? when clock.elapsed > _lastStart) break;
        await _queue.send(session, entry.id);
      }
    }).whenComplete(() => _sendEnding = null);
    _workSignal.give();
  }

  /// The copy of a mail needs a place. Only if the server has none at all.
  Future<void> _makeSentFolder() async {
    if (!_hasFolders.isCompleted || await _folderFor(FolderRole.sent) != null) {
      return;
    }
    try {
      await ask((session) async {
        final inbox = await _folderFor(FolderRole.inbox);
        try {
          await session.createFolder('Sent');
        } on MailFault {
          if (!session.isOpen) rethrow;
          // Some servers want every folder within the inbox.
          await session.createFolder('INBOX${inbox?.delimiter ?? '.'}Sent');
        }
        await _readFolders(session);
      });
    } on Object {
      // The mail matters more. Its copy then stays on this device.
    }
  }

  // Who sent it

  /// Mails have to be looked at again. Without a connection that waits for one:
  /// otherwise no name server would answer.
  void checkAgain() {
    if (_state == MailAccountState.online) _checkSignal.give();
  }

  Future<void> _checkAll() async {
    while (!_isClosed) {
      await _checkSignal.wait();
      await inAnyCase([
        // First who wrote the mails that were not read in time.
        _box.readLate,
        _beforeChecks,
        () => _check.checkDue(isWanted: () => !_isClosed),
      ], isWanted: () => !_isClosed);
    }
  }
}

/// Runs all of [steps], whatever becomes of each: the vault closes, a mail has
/// gone, or there is a fault in the app. Nobody else looks at senders, so nothing
/// may end that, and nothing of an error may reach a log.
@visibleForTesting
Future<void> inAnyCase(
  List<Future<void> Function()> steps, {
  required bool Function() isWanted,
}) async {
  for (final step in steps) {
    if (!isWanted()) return;
    try {
      await step();
    } on Object {
      // The next round tries it again.
    }
  }
}

/// What a screen can say about [fault].
MailFailure failureOf(MailFault fault) => switch (fault.problem) {
  MailProblem.unreachable ||
  MailProblem.silent ||
  MailProblem.lost ||
  MailProblem.cancelled => MailFailure.noConnection,
  MailProblem.notFound => MailFailure.serverNotFound,
  MailProblem.untrusted => MailFailure.badCertificate,
  MailProblem.noEncryption => MailFailure.notEncrypted,
  MailProblem.signInRefused => MailFailure.wrongPassword,
  MailProblem.appPasswordNeeded => MailFailure.appPasswordNeeded,
  MailProblem.imapOff => MailFailure.imapOff,
  MailProblem.recipientRefused => MailFailure.recipientRefused,
  MailProblem.senderRefused => MailFailure.senderRefused,
  MailProblem.refused => switch (fault.code) {
    'LIMIT' || 'INUSE' || '421' => MailFailure.tooManyAttempts,
    _ => MailFailure.refused,
  },
  MailProblem.tooMuch || MailProblem.unreadable => MailFailure.unexpected,
};
