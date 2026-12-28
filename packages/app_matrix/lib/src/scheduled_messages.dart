// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_core/app_core.dart';
import 'package:matrix/matrix.dart';
import 'package:meta/meta.dart';

import 'attachment_event.dart';
import 'chat_abilities.dart';
import 'delayed_events.dart';
import 'delayed_events.dart' as delayed show freeTimes;
import 'matrix_client.dart';
import 'quiet.dart';
import 'scheduled_store.dart';
import 'timeline_attachments.dart' show NewMessage;
import 'untrusted.dart';
import 'whose_name.dart';
import 'whose_picture.dart';

/// Only for tests: the pause between two requests, a clock that nobody can set,
/// and the zone of the device.
typedef ScheduleTiming = ({
  Duration gap,
  Duration Function() elapsed,
  LocalZone zone,
});

/// What another device has scheduled. Only in memory.
final class _Foreign {
  _Foreign(this.id, this.event);

  /// Of this device.
  final String id;
  DelayedEvent event;

  /// Null until it could be read.
  WaitingMessage? message;
}

/// What became of a message that the server had.
enum _Fate {
  /// It is in the chat.
  sent,

  /// The server says that it still has it.
  waiting,

  /// The server says that somebody has cancelled it.
  cancelled,

  /// It is nowhere.
  missing,
}

typedef _Look = ({
  _Fate fate,
  AccountException? problem,
  bool wasEarly,

  /// What the server calls it, if it was [_Fate.sent] and that is known.
  String? sentAs,
});

/// Messages that the server sends later, see [ScheduledMessages].
///
/// ```text
///              PUT leaves        answer           due, and seen in the chat
///   waiting ------------> handing -----> scheduled ---------------> (removed)
///      |  ^                  |             |     |
///      |  |   not there      |     cancel  |     | due, and nowhere
///      |  +------------------+             v     +---------> notSent
///      |  ^                            cancelling
///      |  |  changed                       |  |  |
///      |  +--------------------------------+  |  +-> (removed)
///      |                                      v
///      +--> missed        send now -------> posting --> (a usual message)
///
///   scheduled, cancelling ----- not there before its time ----> gone
/// ```
///
/// What the server refuses becomes notSent as well, and what it sends too soon
/// sentEarly. When the user changes one that is missed, notSent or gone it
/// begins again at waiting, and when they send it at posting. A missed one also
/// begins again if only the clock here was wrong. What is seen in the chat after
/// all is removed. After an hour of answers that say nothing, what is due
/// becomes notSent.
///
/// Two rules keep a message from going out twice. What is about to be asked of
/// the server is written down before, so that nothing is asked again as if for
/// the first time. And a new version goes out only when the former one is gone
/// for sure: the server has cancelled it, or it is neither in its list nor in
/// the chat.
///
/// The files of a message lie under its ID, and go to the server while it is
/// waiting: one after the other, and without holding up any other message. They
/// stay until its row goes, and are then those of the message in the chat.
final class MatrixScheduledMessages implements ScheduledMessages {
  MatrixScheduledMessages(
    this._store, {
    required this._prepare,
    required this._prepareFiles,
    required this._isOnline,
    required this._now,
    this._timing,
  }) {
    _store.onCleared = () {
      if (_uploading case final row? when _store[row.id] == null) {
        _client?.files.stopUpload(row.chatId, row.id);
      }
      _publish();
    };
  }

  /// So long the server gives the same answer to the same request. Synapse
  /// forgets it after half an hour.
  static const _repeatable = Duration(minutes: 10);

  /// A server may take a moment, and its answer comes with a sync.
  static const _untilSure = Duration(minutes: 2);

  /// So long after its time, and after so many tries since, it is told that
  /// nobody knows.
  static const _untilGivenUp = Duration(hours: 1);
  static const _lateTries = 5;

  /// Around its time nobody can tell whether one that is gone was sent.
  static const _aroundTime = Duration(seconds: 30);

  /// Later than this it is not at its time any more.
  static const _exact = Duration(minutes: 1);

  /// How many of other devices are kept that the last list did not have.
  static const _mostUnsure = 50;

  /// How often the list of the server is read while something waits. Nothing
  /// tells what another device has done.
  static const _between = Duration(minutes: 10);

  final ScheduledStore _store;

  /// The content of a new message, see `MatrixTimeline.textForLater`.
  final Future<Map<String, Object?>> Function(
    String chatId,
    String text,
    SendTarget target,
  )
  _prepare;

  /// The same for files, which it stores.
  final Future<List<NewMessage>> Function(
    String chatId,
    List<NewAttachment> files,
    SendTarget target,
  )
  _prepareFiles;
  final bool Function() _isOnline;
  final DateTime Function() _now;
  final ScheduleTiming? _timing;

  MatrixClient? _client;
  DelayedEventsApi? _api;
  final _subscriptions = <StreamSubscription<void>>[];

  /// By what the server calls them.
  final _foreign = <String, _Foreign>{};

  /// When messages of chats go out that are not for this device.
  List<DateTime> _otherTimes = const [];

  /// Messages that this run of the app has handed over. For the others the
  /// server may have been started anew meanwhile.
  final _handedHere = <String>{};

  /// Those that this run of the app began to cancel, and whether a request for
  /// it has left. Of one that began before nobody knows that.
  final _cancelLeft = <String, bool>{};

  /// The one whose files are on their way to the server.
  ScheduledRow? _uploading;
  Future<void> _sending = Future.value();

  /// Those that were scheduled once more because the time was wrong.
  final _retimed = <String>{};

  /// Whoever waits for its answer looks after it.
  final _pauses = <String, ({int failures, int late, Duration until})>{};
  final _locks = <String, Future<void>>{};
  final _stale = <String, List<StaleRecipient>>{};
  final _contents = Expando<MessageContent>();

  static final _watch = Stopwatch()..start();
  Duration _elapsed() => _timing?.elapsed() ?? _watch.elapsed;
  Duration _offsetAt(DateTime time) =>
      (_timing?.zone ?? LocalZone.system).offsetAt(time);

  Duration? _lastRefresh;
  Future<void>? _refreshing;
  Future<void>? _running;
  var _runsAgain = false;
  var _isStopped = true;

  /// Whether this device is about to let go of what it has. Then nothing new is
  /// handed over: the user was told that it is lost.
  var _isEnding = false;

  final _updates = StreamController<List<ScheduledMessage>>.broadcast();
  ScheduleLimits? _shownLimits;

  @override
  late List<ScheduledMessage> all = _messages();

  @override
  Stream<List<ScheduledMessage>> get updates => _updates.stream;

  @override
  ScheduleLimits? get limits => _store.limits;

  @override
  Duration? get clockError => _api?.clockError;

  /// Begins with a session.
  void attach(MatrixClient client) {
    _client = client;
    _isStopped = false;
    _store.owner = (accountId: client.userID!, deviceId: client.deviceID!);
    _api = DelayedEventsApi(
      client,
      now: _now,
      elapsed: _timing?.elapsed,
      gap: _timing?.gap ?? const Duration(seconds: 1),
    );
    _subscriptions
      ..add(client.onSync.stream.listen(_onSync))
      ..add(client.onSyncStatus.stream.listen(_onSyncStatus));
    _publish();
    unawaited(_findStale({for (final row in _store.rows) row.chatId}));
    _run();
  }

  /// Ends with the session. What is not done stays stored.
  Future<void> detach() async {
    _isStopped = true;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    _api?.close();
    if (_uploading case final row?) {
      _client?.files.stopUpload(row.chatId, row.id);
    }
    // What its last answer said is written, unless that takes long.
    await Future.wait([?_running, ..._locks.values])
        .then<void>((_) {}, onError: (_) {})
        .timeout(const Duration(seconds: 2), onTimeout: () {});
    _client = null;
    _api = null;
    _lastRefresh = null;
    _foreign.clear();
    _otherTimes = const [];
    _handedHere.clear();
    _cancelLeft.clear();
    _retimed.clear();
    _pauses.clear();
    _stale.clear();
    _publish();
  }

  void close() => unawaited(_updates.close());

  // What the server tells

  void _onSyncStatus(SyncStatusUpdate update) {
    if (update.status == SyncStatus.finished) {
      // Only now the lists of devices are as the news say.
      final (changed, unsure) = (_changed, _unsure);
      _changed = {};
      _unsure = {};
      if (changed.isNotEmpty) unawaited(_findStale(changed, unsure: unsure));
      _run();
    } else if (update.status == SyncStatus.error) {
      // The next answer is the first one after a connection was lost.
      _lastRefresh = null;
      _pauses.remove(_ofList);
      _run();
    }
  }

  /// Chats whose people or devices have changed since the last look, and those
  /// of which the server has left something out.
  var _changed = <String>{};
  var _unsure = <String>{};

  void _onSync(SyncUpdate update) {
    update.rooms?.join?.forEach((id, room) {
      final events = [...?room.state, ...?room.timeline?.events];
      final hasGap = room.timeline?.limited ?? false;
      if (hasGap) _unsure.add(id);
      if (hasGap || events.any((e) => e.type == EventTypes.RoomMember)) {
        _changed.add(id);
      }
      for (final event in room.timeline?.events ?? const <MatrixEvent>[]) {
        if (event.senderId == _client?.userID) _arrived(id, event);
      }
    });
    if (update.deviceLists?.changed?.isNotEmpty ?? false) {
      _changed.addAll([for (final row in _store.rows) row.chatId]);
    }
    // Perhaps with the key of one that could not be read.
    if (update.toDevice?.isNotEmpty ?? false) unawaited(_readForeign());
  }

  /// One of the user has come. It can be a scheduled one.
  void _arrived(String chatId, MatrixEvent event) {
    final delayId = delayIdOf(event);
    if (delayId == null) return;
    if (_foreign.remove(delayId) != null) _publish();
    for (final row in _store.rows) {
      if (row.chatId == chatId && _isSame(row, event)) {
        unawaited(_note(row.id, event).onError((_, _) {}));
      }
    }
  }

  Future<void> _note(String id, MatrixEvent event) => quietly(
    () => _locked(id, () async {
      final row = _store[id];
      // While it is being cancelled, whoever asked for that finds out.
      if (row?.state
          case RowState.scheduled ||
              RowState.handing ||
              RowState.notSent ||
              RowState.gone) {
        await _wasSent(
          row!,
          wasEarly: _isEarly(row, event),
          sentAs: event.eventId,
        );
      }
    }),
  );

  /// Whether [event] is what became of [row].
  static bool _isSame(ScheduledRow row, MatrixEvent event) {
    final sealed = row.sealed?.content;
    if (sealed == null) return false;
    final delayId = delayIdOf(event);
    final source = event is Event ? event.originalSource ?? event : event;
    final ciphertext = source.content['ciphertext'];
    if (sealed['ciphertext'] is String && ciphertext != null) {
      return ciphertext == sealed['ciphertext'];
    }
    // One that is deleted has nothing left but this.
    if (row.delayId != null) return delayId == row.delayId;
    return delayId != null && _isEqual(source.content, sealed);
  }

  bool _isEarly(ScheduledRow row, MatrixEvent event) =>
      event.originServerTs.isBefore(row.due.subtract(_exact)) &&
      // Another device may have had it sent.
      !(_client?.hasOtherDevices ?? true);

  static bool _isEqual(Object? a, Object? b) => switch ((a, b)) {
    (final Map<Object?, Object?> a, final Map<Object?, Object?> b) =>
      a.length == b.length &&
          a.keys.every((key) => b.containsKey(key) && _isEqual(a[key], b[key])),
    (final List<Object?> a, final List<Object?> b) =>
      a.length == b.length &&
          [for (var i = 0; i < a.length; i++) i]
              .every((i) => _isEqual(a[i], b[i])),
    _ => a == b,
  };

  // The time

  /// By the clock of the server, as far as it is known.
  DateTime _guess() => _now().toUtc().add(clockError ?? Duration.zero);

  /// The same, asked for if necessary. Needs a connection.
  Future<DateTime> _serverTime() async {
    if (_api!.clockError == null) await _api!.support();
    return _guess();
  }

  // The work

  void _run() {
    _publish();
    if (_isStopped) return;
    _runsAgain = true;
    _running ??= quietly(_work).then(
      (_) => _running = null,
      // The database failed, or it was stopped. The next answer tries again.
      onError: (_) => _running = null,
    );
  }

  Future<void> _work() async {
    while (_runsAgain && !_isStopped) {
      _runsAgain = false;
      if (_isOnline() && _isRefreshDue && !_isPaused(_ofList)) {
        await _refresh().onError((_, _) => _pause(_ofList));
      }
      final rows = [..._store.rows]..sort((a, b) => a.due.compareTo(b.due));
      for (final ScheduledRow(:id) in rows) {
        if (_isStopped) return;
        if (_isPaused(id)) continue;
        await _locked(id, () async {
          try {
            while (!_isStopped && await _step(id)) {}
          } catch (_) {
            _pause(id);
          }
        });
      }
    }
  }

  bool get _isRefreshDue {
    final last = _lastRefresh;
    return last == null ||
        _elapsed() - last > _between &&
            (_foreign.isNotEmpty || _store.rows.isNotEmpty);
  }

  bool _isPaused(String id) => switch (_pauses[id]) {
    null => false,
    final pause => _elapsed() < pause.until,
  };

  /// What stands in [_pauses] for the list of the server.
  static const _ofList = '';

  void _pause(String id) {
    final before = _pauses[id];
    final failures = (before?.failures ?? 0) + 1;
    final isLate =
        _store[id]?.due.add(_untilGivenUp).isBefore(_guess()) ?? false;
    _pauses[id] = (
      failures: failures,
      late: (before?.late ?? 0) + (isLate ? 1 : 0),
      until: _elapsed() + waitAfter(failures),
    );
  }

  /// One after the other for each message, whoever asks.
  Future<T> _locked<T>(String id, Future<T> Function() step) async {
    final done = (_locks[id] ?? Future<void>.value()).then((_) => step());
    final end = done.then<void>((_) {}, onError: (_) {});
    _locks[id] = end;
    unawaited(
      end.then((_) {
        if (_locks[id] == end) unawaited(_locks.remove(id));
      }),
    );
    return done;
  }

  Future<ScheduledRow> _save(ScheduledRow row) async {
    if (!await _store.save(row)) {
      throw const AccountException(AccountFailure.wrongState);
    }
    _publish();
    return row;
  }

  /// Its files go too, unless they belong to a message in the chat now, see
  /// [_giveFiles]. If the program ends in between, the next start finds that
  /// they belong to nothing.
  Future<void> _remove(ScheduledRow row, {bool keepsFiles = false}) async {
    await _store.remove(row.id);
    _pauses.remove(row.id);
    _cancelLeft.remove(row.id);
    _stale.remove(row.id);
    _publish();
    if (!keepsFiles && row.hasFiles) {
      await _client?.files.forget(row.chatId, row.id);
    }
  }

  /// The files of [row] are those of the message [sentAs] now, so that nobody
  /// has to load what was sent from here. Before the row goes.
  Future<void> _giveFiles(ScheduledRow row, String? sentAs) async {
    if (sentAs == null || !row.hasFiles) return;
    await _client!.files.markSent(row.chatId, row.id, sentAs);
  }

  /// Brings a message one step further. False if there is nothing more to do
  /// now.
  Future<bool> _step(String id) async {
    final row = _store[id];
    if (row == null || _client == null) return false;
    if ((_pauses[id]?.late ?? 0) >= _lateTries && _isOnline()) {
      return _giveUp(row);
    }
    switch (row.state) {
      case RowState.waiting:
        if (_isEnding) return false;
        if (_isOnline()) return !await _isUploading(row) && await _hand(row);
        // Without a connection the clock here has to do.
        if (_guess().isAfter(row.due.add(_exact)) && _hasFailed) {
          await _save(row.become(RowState.missed));
        }
        return false;
      case RowState.handing:
        return _isOnline() && await _settle(row);
      case RowState.scheduled:
        if (_isOnline() && _isOut(row.chatId)) return _takeOut(row);
        if (!_isOnline() || _guess().isBefore(row.due.add(_untilSure))) {
          return false;
        }
        final now = await _serverTime();
        if (now.isBefore(row.due.add(_untilSure))) return false;
        await _conclude(row);
        return false;
      case RowState.cancelling:
        if (!_isOnline()) return false;
        await _takeBack(row);
        return _store[id]?.state != RowState.cancelling;
      case RowState.posting:
        return _postAgain(row);
      case RowState.missed:
        // The clock here was ahead, and no server could say so.
        if (clockError == null || !_guess().isBefore(row.due)) return false;
        await _save(row.anew());
        return true;
      case RowState.notSent || RowState.gone || RowState.sentEarly:
        return false;
    }
  }

  /// The server answers, but never with what became of [row].
  Future<bool> _giveUp(ScheduledRow row) async {
    _pauses.remove(row.id);
    switch (row.state) {
      case RowState.handing || RowState.scheduled:
        await _fail(row, const AccountException(AccountFailure.unreachable));
      case RowState.cancelling:
        switch (row.next) {
          case null:
            await _remove(row);
          case final next:
            await _keepNext(
              row,
              next,
              RowState.notSent,
              const AccountException(AccountFailure.unreachable),
            );
        }
      case _:
    }
    return false;
  }

  /// [row] is not taken back, but what was to follow stays for the user.
  Future<void> _keepNext(
    ScheduledRow row,
    NextStep next,
    RowState state, [
    AccountException? problem,
  ]) => _save(switch (next) {
    Replace(:final content, :final due, :final offset) => row.become(
      state,
      content: content,
      due: due,
      offset: offset,
      problem: problem,
      isTold: state == RowState.gone,
    ),
    SendNow() => row.become(
      state,
      problem: problem,
      isTold: state == RowState.gone,
    ),
  });

  /// Whether the server could not be reached. Right after the start that is not
  /// known.
  bool get _hasFailed =>
      _client?.onSyncStatus.value?.status == SyncStatus.error;

  Room? _roomOf(String chatId) =>
      switch (_client?.getRoomById(RoomId(chatId))) {
        final room? when room.membership == Membership.join => room,
        _ => null,
      };

  bool _isEncrypted(String chatId) => switch (_roomOf(chatId)) {
    null => false,
    final room => _client!.isEncrypted(room),
  };

  static const _notInChat = AccountException.refused(RefusalReason.notFound);

  /// Whether the user is in [chatId] no more, as the server has said.
  bool _isOut(String chatId) =>
      _client!.prevBatch != null &&
      _roomOf(chatId) == null &&
      (_client!.limits?.allows(chatId) ?? true);

  /// The user is out of the chat of [row]. The server would not send it there,
  /// but if they came back it would, and nobody would expect that any more.
  Future<bool> _takeOut(ScheduledRow row) async {
    if (!await _api!.cancel(row.delayId!)) {
      final look = await _look(row);
      if (look.fate == _Fate.sent) {
        await _wasSent(row, wasEarly: look.wasEarly, sentAs: look.sentAs);
        return false;
      }
    }
    await _fail(row, _notInChat);
    return false;
  }

  /// Whether the files of [row] still have to get to the server. Then they are
  /// sent, one message after the other, and this goes on once they are there.
  /// What speaks against the message is said before that.
  Future<bool> _isUploading(ScheduledRow row) async {
    final client = _client!;
    final room = _roomOf(row.chatId);
    if (!row.hasFiles ||
        room == null ||
        client.hasChangedIdentity(room) ||
        !(await _serverTime()).isBefore(row.due)) {
      return false;
    }
    final isEncrypted = client.isEncrypted(room);
    if (await client.files.isUploaded(
      room,
      row.content,
      isEncrypted: isEncrypted,
    )) {
      return false;
    }
    if (_uploading == null && !_isStopped && !_isEnding) {
      _uploading = row;
      unawaited(_upload(client, room, row, isEncrypted: isEncrypted));
    }
    return true;
  }

  Future<void> _upload(
    MatrixClient client,
    Room room,
    ScheduledRow row, {
    required bool isEncrypted,
  }) async {
    AccountException? problem;
    final sending = client.files.uploadForLater(
      room,
      row.content,
      isEncrypted: isEncrypted,
    );
    _sending = sending.then((_) {}, onError: (_) {});
    try {
      await sending;
    } on AccountException catch (e) {
      problem = e;
    }
    _uploading = null;
    if (_isStopped || _client != client) return;
    if (problem != null) {
      final why = problem;
      await quietly(
        () => _locked(row.id, () async {
          final now = _store[row.id];
          if (now?.state == RowState.waiting &&
              why.failure != AccountFailure.cancelled) {
            await _refused(now!, why);
          }
        }),
      ).onError((_, _) {});
    }
    _run();
  }

  Future<bool> _hand(ScheduledRow row) async {
    final client = _client!;
    if (!(await _serverTime()).isBefore(row.due)) {
      await _save(row.become(RowState.missed));
      return false;
    }
    final room = _roomOf(row.chatId);
    if (room == null) {
      // Before the first answer of the server nobody knows.
      if (client.prevBatch == null) return false;
      await _fail(row, _notInChat);
      return false;
    }
    if (await client.waitsForOther(room, row.content)) return false;
    final SealedMessage sealed;
    Recipients? recipients;
    try {
      // Before, so that nobody is taken for a recipient who came in between.
      if (client.isEncrypted(room)) {
        recipients = await client.recipientsOf(room);
      }
      sealed = await client.sealForLater(room, row.content);
    } catch (e) {
      return _refused(row, AccountException(failureOf(e), reasonOf(e)));
    }
    if (_isEnding) return false;
    final next = await _save(
      row.become(
        RowState.handing,
        sealed: sealed,
        transaction: client.generateUniqueTransactionId(),
        leftAt: _guess(),
        recipients: recipients,
      ),
    );
    return _put(next, room, isFirst: true);
  }

  /// Asks the server to take it. Unless this [isFirst], an earlier request may
  /// still get there, so whatever comes of this one, it is not made anew.
  Future<bool> _put(ScheduledRow row, Room room, {bool isFirst = false}) async {
    var hasLeft = false;
    final HandedOver answer;
    try {
      answer = await _api!.schedule(
        room,
        row.sealed!,
        transaction: row.transaction!,
        time: row.due,
        onLeaving: () {
          hasLeft = true;
          _handedHere.add(row.id);
        },
      );
    } on AccountException catch (e) {
      final isUnsure =
          hasLeft &&
          (e.failure == AccountFailure.unreachable ||
              e.failure == AccountFailure.unexpected);
      if (isFirst && !isUnsure) return _refused(row, e);
      if (e.failure == AccountFailure.refused &&
          e.reason != RefusalReason.timePassed &&
          (limits?.isListed ?? false)) {
        // Neither in the list nor wanted.
        await _fail(row, e);
      } else {
        _pause(row.id);
      }
      return false;
    }
    _pauses.remove(row.id);
    final delayId = answer.delayId;
    if (answer.sentAs != null) {
      await _save(row.become(RowState.sentEarly));
      return false;
    }
    if (_store.rows.any((r) => r.id != row.id && r.delayId == delayId)) {
      // One of the two would be taken for sent with the other.
      _pause(row.id);
      return false;
    }
    final next = await _save(row.become(RowState.scheduled, delayId: delayId));
    unawaited(_findStale({row.chatId}));
    return _setRight(next, answer.off ?? Duration.zero);
  }

  /// If [row] would go out by so much at another time, because a clock was set
  /// or the request took long, it is scheduled once more.
  Future<bool> _setRight(ScheduledRow row, Duration off) async {
    if (off.abs() <= _exact || !_retimed.add(row.id)) return false;
    _cancelLeft[row.id] = false;
    await _save(
      row.become(
        RowState.cancelling,
        next: Replace(row.content, due: row.due, offset: row.offset),
      ),
    );
    return true;
  }

  /// The server surely does not have it, because of [problem].
  Future<bool> _refused(ScheduledRow row, AccountException problem) async {
    if (_store[row.id] == null) return false;
    switch (problem) {
      case AccountException(reason: RefusalReason.timePassed):
        await _save(row.anew(state: RowState.missed));
      case AccountException(failure: AccountFailure.refused)
          // Otherwise the chat was encrypted in this moment, and it is again.
          when row.sealed?.type != EventTypes.Message ||
              !_isEncrypted(row.chatId):
        await _fail(row.anew(), problem);
      case _:
        // It goes on once that is over. Until then it stands there why.
        await _save(row.anew(problem: _isStopped ? null : problem));
        _pause(row.id);
    }
    return false;
  }

  Future<void> _fail(ScheduledRow row, AccountException? problem) =>
      _save(row.become(RowState.notSent, problem: problem));

  /// Finds out whether the server has a message that it was asked to take.
  Future<bool> _settle(ScheduledRow row) async {
    final now = await _serverTime();
    final isListed = limits?.isListed ?? false;
    if (isListed) {
      final (:events, :isComplete, gone: _) = await _list();
      if (await _findIn(events, row) case final found?) {
        return _setRight(
          await _save(row.become(RowState.scheduled, delayId: found.id)),
          found.time.difference(row.due),
        );
      }
      if (!isComplete && now.isBefore(row.due.add(_untilSure))) {
        _pause(row.id);
        return false;
      }
    }
    if (!now.isBefore(row.due)) {
      if (now.isBefore(row.due.add(_untilSure))) return false;
      await _conclude(row);
      return false;
    }
    final room = _roomOf(row.chatId);
    final age = now.difference(row.leftAt!);
    final isRepeatable =
        !age.isNegative &&
        age < _repeatable &&
        (isListed || _handedHere.contains(row.id));
    if (isRepeatable && room != null) return _put(row, room);
    if (!isListed) return false;
    // It may have been here and gone again: another device can have sent it, or
    // cancelled it. So it does not go there once more without the user.
    final look = await _look(row);
    look.fate == _Fate.sent
        ? await _wasSent(row, wasEarly: look.wasEarly, sentAs: look.sentAs)
        : await _fail(row, const AccountException(AccountFailure.unreachable));
    return false;
  }

  /// The one of [events] that is [row], and cancels what is there twice: a
  /// server can have taken two requests for different ones.
  Future<DelayedEvent?> _findIn(
    List<DelayedEvent> events,
    ScheduledRow row,
  ) async {
    final sealed = row.sealed!;
    final ciphertext = sealed.content['ciphertext'];
    bool fits(DelayedEvent event) {
      final content = event.content;
      if (content == null ||
          !event.isMessage ||
          event.roomId != row.chatId ||
          event.type != sealed.type ||
          _store.rows.any((r) => r.id != row.id && r.delayId == event.id)) {
        return false;
      }
      if (ciphertext != null) return content['ciphertext'] == ciphertext;
      // The same words can wait there for another time as well. A request that
      // took long makes it later, because it says only for how long to wait.
      final late = event.time.difference(row.due);
      return _isEqual(content, sealed.content) &&
          late >= -_exact &&
          late <= _exact + _repeatable;
    }

    Duration off(DelayedEvent event) => event.time.difference(row.due).abs();
    final same = events.where(fits).toList()
      ..sort((a, b) => off(a).compareTo(off(b)));
    // Of plain ones the other can be a message of its own.
    if (ciphertext != null) {
      for (final other in same.skip(1)) {
        await _api!.cancel(other.id);
      }
    }
    return same.firstOrNull;
  }

  /// Its time is over for so long that it has to be known.
  Future<void> _conclude(ScheduledRow row) async {
    final look = await _look(row);
    switch (look.fate) {
      case _Fate.sent:
        await _wasSent(row, wasEarly: look.wasEarly, sentAs: look.sentAs);
      case _Fate.waiting:
        _pause(row.id);
      case _Fate.cancelled:
        await _remove(row);
      case _Fate.missing:
        await _fail(row, look.problem);
    }
  }

  Future<void> _wasSent(
    ScheduledRow row, {
    required String? sentAs,
    bool wasEarly = false,
  }) async {
    await _giveFiles(row, sentAs);
    await (wasEarly ? _save(row.become(RowState.sentEarly)) : _remove(row));
  }

  /// What became of [row]. Asks the server until it is known.
  Future<_Look> _look(ScheduledRow row) async {
    _Look found(MatrixEvent event) => (
      fate: _Fate.sent,
      problem: null,
      wasEarly: _isEarly(row, event),
      sentAs: event.eventId,
    );
    final client = _client!;
    final room = client.getRoomById(RoomId(row.chatId));
    if (row.delayId case final delayId?) {
      final event = room == null
          ? null
          : await client.store.sentLater(room, delayId);
      if (event != null && _isSame(row, event)) return found(event);
      if (await _find(delayId) case final event?) {
        final end = event.end;
        final refusal = end?.refusal;
        return (
          fate: end == null
              ? _Fate.waiting
              : end.sentAs != null
              ? _Fate.sent
              : refusal != null
              ? _Fate.missing
              : _Fate.cancelled,
          problem: refusal == null
              ? null
              : AccountException(AccountFailure.refused, refusal.reason),
          wasEarly: false,
          sentAs: end?.sentAs,
        );
      }
    }
    const gone = (
      fate: _Fate.missing,
      problem: _notInChat,
      wasEarly: false,
      sentAs: null,
    );
    // On a workplace device nothing is asked about a chat that has ended.
    if (!(client.limits?.allows(row.chatId) ?? true)) return gone;
    // A deleted message says only there which one it was.
    final since = (row.leftAt ?? row.due).subtract(const Duration(minutes: 5));
    try {
      await for (final page in client.ownEvents(row.chatId, since)) {
        for (final event in page) {
          if (_isSame(row, event)) return found(event);
        }
      }
    } on Exception catch (e) {
      if (failureOf(e) != AccountFailure.refused) rethrow;
      // The user was never there, as far as the server says.
      if (_roomOf(row.chatId) == null) return gone;
    }
    return (fate: _Fate.missing, problem: null, wasEarly: false, sentAs: null);
  }

  Future<DelayedEvent?> _find(String delayId) async {
    try {
      return await _api!.find(delayId);
    } on AccountException catch (e) {
      // The server has given this up altogether.
      if (e.reason == RefusalReason.notSupported) return null;
      rethrow;
    }
  }

  // Taking back

  /// Has the server cancel [row], and then does what [ScheduledRow.next] says.
  /// Fails with [AccountFailure.wrongState] if somebody was faster. With
  /// [isAsked] the user waits for it.
  Future<void> _takeBack(ScheduledRow row, {bool isAsked = false}) async {
    if (row.delayId == null) return _takeBackUnknown(row);
    const isLate = AccountException(AccountFailure.wrongState);
    if (isAsked) _cancelLeft.putIfAbsent(row.id, () => false);
    // After a restart nobody knows whether the server was asked before.
    final mayBeOurs = _cancelLeft[row.id] ?? true;
    if (row.next case final next? when !mayBeOurs && _api!.keepsEnds) {
      // Whoever cancels it second gets the same answer as the first one.
      final event = await _find(row.delayId!);
      if (event?.end case (sentAs: null, refusal: null)) {
        await _keepNext(row, next, RowState.gone);
        if (isAsked) throw isLate;
        return;
      }
    }
    if (await _api!.cancel(
      row.delayId!,
      onLeaving: () => _cancelLeft[row.id] = true,
    )) {
      return _afterCancelling(row);
    }
    var look = await _look(row);
    // At its time it can be on its way into the chat.
    for (
      var wait = 1;
      wait <= 4 && look.fate == _Fate.missing && _isAroundTime(row);
      wait *= 2
    ) {
      await Future<void>.delayed(
        (_timing?.gap ?? const Duration(seconds: 1)) * wait,
      );
      if (_isStopped) throw const AccountException(AccountFailure.wrongState);
      look = await _look(row);
    }
    switch (look.fate) {
      case _Fate.sent:
        await _wentOutBefore(row, look.sentAs, isAsked: isAsked);
        if (isAsked) throw isLate;
      case _Fate.waiting:
        _pause(row.id);
        if (isAsked) throw const AccountException(AccountFailure.unreachable);
      case _Fate.cancelled || _Fate.missing:
        final isSettled =
            row.next == null ||
            look.fate == _Fate.cancelled ||
            _guess().isBefore(row.due.subtract(_aroundTime)) ||
            !_guess().isBefore(row.due.add(_untilSure));
        if (!isSettled) {
          // It can still come. Then the new one must not go out as well.
          _pause(row.id);
          if (isAsked) throw const AccountException(AccountFailure.unreachable);
          return;
        }
        if (row.next case final next?
            when !mayBeOurs &&
                _guess().isBefore(row.due.subtract(_aroundTime))) {
          // Another device has cancelled it, and that counts.
          await _keepNext(row, next, RowState.gone);
          if (isAsked) throw isLate;
          return;
        }
        await _afterCancelling(row);
    }
  }

  bool _isAroundTime(ScheduledRow row) =>
      _guess().difference(row.due).abs() <= _aroundTime;

  /// The server never said that it has it. It is watched for as long as the
  /// request can still arrive.
  Future<void> _takeBackUnknown(ScheduledRow row) async {
    var isComplete = false;
    if (limits?.isListed ?? false) {
      final list = await _list();
      isComplete = list.isComplete;
      if (await _findIn(list.events, row) case final found?) {
        return _takeBack(
          await _save(row.become(RowState.cancelling, delayId: found.id)),
        );
      }
    }
    final now = await _serverTime();
    final age = now.difference(row.leftAt!);
    if (isComplete && (age.isNegative || age >= _repeatable) ||
        now.isAfter(row.due.add(_untilSure))) {
      return _remove(row);
    }
    _pause(row.id);
  }

  Future<void> _afterCancelling(ScheduledRow row) async {
    _cancelLeft.remove(row.id);
    switch (row.next) {
      case null:
        await _remove(row);
      case Replace(:final content, :final due, :final offset):
        await _save(row.anew(content: content, due: due, offset: offset));
      case SendNow():
        await _post(row);
    }
  }

  /// The former version is in the chat already.
  Future<void> _wentOutBefore(
    ScheduledRow row,
    String? sentAs, {
    required bool isAsked,
  }) => switch (row.next) {
    // Whoever has just changed it still has the new words.
    Replace(:final content, :final due, :final offset) when !isAsked =>
      _isEqual(content, row.content)
          ? _wasSent(
              row.become(row.state, due: due, offset: offset),
              wasEarly: true,
              sentAs: sentAs,
            )
          // The files stay with the change, which can still be sent as a
          // message of its own.
          : _save(
              row
                  .anew(content: content, due: due, offset: offset)
                  .become(RowState.notSent, isChangeLost: true),
            ),
    _ => _wasSent(row, sentAs: sentAs),
  };

  // As a usual message

  /// Puts it among the usual messages, which are sent once and also later. What
  /// is wrong with one is told there.
  Future<void> _post(ScheduledRow row) async {
    final client = _client!;
    final room = _roomOf(row.chatId);
    if (room == null) return _fail(row.anew(), _notInChat);
    // The usual queue sends its files itself, if they are not there yet.
    if (_uploading?.id == row.id) {
      client.files.stopUpload(row.chatId, row.id);
      await _sending;
    }
    final next = await _save(
      row.anew(
        state: RowState.posting,
        // Its files lie under its own ID, which no request had before.
        transaction: row.hasFiles
            ? row.id
            : client.generateUniqueTransactionId(),
        leftAt: _guess(),
      ),
    );
    await client.post(room, next.content, id: next.transaction);
    await _remove(next, keepsFiles: true);
  }

  /// After an end of the program in between.
  Future<bool> _postAgain(ScheduledRow row) async {
    final client = _client!;
    final room = _roomOf(row.chatId);
    final id = row.transaction!;
    if (room == null) {
      if (client.prevBatch != null) await _fail(row, _notInChat);
      return false;
    }
    if (await client.sentIdOf(room, id) != null ||
        await client.store.getEventById(EventId(id), room) != null) {
      await _remove(row, keepsFiles: true);
      return false;
    }
    // It can have been sent and be gone here since.
    if (!_isOnline()) return false;
    final since = row.leftAt!.subtract(const Duration(minutes: 5));
    await for (final page in client.ownEvents(row.chatId, since)) {
      for (final event in page) {
        if (event.unsigned?['transaction_id'] != id) continue;
        await _giveFiles(row, event.eventId);
        await _remove(row);
        return false;
      }
    }
    await client.post(room, row.content, id: id);
    await _remove(row, keepsFiles: true);
    return false;
  }

  // The list of the server

  /// Reads the list, and notes what others have scheduled. The own ones that it
  /// does not have any more are [gone], by their ID with that of the server.
  Future<
    ({List<DelayedEvent> events, bool isComplete, Map<String, String> gone})
  >
  _list() async {
    // Only of these it can say that.
    final known = {
      for (final row in _store.rows)
        if (row.state == RowState.scheduled) row.id: row.delayId!,
    };
    final list = await _api!.list();
    if (_isStopped) throw const AccountException(AccountFailure.wrongState);
    _otherTimes = list.otherTimes;
    // One that was given up here and shows up all the same is named like those
    // of other devices, so that it can be cancelled.
    final rows = [
      for (final row in _store.rows)
        if (!_isOver(row)) row,
    ];
    final own = {for (final row in rows) ?row.delayId};
    final there = <String>{};
    for (final event in list.events) {
      there.add(event.id);
      if (!event.isMessage || own.contains(event.id)) continue;
      if (rows.any((row) => _isRow(row, event))) continue;
      final before = _foreign[event.id];
      before == null
          ? _foreign[event.id] = _Foreign(
              _client!.generateUniqueTransactionId(),
              event,
            )
          : before.event = event;
    }
    // One that is only missing in a list with gaps can still wait, but there
    // cannot be more and more of them.
    if (list.isComplete || _foreign.length > list.events.length + _mostUnsure) {
      _foreign.removeWhere((id, _) => !there.contains(id));
    }
    await _readForeign();
    return (
      events: list.events,
      isComplete: list.isComplete,
      gone: {
        if (list.isComplete)
          for (final MapEntry(key: id, value: delayId) in known.entries)
            if (!there.contains(delayId)) id: delayId,
      },
    );
  }

  /// Whether [event] is one of which the server has not told its ID, or a
  /// second one for the same message.
  static bool _isRow(ScheduledRow row, DelayedEvent event) =>
      row.chatId == event.roomId &&
      row.sealed != null &&
      (row.delayId == null || row.sealed!.type == EventTypes.Encrypted) &&
      _isEqual(row.sealed!.content, event.content);

  Future<void> _readForeign() async {
    var hasNew = false;
    for (final foreign in [..._foreign.values]) {
      if (foreign.message != null) continue;
      final api = _api;
      if (api == null) return;
      try {
        foreign.message = await api.read(foreign.event);
      } on AccountException {
        continue;
      }
      hasNew |= foreign.message != null;
    }
    if (hasNew) _publish();
  }

  @override
  Future<void> refresh() => quietly(() async {
    _requireOnline();
    await _refresh();
    _run();
  });

  Future<void> _refresh() async {
    await (_refreshing ??= _readServer().whenComplete(
      () => _refreshing = null,
    ));
  }

  Future<void> _readServer() async {
    final support = await _api!.support();
    if (_isStopped) return;
    await _store.setLimits(
      support == null
          ? null
          : ScheduleLimits(
              longest: support.longest,
              most: support.most,
              isListed: support.isListed,
            ),
    );
    if (support == null) {
      _foreign.clear();
      _otherTimes = const [];
    } else if (support.isListed) {
      final list = await _list();
      for (final MapEntry(key: id, value: delayId) in list.gone.entries) {
        await _locked(id, () => _vanished(id, delayId));
      }
      await _dropSecond(list.events);
    } else {
      for (final ScheduledRow(:id, :delayId) in [..._store.rows]) {
        if (_isStopped) return;
        if (delayId != null) await _locked(id, () => _vanished(id, delayId));
      }
    }
    _lastRefresh = _elapsed();
    _publish();
    unawaited(_findStale({for (final row in _store.rows) row.chatId}));
  }

  /// A server that was started anew can have taken the same request twice.
  Future<void> _dropSecond(List<DelayedEvent> events) async {
    for (final row in [..._store.rows]) {
      if (row.state != RowState.scheduled ||
          !events.any((e) => e.id == row.delayId)) {
        continue;
      }
      for (final event in events) {
        if (event.id != row.delayId && _isRow(row, event)) {
          await _api!.cancel(event.id);
        }
      }
    }
  }

  /// The server may not have this one any more, although its time is to come.
  Future<void> _vanished(String id, String delayId) async {
    final row = _store[id];
    if (row == null ||
        row.state != RowState.scheduled ||
        row.delayId != delayId ||
        !_guess().isBefore(row.due.subtract(_aroundTime))) {
      return;
    }
    final look = await _look(row);
    switch (look.fate) {
      case _Fate.waiting:
        break;
      case _Fate.sent:
        await _wasSent(row, wasEarly: look.wasEarly, sentAs: look.sentAs);
      case _Fate.cancelled:
        await _remove(row);
      case _Fate.missing:
        // Where another device can have cancelled it, nobody can tell whether it
        // did or the server has lost it. So it says that, without a notice.
        await (look.problem != null || !_client!.hasOtherDevices
            ? _fail(row, look.problem)
            : _isTakenOver(row)
            ? _remove(row)
            : _save(row.become(RowState.gone, isTold: true)));
    }
  }

  /// Whether another device has scheduled something in the same chat since, and
  /// that is still there. So the server has lost nothing: whoever lost [row]
  /// would have lost the later one as well. Most often it is [row] with a
  /// change.
  bool _isTakenOver(ScheduledRow row) => _foreign.values.any(
    (foreign) =>
        foreign.event.roomId == row.chatId &&
        foreign.event.since.isAfter(row.leftAt!) &&
        _isOurs(foreign),
  );

  // Who can read it

  Future<void> _findStale(
    Set<String> chats, {
    Set<String> unsure = const {},
  }) async {
    for (final chatId in chats) {
      final client = _client;
      final room = _roomOf(chatId);
      if (client == null || room == null || !client.isEncrypted(room)) continue;
      final rows = [
        for (final row in _store.rows)
          if (row.chatId == chatId && row.recipients != null) row,
      ];
      if (rows.isEmpty) continue;
      try {
        final now = await quietly(
          () => client.recipientsOf(room, isSure: unsure.contains(chatId)),
        );
        if (_client != client) return;
        for (final row in rows) {
          _stale[row.id] = _compare(client, room, row.recipients!, now);
        }
      } on AccountException {
        continue; // With the next news.
      }
    }
    if (!_isStopped) _publish();
  }

  static List<StaleRecipient> _compare(
    MatrixClient client,
    Room room,
    Recipients then,
    Recipients now,
  ) {
    StaleReason? reason(String id) {
      final (before, after) = (then[id], now[id]);
      if (after == null) return StaleReason.left;
      if (before == null) return StaleReason.joined;
      if (client.changedIdentityOf(id) != null ||
          before.identity != null && before.identity != after.identity) {
        return StaleReason.identityChanged;
      }
      return before.devices.containsAll(after.devices)
          ? null
          : StaleReason.newDevice;
    }

    final own = client.userID!;
    return [
      if (client.changedIdentityOf(own) != null)
        StaleRecipient(
          client.personIn(room, own, pictureId: client.pictureIn(room, own)),
          StaleReason.identityChanged,
        ),
      for (final id in {...then.keys, ...now.keys}.toList()..sort())
        if (reason(id) case final reason?)
          StaleRecipient(
            client.personIn(room, id, pictureId: client.pictureIn(room, id)),
            reason,
          ),
    ];
  }

  // What the user wants

  void _requireOpen() {
    if (_isStopped || _client == null) {
      throw const AccountException(AccountFailure.wrongState);
    }
  }

  void _requireOnline() {
    _requireOpen();
    if (!_isOnline()) throw const AccountException(AccountFailure.offline);
  }

  Room _requireRoom(String chatId) {
    final room = _roomOf(chatId) ?? (throw _notInChat);
    if (!room.canSendDefaultMessages) {
      throw const AccountException.refused(RefusalReason.notAllowed);
    }
    if (_client!.hasChangedIdentity(room)) {
      throw const AccountException(AccountFailure.identityChanged);
    }
    return room;
  }

  @override
  List<DateTime> freeTimes(DateTime wish, {int count = 1}) =>
      _freeTimes(wish, count: count);

  List<DateTime> _freeTimes(DateTime wish, {int count = 1, String? but}) =>
      delayed.freeTimes(wish, [
        for (final row in _store.rows)
          if (row.id != but)
            if (row.next case Replace(:final due))
              due
            else if (row.state == RowState.waiting ||
                row.state == RowState.handing ||
                row.state == RowState.scheduled)
              row.due,
        for (final foreign in _foreign.values)
          if (foreign.id != but) foreign.event.time,
        ..._otherTimes,
      ], count: count);

  /// [time] in its place among the others of the same minute.
  /// With [count] it is the first of so many that belong together.
  DateTime _requireTime(
    DateTime time,
    ScheduleLimits limits, {
    String? but,
    int count = 1,
  }) {
    // The clocks of servers tell no more than milliseconds.
    final wish = DateTime.fromMillisecondsSinceEpoch(
      time.millisecondsSinceEpoch,
      isUtc: true,
    );
    final now = _guess();
    if (!wish.isAfter(now)) {
      throw const AccountException.refused(RefusalReason.timePassed);
    }
    if (wish.isAfter(now.add(limits.longest))) {
      throw const AccountException.refused(RefusalReason.invalidInput);
    }
    final free = _freeTimes(wish, but: but, count: count).first;
    if (free.difference(wish) >= _exact) {
      throw const AccountException.refused(RefusalReason.timeTaken);
    }
    return free;
  }

  @override
  Future<String> add(
    String chatId,
    DateTime time,
    String text, {
    SendTarget target = SendTarget.main,
  }) => quietly(() async {
    _requireOpen();
    final client = _client!;
    if (limits == null) {
      throw const AccountException.refused(RefusalReason.notSupported);
    }
    _requireRoom(chatId);
    if (text.trim().isEmpty) {
      throw const AccountException.refused(RefusalReason.invalidInput);
    }
    _requireTimes(time);
    final content = await _prepare(chatId, text, target);
    final id = client.generateUniqueTransactionId();
    await _addAll(chatId, time, [(id: id, content: content)], target);
    return id;
  });

  @override
  Future<List<String>> addFiles(
    String chatId,
    DateTime time,
    List<NewAttachment> files, {
    SendTarget target = SendTarget.main,
  }) => quietly(() async {
    _requireOpen();
    final client = _client!;
    if (limits == null) {
      throw const AccountException.refused(RefusalReason.notSupported);
    }
    _requireRoom(chatId);
    if (files.isEmpty) {
      throw const AccountException.refused(RefusalReason.invalidInput);
    }
    // Before anything is stored, which can take a while.
    _requireTimes(time, count: files.length);
    final messages = await _prepareFiles(chatId, files, target);
    try {
      await _addAll(chatId, time, messages, target);
    } catch (_) {
      for (final (:id, content: _) in messages) {
        await client.files.forget(chatId, id).onError((_, _) {});
      }
      rethrow;
    }
    return [for (final (:id, content: _) in messages) id];
  });

  /// Stores all [messages] that go out from [time] on, or none.
  Future<void> _addAll(
    String chatId,
    DateTime time,
    List<NewMessage> messages,
    SendTarget target,
  ) async {
    _requireOpen();
    // Without a pause from here on, so that two at once see each other.
    final room = _requireRoom(chatId);
    if (messages.any((m) => _client!.isTooLongForLater(room, m.content))) {
      throw const AccountException.refused(RefusalReason.tooLong);
    }
    final times = _requireTimes(time, count: messages.length);
    await _store.add([
      for (final (i, (:id, :content)) in messages.indexed)
        ScheduledRow(
          id: id,
          chatId: chatId,
          state: RowState.waiting,
          due: times[i],
          offset: _offsetAt(times[i]),
          content: content,
          target: i == 0 ? target : target.withoutAnswer,
        ),
    ]);
    _run();
  }

  /// When [count] new messages go out, from [time] on. Fails if the server does
  /// not take that many, or not then.
  List<DateTime> _requireTimes(DateTime time, {int count = 1}) {
    final limits = this.limits;
    if (limits == null) {
      throw const AccountException.refused(RefusalReason.notSupported);
    }
    final first = _requireTime(time, limits, count: count);
    final times = _freeTimes(first, count: count);
    if (times.last.isAfter(_guess().add(limits.longest))) {
      throw const AccountException.refused(RefusalReason.invalidInput);
    }
    final waiting = _store.rows.where((row) => !_isOver(row)).length;
    if (waiting + _foreign.length + _otherTimes.length + count > limits.most) {
      throw const AccountException.refused(RefusalReason.tooManyWaiting);
    }
    return times;
  }

  static bool _isOver(ScheduledRow row) => const {
    RowState.missed,
    RowState.notSent,
    RowState.gone,
    RowState.sentEarly,
    RowState.posting,
  }.contains(row.state);

  /// The message [id], which becomes one of this device if another one has
  /// scheduled it. Then [act] goes on with it.
  Future<T> _with<T>(String id, Future<T> Function(ScheduledRow row) act) =>
      quietly(() {
        _requireOpen();
        return _locked(id, () async {
          _requireOpen();
          final row = _store[id];
          if (row != null) return act(row);
          final foreign = _foreignOf(id);
          if (foreign == null) {
            throw const AccountException(AccountFailure.wrongState);
          }
          _requireOnline();
          final adopted = await _adopt(foreign);
          try {
            return await act(adopted);
          } finally {
            // Nothing was done to it, so it is still of the other device.
            if (identical(_store[id], adopted)) {
              await _store.remove(id);
              _foreign[foreign.event.id] = foreign;
            }
          }
        });
      }).whenComplete(_run);

  _Foreign? _foreignOf(String id) =>
      _foreign.values.where((f) => f.id == id).firstOrNull;

  bool _isOurs(_Foreign foreign) {
    final room = _client?.getRoomById(RoomId(foreign.event.roomId));
    return room != null &&
        foreign.message != null &&
        (foreign.message!.protection == Protection.confirmed ||
            !_client!.isEncrypted(room));
  }

  /// What is done to it now has to survive the end of the program.
  Future<ScheduledRow> _adopt(_Foreign foreign) async {
    if (!_isOurs(foreign)) {
      throw const AccountException.refused(RefusalReason.notAllowed);
    }
    final DelayedEvent(:id, :roomId, :type, :time, :since) = foreign.event;
    final content = foreign.message!.content;
    final target = _targetIn(content);
    final row = ScheduledRow(
      id: foreign.id,
      chatId: roomId,
      state: RowState.scheduled,
      due: time,
      offset: _offsetAt(time),
      content: content,
      target: target,
      delayId: id,
      sealed: (type: type, content: foreign.event.content!),
      leftAt: since,
    );
    await _store.add([row]);
    _foreign.remove(id);
    return row;
  }

  static SendTarget _targetIn(Map<String, Object?> content) {
    final relation = content.tryGetMap<String, Object?>('m.relates_to');
    if (relation == null) return SendTarget.main;
    final answered = relation.tryGetMap<String, Object?>('m.in_reply_to');
    final root = relation['event_id'];
    return SendTarget(
      threadId:
          relation['rel_type'] == RelationshipTypes.thread && root is String
          ? root
          : null,
      replyTo: relation['is_falling_back'] == true
          ? null
          : switch (answered?['event_id']) {
              final String id => id,
              _ => null,
            },
    );
  }

  @override
  Future<void> change(String id, {String? text, DateTime? time}) => _with(id, (
    row,
  ) async {
    const notNow = AccountException(AccountFailure.wrongState);
    final limits = this.limits;
    if (limits == null) {
      throw const AccountException.refused(RefusalReason.notSupported);
    }
    final isFile = hasAttachment(row.content);
    if (text != null && !isFile && !_isText(row.content)) {
      throw const AccountException.refused(RefusalReason.notSupported);
    }
    if (text != null && !isFile && text.trim().isEmpty) {
      throw const AccountException.refused(RefusalReason.invalidInput);
    }
    final room = _requireRoom(row.chatId);
    _requireOwnFile(room, row);
    if (text != null) _requireTaken(room, row.content, text);
    final content = text == null
        ? row.content
        : isFile
        ? withCaption(row.content, text)
        : _withText(row.content, text);
    if (_client!.isTooLongForLater(room, content)) {
      throw const AccountException.refused(RefusalReason.tooLong);
    }
    final isAtServer = row.state == RowState.scheduled;
    if (isAtServer) {
      _requireOnline();
      if (_guess().isAfter(row.due.subtract(ScheduledMessages.leastToChange))) {
        throw notNow;
      }
    }
    final due = time == null && row.due.isAfter(_guess())
        ? row.due
        : _requireTime(time ?? row.due, limits, but: id);
    final offset = time == null ? row.offset : _offsetAt(time);
    _retimed.remove(id);
    switch (row.state) {
      case RowState.waiting:
        await _save(row.anew(content: content, due: due, offset: offset));
      case RowState.missed || RowState.notSent || RowState.gone:
        await _requireGone(row);
        await _save(row.anew(content: content, due: due, offset: offset));
      case RowState.scheduled:
        final next = await _save(
          row.become(
            RowState.cancelling,
            next: Replace(content, due: due, offset: offset),
          ),
        );
        await _takeBackNow(next);
      case RowState.handing ||
          RowState.cancelling ||
          RowState.posting ||
          RowState.sentEarly:
        throw notNow;
    }
  });

  /// One that another device has scheduled before the chat was encrypted names a
  /// file that the server can read, and only that device has the file.
  void _requireOwnFile(Room room, ScheduledRow row) {
    if (_client!.isEncrypted(room) && hasPlainFile(row.content)) {
      throw const AccountException.refused(RefusalReason.notSupported);
    }
  }

  /// Whether the service behind the chat takes [text], also below the file of
  /// [content].
  void _requireTaken(Room room, Map<String, Object?> content, String text) {
    final abilities = RoomAbilities(_client!, room).now;
    final file = attachmentIn(content, isChatEncrypted: false);
    final isTaken = file == null
        ? abilities.excessOf(text) == 0
        : !abilities
              .planFor(
                FileUse.of(file.kind),
                type: file.type,
                size: file.size,
                duration: file.duration,
                caption: text.trim(),
              )
              .isCaptionApart;
    if (!isTaken) throw const AccountException.refused(RefusalReason.tooLong);
  }

  static bool _isText(Map<String, Object?> content) =>
      content['msgtype'] == MessageTypes.Text && !hasAttachment(content);

  /// Everything else in [content] is about the message and not about its words.
  static Map<String, Object?> _withText(
    Map<String, Object?> content,
    String text,
  ) => {
    'msgtype': MessageTypes.Text,
    'body': text,
    for (final key in const ['m.mentions', 'm.relates_to']) key: ?content[key],
  };

  /// Asks the server at once. If it says no, everything stays as it was.
  Future<void> _takeBackNow(ScheduledRow row) async {
    final wasAsked = _cancelLeft[row.id] ?? false;
    try {
      await _takeBack(row, isAsked: true);
    } on AccountException catch (e) {
      final now = _store[row.id];
      if (!wasAsked &&
          now?.state == RowState.cancelling &&
          (e.failure == AccountFailure.refused ||
              e.failure == AccountFailure.tooManyAttempts)) {
        _cancelLeft.remove(row.id);
        await _save(now!.become(RowState.scheduled));
      }
      rethrow;
    }
  }

  /// One that did not go out can still be on its way, if a server takes very
  /// long.
  Future<void> _requireGone(ScheduledRow row) async {
    if (row.sealed == null || row.isChangeLost) return;
    _requireOnline();
    var last = row;
    if (limits?.isListed ?? false) {
      final list = await _list();
      if (await _findIn(list.events, row) case final found?) {
        last = await _save(
          row.become(row.state, delayId: found.id, problem: row.problem),
        );
      }
    }
    // The server may still have it, whatever it said of its time.
    if (last.delayId case final delayId?) {
      final wasThere = await _api!.cancel(delayId);
      if (_foreign.remove(delayId) != null) _publish();
      if (wasThere) return;
    }
    final look = await _look(last);
    switch (look.fate) {
      case _Fate.sent:
        await _wasSent(last, sentAs: look.sentAs);
      case _Fate.waiting:
        await _save(last.become(RowState.scheduled));
      case _Fate.cancelled || _Fate.missing:
        return;
    }
    throw const AccountException(AccountFailure.wrongState);
  }

  @override
  Future<void> sendNow(String id) => _with(id, (row) async {
    _requireOwnFile(_requireRoom(row.chatId), row);
    switch (row.state) {
      case RowState.waiting:
        await _post(row);
      case RowState.missed || RowState.notSent || RowState.gone:
        await _requireGone(row);
        await _post(row);
      case RowState.scheduled:
        _requireOnline();
        await _takeBackNow(
          await _save(row.become(RowState.cancelling, next: const SendNow())),
        );
      case RowState.handing ||
          RowState.cancelling ||
          RowState.posting ||
          RowState.sentEarly:
        throw const AccountException(AccountFailure.wrongState);
    }
  });

  @override
  Future<MessageContent?> cancel(String id) {
    if (_foreignOf(id) case final foreign?) return _cancelForeign(foreign);
    return _with(id, (row) async {
      final content = _contentOf(row.next ?? row, row);
      switch (row.state) {
        case RowState.waiting ||
            RowState.missed ||
            RowState.notSent ||
            RowState.gone ||
            RowState.sentEarly:
          // A request without an answer can still get there. It is watched for as
          // long as with one that is cancelled.
          _mayStillArrive(row)
              ? await _save(row.become(RowState.cancelling))
              : await _remove(row);
        case RowState.scheduled || RowState.cancelling when row.delayId != null:
          _requireOnline();
          await _takeBackNow(await _save(row.become(RowState.cancelling)));
        case RowState.handing:
          _requireOnline();
          if (!(limits?.isListed ?? false)) {
            throw const AccountException(AccountFailure.wrongState);
          }
          final list = await _list();
          if (await _findIn(list.events, row) case final found?) {
            await _takeBackNow(
              await _save(row.become(RowState.cancelling, delayId: found.id)),
            );
            return content;
          }
          final look = await _look(row);
          if (look.fate == _Fate.sent) {
            await _wasSent(row, sentAs: look.sentAs);
            throw const AccountException(AccountFailure.wrongState);
          } else {
            // The request can still get there. Then it is cancelled as soon as it
            // shows, and until that is over nobody can say that it worked.
            await _save(row.become(RowState.cancelling));
            throw const AccountException(AccountFailure.unreachable);
          }
        case RowState.scheduled || RowState.cancelling:
          throw const AccountException(AccountFailure.unreachable);
        case RowState.posting:
          throw const AccountException(AccountFailure.wrongState);
      }
      return content;
    });
  }

  /// Whether the server may have to be asked for [row] although it never said
  /// that it has it.
  bool _mayStillArrive(ScheduledRow row) =>
      row.sealed != null &&
      row.delayId == null &&
      !row.isChangeLost &&
      _guess().isBefore(row.due) &&
      _guess().difference(row.leftAt!) < _repeatable;

  /// Nothing of it is stored here, so if this fails the server still has it or
  /// not, and the list shows which.
  Future<MessageContent?> _cancelForeign(_Foreign foreign) => quietly(() async {
    _requireOnline();
    final DelayedEvent(id: delayId, :roomId, :time, :since) = foreign.event;
    final content = _foreignContent(foreign);
    final wasThere = await _api!.cancel(delayId);
    _foreign.remove(delayId);
    _publish();
    if (wasThere) return content;
    final look = await _look(
      ScheduledRow(
        id: foreign.id,
        chatId: roomId,
        state: RowState.cancelling,
        due: time,
        offset: Duration.zero,
        content: const {},
        target: SendTarget.main,
        delayId: delayId,
        sealed: (
          type: foreign.event.type,
          content: foreign.event.content ?? const {},
        ),
        leftAt: since,
      ),
    );
    if (look.fate == _Fate.sent) {
      throw const AccountException(AccountFailure.wrongState);
    }
    return content;
  });

  /// The user has left a chat here. What waits for it would go out if they came
  /// back.
  Future<void> cancelIn(String chatId) async {
    for (final row in [..._store.rows]) {
      if (row.chatId != chatId) continue;
      await _locked(row.id, () async {
        final now = _store[row.id];
        if (now == null) return;
        now.sealed == null || now.delayId == null && _isOver(now)
            ? await _remove(now)
            : await _save(now.become(RowState.cancelling));
      });
    }
    final others = [
      for (final foreign in _foreign.values)
        if (foreign.event.roomId == chatId) foreign.event.id,
    ];
    for (final id in others) {
      _foreign.remove(id);
      unawaited(_api?.cancel(id).then<void>((_) {}, onError: (_) {}));
    }
    _run();
    // A workplace device forgets the chat right after this.
    if (_client?.limits != null) {
      await _running?.timeout(const Duration(seconds: 10), onTimeout: () {});
    }
  }

  /// Whether something is scheduled in [chatId], also from other devices. Asks
  /// the server for the news about that if it answers soon.
  Future<bool> hasIn(String chatId) async {
    bool has() =>
        _store.rows.any((row) => row.chatId == chatId) ||
        _foreign.values.any((foreign) => foreign.event.roomId == chatId);
    if (!has() && _isOnline() && (limits?.isListed ?? false)) {
      await _refresh().timeout(const Duration(seconds: 5)).onError((_, _) {});
    }
    return has();
  }

  /// Runs [end], after which nobody here can do anything any more about what is
  /// scheduled, or only about that in [chatId]. With [cancels] all of it is
  /// cancelled before, and as long as the server has not said that of each this
  /// fails and does not run [end].
  Future<T> letGo<T>(
    Future<T> Function() end, {
    required bool cancels,
    String? chatId,
  }) async {
    bool isMeant(ScheduledRow row) => chatId == null || row.chatId == chatId;
    _isEnding = true;
    try {
      await (cancels ? _cancelAll(isMeant) : _askOnceMore(isMeant));
      return await end();
    } finally {
      _isEnding = false;
      _run();
    }
  }

  /// What the user has cancelled should not go out because of an answer that was
  /// lost. If it does not come now either, the user was told.
  Future<void> _askOnceMore(bool Function(ScheduledRow row) isMeant) async {
    Future<void> ask() async {
      for (final row in [..._store.rows.where(isMeant)]) {
        if (row.state != RowState.cancelling || row.next != null) continue;
        await cancel(row.id).then((_) {}, onError: (_) {});
      }
    }

    await ask().timeout(const Duration(seconds: 10), onTimeout: () {});
  }

  Future<void> _cancelAll(bool Function(ScheduledRow row) isMeant) async {
    for (final ScheduledRow(:id) in [..._store.rows.where(isMeant)]) {
      // Whoever is just handing it over is done first.
      await _locked(id, () async {});
      final row = _store[id];
      if (row == null || row.sealed == null) continue;
      try {
        await cancel(id);
      } on AccountException catch (e) {
        // It was sent, or another device was faster.
        if (e.failure != AccountFailure.wrongState) {
          throw const AccountException(AccountFailure.unreachable);
        }
      }
    }
    // One whose request can still arrive, or that a server without a list may
    // have.
    if (_store.rows.any(
      (row) =>
          isMeant(row) &&
          const {
            RowState.handing,
            RowState.scheduled,
            RowState.cancelling,
          }.contains(row.state),
    )) {
      throw const AccountException(AccountFailure.unreachable);
    }
    // These would go there by themselves if the end does not come.
    for (final row in [..._store.rows.where(isMeant)]) {
      if (row.state == RowState.waiting || row.state == RowState.missed) {
        await cancel(row.id);
      }
    }
  }

  /// Completes when there is nothing more to do for now.
  @visibleForTesting
  Future<void> settled() async {
    while (_running != null || _locks.isNotEmpty || _uploading != null) {
      await Future.wait([?_running, ..._locks.values]);
      await Future<void>.delayed(Duration.zero);
    }
  }

  @override
  Future<void> markTold(Iterable<String> ids) => quietly(() async {
    for (final id in ids) {
      await _locked(id, () async {
        final row = _store[id];
        if (row == null || row.isTold || !_isOver(row)) return;
        await _save(
          row.become(
            row.state,
            problem: row.problem,
            isChangeLost: row.isChangeLost,
            isTold: true,
          ),
        );
      });
    }
  });

  // What is shown

  void _publish() {
    if (_updates.isClosed) return;
    final next = _messages();
    if (_shownLimits == limits && sameItems(next, all)) return;
    _shownLimits = limits;
    all = next;
    _updates.add(next);
  }

  List<ScheduledMessage> _messages() {
    final allows = _client?.limits?.allows;
    return List.unmodifiable(
      <ScheduledMessage>[
        for (final row in _store.rows) _shown(row),
        for (final foreign in _foreign.values)
          if (allows?.call(foreign.event.roomId) ?? true)
            _shownForeign(foreign),
      ]..sort((a, b) {
        final byTime = a.time.compareTo(b.time);
        return byTime != 0 ? byTime : a.id.compareTo(b.id);
      }),
    );
  }

  ScheduledMessage _shown(ScheduledRow row) {
    final next = row.next;
    final now = _guess();
    final isDue = !now.isBefore(row.due.add(_aroundTime));
    final state = switch (row.state) {
      RowState.waiting => ScheduleState.waitingForServer,
      RowState.handing ||
      RowState.scheduled when isDue => ScheduleState.checking,
      RowState.handing
          when !(limits?.isListed ?? false) && !_handedHere.contains(row.id) ||
              now.difference(row.leftAt!) >= _repeatable =>
        ScheduleState.unclear,
      RowState.handing => ScheduleState.waitingForServer,
      RowState.scheduled => ScheduleState.scheduled,
      RowState.cancelling => switch (next) {
        null => ScheduleState.cancelling,
        Replace() => ScheduleState.replacing,
        SendNow() => ScheduleState.sending,
      },
      RowState.posting => ScheduleState.sending,
      RowState.missed => ScheduleState.missed,
      RowState.notSent => ScheduleState.notSent,
      RowState.gone => ScheduleState.gone,
      RowState.sentEarly => ScheduleState.sentEarly,
    };
    final room = _client?.getRoomById(RoomId(row.chatId));
    return ScheduledMessage(
      id: row.id,
      chatId: row.chatId,
      time: next is Replace ? next.due : row.due,
      chosenOffset: next is Replace ? next.offset : row.offset,
      state: state,
      isFromHere: true,
      content: _contentOf(next ?? row, row),
      target: row.target,
      canChange:
          const {
            RowState.waiting,
            RowState.scheduled,
            RowState.missed,
            RowState.notSent,
            RowState.gone,
          }.contains(row.state) &&
          state != ScheduleState.checking,
      mayGoOut: const {
        RowState.handing,
        RowState.scheduled,
        RowState.cancelling,
      }.contains(row.state),
      problem: row.problem,
      isChangeLost: row.isChangeLost,
      isTold: row.isTold,
      isStillPlain:
          row.delayId != null &&
          row.sealed?.type == EventTypes.Message &&
          room != null &&
          _client!.isEncrypted(room),
      staleRecipients: row.delayId == null
          ? const []
          : _stale[row.id] ?? const [],
    );
  }

  ScheduledMessage _shownForeign(_Foreign foreign) {
    final event = foreign.event;
    final room = _client?.getRoomById(RoomId(event.roomId));
    final isDue = !_guess().isBefore(event.time.add(_aroundTime));
    return ScheduledMessage(
      id: foreign.id,
      chatId: event.roomId,
      time: event.time,
      state: isDue ? ScheduleState.checking : ScheduleState.scheduled,
      isFromHere: false,
      content: _foreignContent(foreign),
      target: switch (foreign.message) {
        null => SendTarget.main,
        final message => _targetIn(message.content),
      },
      canChange: !isDue && _isOurs(foreign),
      isStillPlain:
          event.type == EventTypes.Message &&
          room != null &&
          _client!.isEncrypted(room),
    );
  }

  MessageContent? _foreignContent(_Foreign foreign) =>
      switch (foreign.message) {
        null => null,
        final message => _contents[foreign] ??= _read(
          message.content,
          isEncrypted: foreign.event.type == EventTypes.Encrypted,
        ),
      };

  MessageContent _contentOf(Object key, ScheduledRow row) =>
      _contents[key] ??= _read(switch (key) {
        Replace(:final content) => content,
        _ => row.content,
      }, isEncrypted: row.sealed?.type != EventTypes.Message);

  static MessageContent _read(
    Map<String, Object?> content, {
    required bool isEncrypted,
  }) =>
      attachmentIn(content, isChatEncrypted: isEncrypted) ??
      switch (content['msgtype']) {
        MessageTypes.Text ||
        MessageTypes.Notice ||
        MessageTypes.Emote => TextContent(cleanText(content['body'])),
        _ => const UnsupportedContent(),
      };
}
