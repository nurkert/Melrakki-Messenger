// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:matrix/encryption.dart';
import 'package:matrix/matrix.dart';

import 'identity_guard.dart';
import 'matrix_client.dart';
import 'own_identity.dart';
import 'quiet.dart';
import 'shared_key.dart';
import 'shared_store.dart';
import 'trust_store.dart';

/// The time for [MatrixSharing]. Tests let it pass faster.
final class SharingClock {
  SharingClock({this._speed = 1});

  /// How many times faster than on the wall.
  final int _speed;
  final _watch = Stopwatch()..start();

  Duration get elapsed => _watch.elapsed * _speed;

  /// What passes here while [time] passes on the wall, and the other way.
  Duration of(Duration time) => time * _speed;
  Duration onWall(Duration time) => time ~/ _speed;
  Timer timer(Duration after, void Function() run) =>
      Timer(after <= Duration.zero ? Duration.zero : after ~/ _speed, run);
}

/// One kind of state and what the server has of it.
final class _Lane {
  _Lane(this.kind, this.type, {required Duration quiet})
    : times = WriteTimes(quiet: quiet);

  final SharedKind kind;
  final String type;
  final WriteTimes times;

  /// What the server has, as far as this device knows. Null until it was read,
  /// and [mark] tells which entry that was.
  SharedState? remote;
  String? mark;

  /// Whether [remote] was read and not looked at yet.
  var hasNews = false;
  var isFirst = true;

  /// Whether the server lacks something that it had.
  var isLost = false;
  var isNewer = false;
  var isUnreadable = false;

  /// Whether a damaged entry was written over in this session. Once is enough:
  /// a server that damages them all would keep this device busy.
  var hasRepaired = false;
  var isFull = false;

  /// Less if the server takes less.
  int most = maxShared;

  /// After the key was replaced, everything is written again, and at once: it
  /// is not the server that has lost it.
  void readAgain() {
    remote = null;
    hasRepaired = false;
    isFirst = true;
    times.forgetLosses();
  }
}

/// Shares drafts, pinned chats and shortcuts between the user's own devices, in
/// the account data of the account, encrypted.
///
/// **Which key counts** is told by its entry on the server alone. A device that
/// has the key knows the entry it lies in. If the server shows another one,
/// this device writes nothing until a full device or the recovery key has
/// given it the key in there. It never takes back a key that was replaced.
///
/// **Nothing is trusted to stay.** The server can lose, repeat and exchange
/// what it was given. Each device merges what it sees with what it has, and
/// writes again what is missing: later each time, and never more often than
/// [WriteTimes] allows.
///
/// The order is always the same: merge, store the rows, write, note what has
/// arrived, store again. The program can end between any two of them.
///
/// Not for a workplace device, which shares nothing.
final class MatrixSharing implements StateSharing {
  MatrixSharing(
    this._trust,
    this._shared,
    this._own, {
    required this._now,
    required this._isOpen,
    SharingClock? clock,
  }) : _clock = clock ?? SharingClock();

  static const _requestTimeout = Duration(seconds: 35);

  /// How long an identity that is being set up waits for this.
  static const _patience = Duration(seconds: 20);

  /// What remains of the time that everything has before a lock.
  static const _lastChance = Duration(seconds: 1);

  /// How long until other devices are asked for the key once more. They get
  /// the first question also if they were off, so this is for one that got
  /// lost.
  static const _askAgainAfter = [
    Duration(minutes: 1),
    Duration(minutes: 5),
    Duration(minutes: 15),
    Duration(hours: 1),
  ];

  final TrustStore _trust;
  final SharedStore _shared;
  final MatrixIdentity _own;
  final DateTime Function() _now;

  /// Whether the field of a chat is on the screen.
  final bool Function(String chatId) _isOpen;
  final SharingClock _clock;

  final _statuses = StreamController<SharingStatus>.broadcast();
  final _subscriptions = <StreamSubscription<void>>[];

  MatrixClient? _client;
  SharedTypes _types = SharedTypes.standard;
  String _account = '';
  var _lanes = const <_Lane>[];

  /// What the server has under each name: told by a sync, asked for, or
  /// written from here, whichever was last.
  final _entries = <String, Entry?>{};

  /// How often a sync has told of each.
  final _tellings = <String, int>{};
  var _isLoaded = false;
  var _hasSynced = false;
  var _isOffline = false;

  /// Open chats in which somebody has typed since they were opened, or since
  /// news were turned down for it.
  final _typed = <String>{};

  /// What this device has asked others, by the ID of the question: for which
  /// entry, and the keys of the devices.
  final _questions = <String, ({String mark, Set<String> devices})>{};
  Duration? _askAgain;
  var _timesAsked = 0;

  /// The server can show another entry every moment, and each is a question.
  var _asking = WriteTimes(quiet: Duration.zero);

  /// What others have asked, by the device.
  final _requests = <String, ({String id, String mark, String key})>{};

  /// Whether the entry of the key was put back in this session.
  var _hasPutBack = false;

  Timer? _timer;
  Duration? _retry;
  var _failures = 0;
  var _isAwake = false;
  Future<void> _turn = Future.value();
  DateTime? _lastDone;

  @override
  SharingStatus status = const SharingStatus();

  @override
  Stream<SharingStatus> get statuses => _statuses.stream;

  /// Whether there is a session in which something may be shared.
  bool get isAttached => _client != null;

  SharingNote get _note => SharingNote.fromJson(_trust.own(OwnNote.sharing));

  /// Follows [client] until [detach]. [types] say what the server calls all
  /// this.
  void attach(MatrixClient client, SharedTypes types) {
    _client = client;
    _types = types;
    _account = client.userID!;
    _shared.isShared = true;
    _lanes = [
      for (final kind in SharedKind.values)
        _Lane(
          kind,
          types.of(kind),
          quiet: kind == SharedKind.drafts
              ? const Duration(minutes: 1)
              : const Duration(seconds: 2),
        ),
    ];
    _own
      ..onRecovery = ((handle, {replacesOld = false}) => _ensure(
        client,
        handle,
        turnsOn: false,
        replacesOld: replacesOld,
      ).timeout(_patience).onError((_, _) {}))
      ..onFullDevice = _wake;
    _subscriptions
      ..add(client.onSync.stream.listen(_onSync))
      ..add(client.onSyncStatus.stream.listen(_onSyncStatus))
      ..add(
        client.onToDeviceEvent.stream
            .where((event) => event.sender == client.userID)
            .listen((event) => _onToDevice(client, event)),
      )
      ..add(_own.statuses.listen((_) => _wake()))
      ..add(_shared.edits.listen(_onEdit));
    _readTimes();
  }

  /// How often it may write counts on from the last session, or a program that
  /// is opened often would write more often.
  void _readTimes() {
    try {
      final all = jsonDecode(_trust.own(OwnNote.sharingTimes) ?? '{}') as Map;
      final now = _now().millisecondsSinceEpoch;
      for (final lane in _lanes) {
        if (all[lane.kind.name] case final int time) {
          lane.times.goOn(
            _clock.elapsed,
            _clock.of(Duration(milliseconds: time - now)),
          );
        }
      }
    } catch (_) {} // damaged: as if nothing had been written
  }

  void _noteTimes() {
    final now = _now();
    final all = {
      for (final lane in _lanes)
        lane.kind.name: now
            .add(_clock.onWall(lane.times.restAt(_clock.elapsed)))
            .millisecondsSinceEpoch,
    };
    _trust.noteOwn(OwnNote.sharingTimes, jsonEncode(all)).ignore();
  }

  /// Forgets everything but what is stored. What is on its way to the server
  /// may still get there; the next session finds out.
  void detach() {
    _client = null;
    _timer?.cancel();
    _own
      ..onRecovery = null
      ..onFullDevice = null;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    _lanes = const [];
    _entries.clear();
    _tellings.clear();
    _typed.clear();
    _questions.clear();
    _requests.clear();
    _isLoaded = _hasSynced = _isOffline = _hasPutBack = false;
    _askAgain = _retry = null;
    _timesAsked = _failures = 0;
    _asking = WriteTimes(quiet: Duration.zero);
    _lastDone = null;
    _publish(const SharingStatus());
  }

  void close() => unawaited(_statuses.close());

  void _publish(SharingStatus next) {
    if (status == next || _statuses.isClosed) return;
    status = next;
    _statuses.add(next);
  }

  // What wakes it.

  void _onSync(SyncUpdate update) {
    var concerns =
        update.deviceLists?.changed?.contains(_client?.userID) ?? false;
    for (final data in update.accountData ?? const <BasicEvent>[]) {
      if (_types.isOurs(data.type)) {
        _entries[data.type] = data.content;
        _tellings[data.type] = (_tellings[data.type] ?? 0) + 1;
      }
      concerns |=
          _types.isOurs(data.type) ||
          // Which recovery key counts follows from both.
          data.type.startsWith('m.secret_storage.') ||
          data.type.startsWith('m.cross_signing.');
    }
    if (concerns) _wake();
  }

  void _onSyncStatus(SyncStatusUpdate update) {
    switch (update.status) {
      case SyncStatus.error:
        _isOffline = true;
      case SyncStatus.finished when _isOffline || !_hasSynced:
        _isOffline = false;
        _hasSynced = true;
        _retry = null;
        for (final lane in _lanes) {
          lane.times.online(_clock.elapsed);
        }
        _wake();
      default:
    }
  }

  void _onEdit(SharedPlace place) {
    if (place.accountId != _account) return;
    if (place.kind == SharedKind.drafts && _isOpen(place.key)) {
      _typed.add(place.key);
    }
    for (final lane in _lanes) {
      if (lane.kind == place.kind) lane.times.changed(_clock.elapsed);
    }
    _schedule();
  }

  /// The field of a chat is gone.
  void onLeft(String chatId) {
    _typed.remove(chatId);
    hurry();
  }

  @override
  void hurry() {
    for (final lane in _lanes) {
      lane.times.hurry(_clock.elapsed);
    }
    _wake();
  }

  /// What is not written yet has a last chance. It takes a second at most.
  Future<void> finish() async {
    final now = _clock.elapsed;
    if (_client == null || _isOffline || status.state != SharingState.active) {
      return;
    }
    final waiting = _lanes.where((lane) => lane.times.due != null);
    if (waiting.isEmpty) return;
    for (final lane in waiting) {
      lane.times.soon(now);
    }
    _wake();
    await _turn.timeout(_lastChance, onTimeout: () {});
  }

  /// One after the other: two steps at once could contradict each other.
  Future<T> _inTurn<T>(Future<T> Function() step) {
    final done = _turn.then((_) => step());
    _turn = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  void _wake() {
    final client = _client;
    if (client == null || _isAwake) return;
    _isAwake = true;
    unawaited(
      _inTurn(() async {
        _isAwake = false;
        if (_client != client) return;
        try {
          await _step(client);
          _failures = 0;
          _retry = null;
        } catch (_) {
          if (_client != client) return;
          _retry = _clock.elapsed + waitAfter(++_failures);
        }
        _schedule();
      }),
    );
  }

  /// Wakes it when the next thing is due.
  void _schedule() {
    _timer?.cancel();
    if (_client == null) return;
    final next = [
      ?_retry,
      ?_askAgain,
      if (status.state == SharingState.active && _retry == null)
        for (final lane in _lanes)
          if (!lane.isNewer && !lane.isUnreadable) ?lane.times.due,
    ].fold<Duration?>(null, (a, b) => a == null || b < a ? b : a);
    if (next != null) _timer = _clock.timer(next - _clock.elapsed, _wake);
  }

  // What the server has.

  Future<Entry?> _entry(MatrixClient client, String type) async {
    if (!_isLoaded) {
      await client.accountDataLoading;
      _isLoaded = true;
      for (final data in client.accountData.values.toList()) {
        if (_types.isOurs(data.type)) {
          _entries.putIfAbsent(data.type, () => data.content);
        }
      }
    }
    // Some servers leave account data out of the sync.
    return _entries.containsKey(type) ? _entries[type] : _fetch(client, type);
  }

  Future<Entry?> _fetch(MatrixClient client, String type) async {
    final before = _tellings[type];
    Entry? content;
    try {
      content = await client
          .getAccountData(client.userID!, type)
          .timeout(_requestTimeout);
    } on MatrixException catch (e) {
      if (e.error != MatrixError.M_NOT_FOUND) rethrow;
    }
    _require(client);
    if (_tellings[type] != before) return _entries[type];
    return _entries[type] = content;
  }

  /// It waits for the answer and not for the sync: the SDK's own way waits in a
  /// loop until the entry comes back unchanged, which it may never do.
  Future<void> _put(MatrixClient client, String type, Entry content) async {
    final before = _tellings[type];
    final permit = IdentityPermit.sharing();
    try {
      await permit
          .run(() => client.setAccountData(client.userID!, type, content))
          .timeout(_requestTimeout);
    } finally {
      permit.end();
    }
    _require(client);
    // What a sync told meanwhile may be newer, and it tells it only once.
    if (_tellings[type] == before) _entries[type] = content;
  }

  /// Everything below ends with the session.
  void _require(MatrixClient client) {
    if (_client != client) {
      throw const AccountException(AccountFailure.wrongState);
    }
  }

  Future<void> _noteDown(MatrixClient client, SharingNote note) {
    // Or it would lie there for the next account.
    _require(client);
    return _trust.noteOwn(OwnNote.sharing, note.toJson());
  }

  // The steps.

  Future<void> _step(MatrixClient client) async {
    _askAgain = null;
    if (_note.isOff) return _publish(_as(SharingState.off));
    // A device that is not confirmed, or whose identity was replaced, neither
    // writes nor asks.
    if (_own.status.state != IdentityState.confirmed) {
      return _publish(
        _as(
          _own.status.state == IdentityState.unknown
              ? SharingState.unknown
              : SharingState.notConfirmed,
        ),
      );
    }
    if (!_hasSynced) return;
    await _dropForeign(client);
    if (!await _hasKey(client)) return _publish(_as(await _missing(client)));
    final key = _note.key!;
    final mark = SharedKey.markOf(_entries[_types.key]);
    await _answerAll(client, key);
    _publishActive(client, key);
    for (final lane in _lanes) {
      await _exchange(client, lane, key, mark);
      _require(client);
    }
    _publishActive(client, key);
  }

  SharingStatus _as(SharingState state) =>
      SharingStatus(state: state, lastDone: _lastDone);

  void _publishActive(MatrixClient client, SharedKey key) {
    Set<SharedKind> where(bool Function(_Lane lane) test) => {
      for (final lane in _lanes)
        if (test(lane)) lane.kind,
    };
    final inUse = client.recoveryKeyIds;
    _publish(
      SharingStatus(
        state: SharingState.active,
        lastDone: _lastDone,
        full: where((lane) => lane.isFull),
        newer: where((lane) => lane.isNewer),
        unreadable: where((lane) => lane.isUnreadable),
        isRecoverable:
            inUse.isEmpty ||
            SharedKey.recoveryKeysOf(key.entry).any(inUse.contains),
      ),
    );
  }

  /// A new identity ends the key, whatever became of the attempt to make a new
  /// one: a server that delays that must not get the old one used on. Until
  /// there is another one, this device waits.
  Future<void> _dropForeign(MatrixClient client) async {
    final note = _note;
    if (note.key == null || note.identity == _trust.own(OwnNote.proven)) return;
    await _takeOver(client);
    await _noteDown(client, _note.replaced(null));
    _forgetState();
  }

  void _forgetState() {
    _questions.clear();
    _hasPutBack = false;
    for (final lane in _lanes) {
      lane.readAgain();
    }
  }

  /// Whether this device has the key that counts. Brings the entry of the key
  /// into order where this device knows how it has to be.
  Future<bool> _hasKey(MatrixClient client) async {
    final note = _note;
    final key = note.key;
    final mark = SharedKey.markOf(await _entry(client, _types.key));
    if (key == null) return false;
    if (mark == key.mark) {
      if (!key.isStored) await _noteDown(client, note.stored());
      return true;
    }
    if (!key.isStored && mark == key.replaces) {
      // Ended or cut off before the server had it.
      await _put(client, _types.key, key.entry);
      await _noteDown(client, note.stored());
      return true;
    }
    if (mark == '') {
      // Turned off, by this device or another. An answer that was on its way
      // for long may say that too.
      if (SharedKey.markOf(await _fetch(client, _types.key)) != '') {
        _wake();
        return false;
      }
      for (final lane in _lanes) {
        if ((await _entry(client, lane.type))?.isNotEmpty ?? false) {
          await _put(client, lane.type, const {});
        }
      }
      await _noteDown(client, note.replaced(null));
      return false;
    }
    if (mark == null || note.isFormerEntry(mark)) {
      // The server has lost it or shows an older one, as after its own backup
      // was brought back. New devices would take that.
      if (!_hasPutBack) {
        _hasPutBack = true;
        if (SharedKey.markOf(await _fetch(client, _types.key)) == mark) {
          await _put(client, _types.key, key.entry);
        }
      }
      return true;
    }
    return false;
  }

  /// What to do without the key. Asks other devices for it if there are any.
  Future<SharingState> _missing(MatrixClient client) async {
    final mark = SharedKey.markOf(_entries[_types.key]);
    if (mark == '') return SharingState.offEverywhere;
    if (mark == null || _note.isFormerEntry(mark)) return SharingState.needsKey;
    final devices = [
      for (final device
          in client.userDeviceKeys[client.userID]?.deviceKeys.values ??
              const <DeviceKeys>[])
        if (_isFull(client, device)) device,
    ];
    // Whoever answers could name a key that the server knows. So only full
    // devices are asked, and never "all" of them, as the SDK takes an empty
    // list.
    if (devices.isEmpty || mark.length > _longestMark) {
      return SharingState.needsKey;
    }
    final keys = {for (final device in devices) device.ed25519Key!};
    final now = _clock.elapsed;
    final isAsked = _questions.values.any(
      (q) => q.mark == mark && q.devices.containsAll(keys),
    );
    if (!isAsked) {
      _questions.removeWhere((_, question) => question.mark != mark);
      _timesAsked = 0;
      _nextQuestion = now;
    }
    if (_nextQuestion <= now) {
      _asking.soon(now);
      if (!_asking.isDue(now)) _nextQuestion = _asking.due!;
    }
    if (_nextQuestion <= now) {
      _asking.begin(now);
      final id = client.generateUniqueTransactionId();
      await client.sendToDeviceEncrypted(devices, EventTypes.SecretRequest, {
        'action': 'request',
        'requesting_device_id': client.deviceID,
        'request_id': id,
        'name': _types.key,
        _types.wanted: mark,
      });
      _require(client);
      _questions[id] = (mark: mark, devices: keys);
      _nextQuestion =
          now + _askAgainAfter[_timesAsked.clamp(0, _askAgainAfter.length - 1)];
      _timesAsked++;
    }
    _askAgain = _nextQuestion;
    return SharingState.waitingForDevice;
  }

  Duration _nextQuestion = Duration.zero;

  /// Many times what an honest entry has.
  static const _longestMark = 4000;

  bool _isFull(MatrixClient client, DeviceKeys device) =>
      device.deviceId != client.deviceID && client.mayHaveSecrets(device);

  /// The own device that has sent [event], as its encryption shows.
  static DeviceKeys? _senderOf(MatrixClient client, ToDeviceEvent event) {
    final key = event.encryptedContent?['sender_key'];
    if (key is! String) return null;
    return client.userDeviceKeys[client.userID]?.deviceKeys.values
        .where((device) => device.curve25519Key == key)
        .firstOrNull;
  }

  void _onToDevice(MatrixClient client, ToDeviceEvent event) {
    switch ((event.type, event.content)) {
      case (
            EventTypes.SecretRequest,
            {'requesting_device_id': final String id} && final content,
          )
          when content['action'] == 'request_cancellation':
        if (_requests[id]?.id == content['request_id']) _requests.remove(id);
      case (
            EventTypes.SecretRequest,
            {
                  'action': 'request',
                  'requesting_device_id': final String id,
                  'request_id': final String request,
                  'name': final String name,
                } &&
                final content,
          )
          when name == _types.key:
        final device = _senderOf(client, event);
        final mark = content[_types.wanted];
        if (device == null || device.deviceId != id || mark is! String) return;
        // It stays until it can be answered: the user may say later that the
        // device is theirs, or this one may get the key itself first.
        _requests[id] = (id: request, mark: mark, key: device.ed25519Key!);
        _wake();
      case (
        EventTypes.SecretSend,
        {'request_id': final String request, 'secret': final String secret},
      ):
        final question = _questions[request];
        if (question == null) return; // nobody has asked for it
        unawaited(
          _inTurn(() => _onAnswer(client, event, question.mark, secret))
              .onError((_, _) {}),
        );
    }
  }

  /// Takes the key only from a full device that was asked, and only if it is
  /// for the entry that still counts. The other device has made sure that it is
  /// the key in there.
  Future<void> _onAnswer(
    MatrixClient client,
    ToDeviceEvent event,
    String mark,
    String secret,
  ) async {
    if (_client != client) return;
    final asked = _questions[event.content['request_id']];
    final entry = _entries[_types.key];
    final note = _note;
    if (asked == null ||
        entry == null ||
        SharedKey.markOf(entry) != mark ||
        note.isOff ||
        note.key?.mark == mark) {
      return;
    }
    final key = await SharedKey.find(client, _types, secret, entry);
    _require(client);
    if (key == null || await note.wasReplaced(client, key)) return;
    _require(client);
    // Last, because the user may have said something else by now.
    final device = _senderOf(client, event);
    if (device == null ||
        !asked.devices.contains(device.ed25519Key) ||
        !_isFull(client, device)) {
      return;
    }
    await _use(client, key);
    _wake();
  }

  /// Answers who may have the key and has asked for this one. What goes out is
  /// checked once more in [MatrixClient.sendToDeviceEncrypted].
  Future<void> _answerAll(MatrixClient client, SharedKey key) async {
    for (final MapEntry(key: id, value: request)
        in _requests.entries.toList()) {
      final device = client.userDeviceKeys[client.userID]?.deviceKeys[id];
      if (device == null ||
          device.ed25519Key != request.key ||
          request.mark != key.mark ||
          !_isFull(client, device)) {
        continue;
      }
      final message = client.generateUniqueTransactionId();
      try {
        await client.sendToDeviceEncrypted(
          [device],
          EventTypes.SecretSend,
          {'request_id': request.id, 'secret': key.secret},
          messageId: message,
        );
      } catch (_) {
        // The SDK would send it later, whatever the user has said of the device
        // by then. The next turn asks again who may have it.
        await client.store.dropFromToDeviceQueue(message);
        rethrow;
      }
      _require(client);
      if (_requests[id] == request) _requests.remove(id);
    }
  }

  /// From now on [key] counts here. What lies there for the one before is taken
  /// over first, as nobody else may have it.
  Future<void> _use(MatrixClient client, SharedKey key) async {
    await _takeOver(client);
    await _noteDown(
      client,
      _note.replaced(key, identity: _trust.own(OwnNote.proven)),
    );
    _forgetState();
  }

  Future<void> _takeOver(MatrixClient client) async {
    final old = _note.key;
    if (old == null) return;
    for (final lane in _lanes) {
      try {
        await _read(client, lane, old);
        if (lane.remote != null) _merge(lane);
      } catch (_) {
        _require(client); // else others that know it write it again
      }
    }
    await _shared.flush();
  }

  /// Makes sure that the recovery key that [recovery] has opened also opens the
  /// sharing key: reads that, or makes a new one. Does nothing if the user has
  /// stopped sharing, unless it [turnsOn].
  Future<void> _ensure(
    MatrixClient client,
    OpenSSSS recovery, {
    required bool turnsOn,
    bool replacesOld = false,
  }) => _inTurn(() async {
    _require(client);
    // The recovery key can be the same as before a new identity.
    await _dropForeign(client);
    if (_note.isOff && !turnsOn) return;
    final entry = await _fetch(client, _types.key);
    final mark = SharedKey.markOf(entry);
    if (mark == '' && !turnsOn) return;
    final ids = SharedKey.recoveryKeysOf(entry);
    if (entry != null && ids.contains(recovery.keyId)) {
      if (_note.key?.mark == mark) return _wake();
      final key = await SharedKey.read(client, _types, entry, recovery);
      _require(client);
      if (key != null && !await _note.wasReplaced(client, key)) {
        _require(client);
        await _use(client, key);
        return _wake();
      }
    } else if (!replacesOld && ids.any(client.recoveryKeyIds.contains)) {
      // For another recovery key that is in use. This one may be the old one,
      // which somebody else has seen.
      if (turnsOn) {
        throw const AccountException(AccountFailure.wrongRecoveryKey);
      }
      return;
    }
    // Always a new one: the recovery key from before opens the old one.
    final key = await SharedKey.create(
      client,
      _types,
      recovery,
      replaces: mark,
    );
    _require(client);
    await _use(client, key);
    await _put(client, _types.key, key.entry);
    await _noteDown(client, _note.stored());
    _wake();
  });

  // The state itself.

  /// Reads what the server has of a kind, if that is another entry than before.
  Future<void> _read(MatrixClient client, _Lane lane, SharedKey key) async {
    final content = await _entry(client, lane.type);
    final mark = SharedKey.markOf(content);
    if (lane.remote != null && mark == lane.mark) return;
    var isDamaged = false;
    SharedState? state;
    try {
      state = await key.open(lane.type, content);
    } catch (_) {
      isDamaged = true;
    }
    _require(client);
    lane
      ..mark = mark
      ..hasNews = true
      ..isNewer = false
      ..isUnreadable = false;
    if (state != null && state.version > SharedState.knownVersion) {
      lane
        ..remote = null
        ..isNewer = true;
      return;
    }
    if (isDamaged) {
      final wasShared = _shared
          .of(_account, lane.kind)
          .values
          .any((row) => row.shared != null);
      if (lane.hasRepaired || !wasShared) {
        // Somebody may have it who knows more.
        lane
          ..remote = null
          ..isUnreadable = true;
        return;
      }
      lane.hasRepaired = true;
    }
    // Under the key that counts there is nothing if it is for another one. That
    // was replaced, or somebody else has made it up.
    lane.remote = state ?? const SharedState();
  }

  /// Whether a value is worth being offered after it has lost.
  static bool _isWorth(Map<String, Object?> value) {
    final draft = Draft.fromJson(value);
    return draft.text.trim().isNotEmpty ||
        (draft.behind?.text.trim().isNotEmpty ?? false);
  }

  /// Merges what the server has with the rows here, and returns what it lacks.
  /// Without a pause, so that no change gets lost in between.
  SharedState? _merge(_Lane lane) {
    final remote = lane.remote!;
    final device = _shared.device;
    final now = _now();
    final rows = _shared.of(_account, lane.kind);
    lane.isLost = rows.values.any(
      (row) =>
          row.shared == row.record.stamp &&
          switch (remote.records[row.record.key]) {
            null => row.record.stamp.time > remote.horizon,
            final theirs => theirs.compareTo(row.record) < 0,
          },
    );
    if (lane.kind == SharedKind.drafts) {
      for (final chatId in [..._typed]) {
        final row = rows[chatId];
        final theirs = remote.records[chatId];
        if (row == null ||
            row.record.isDeleted ||
            theirs == null ||
            theirs.compareTo(row.record) <= 0 ||
            theirs.knew(row.record.stamp) ||
            theirs.hasValueOf(row.record)) {
          continue;
        }
        // The text must not change under somebody's hands. Only once until they
        // type again, or two devices could go on like this for ever.
        _typed.remove(chatId);
        rows[chatId] = row.keptOver(theirs, device: device, now: now);
        lane.isLost = true;
      }
    }
    final (rows: merged, :toWrite) = mergeShared(
      rows.values,
      remote,
      device: device,
      now: now,
      keeps: lane.kind == SharedKind.drafts ? _isWorth : null,
    );
    for (final row in merged) {
      final place = _placeOf(lane.kind, row.record.key);
      final before = _shared[place];
      if (identical(row, before)) continue;
      final isSeen =
          // When it was said decides between two commands.
          lane.kind == SharedKind.shortcuts ||
          before == null ||
          !before.record.hasValueOf(row.record) ||
          !sameItems(before.others, row.others);
      _shared.put(place, row, tells: isSeen, isEdit: false).ignore();
    }
    return toWrite;
  }

  SharedPlace _placeOf(SharedKind kind, String key) =>
      (accountId: _account, kind: kind, key: key);

  /// [keyMark] is the entry of the key for which [key] counts.
  Future<void> _exchange(
    MatrixClient client,
    _Lane lane,
    SharedKey key,
    String? keyMark,
  ) async {
    // Somebody may type all the time. The next turn comes soon.
    for (var tries = 0; tries < 5; tries++) {
      await _read(client, lane, key);
      if (lane.remote == null) return;
      final toWrite = _merge(lane);
      final rows = _shared.of(_account, lane.kind);
      await _shared.flush();
      _require(client);
      // Somebody has typed meanwhile, perhaps as an answer to what came. What
      // was compared does not count any more, and nothing may call it settled.
      if (!_isSame(rows, _shared.of(_account, lane.kind))) continue;
      final times = lane.times;
      final now = _clock.elapsed;
      final hasNews = lane.hasNews;
      lane.hasNews = false;
      if (toWrite == null) {
        lane.isFull = false;
        times.settled();
        lane.isFirst = false;
        if (!_isOffline) _lastDone = _now();
        return;
      }
      final fitting = fitShared(
        toWrite,
        lane.remote!,
        now: _now(),
        most: lane.most,
      );
      lane.isFull = fitting.leftOut.isNotEmpty;
      if (!fitting.isNew) {
        times.settled();
        lane.isFirst = false;
        return;
      }
      if (lane.isFirst || times.due == null) {
        // Left from the last session, or by a device that has ended.
        lane.isFirst || !lane.isLost ? times.soon(now) : times.lost(now);
        lane.isFirst = false;
      } else if (hasNews && lane.isLost) {
        times.lost(now);
      }
      if (!times.isDue(now)) return;
      final content = await key.seal(lane.type, fitting.state);
      _require(client);
      // Replaced or turned off meanwhile. Whoever lost the key must not get
      // what is new, so the next turn looks again.
      if (SharedKey.markOf(_entries[_types.key]) != keyMark) return _wake();
      // News, or somebody has typed.
      if (SharedKey.markOf(_entries[lane.type]) != lane.mark) continue;
      if (!_isSame(rows, _shared.of(_account, lane.kind))) continue;
      times.begin(now);
      _noteTimes();
      try {
        final before = _tellings[lane.type];
        await _put(client, lane.type, content);
        times.succeeded();
        if (_tellings[lane.type] == before) {
          lane
            ..remote = fitting.state
            ..mark = SharedKey.markOf(content);
        }
      } catch (e) {
        _require(client);
        _onRefused(lane, e, sizeOfShared(fitting.state));
        return;
      }
      for (final record in fitting.state.records.values) {
        final place = _placeOf(lane.kind, record.key);
        final row = _shared[place];
        final next = row?.arrived(record);
        if (next == null || identical(next, row)) continue;
        _shared.put(place, next, isEdit: false).ignore();
      }
      await _shared.flush();
      _lastDone = _now();
      return;
    }
    lane.times.soon(_clock.elapsed);
  }

  static bool _isSame(Map<String, LocalRecord> a, Map<String, LocalRecord> b) =>
      a.length == b.length &&
      a.entries.every((e) => identical(e.value, b[e.key]));

  /// The outcome is not known, unless the server has said no. The next sync
  /// tells it.
  void _onRefused(_Lane lane, Object error, int size) {
    final now = _clock.elapsed;
    if (error is MatrixException && error.error == MatrixError.M_TOO_LARGE) {
      // What stands before the server may have a limit of its own.
      lane.most = size ~/ 2;
      return lane.times.failed(
        now,
        asked: lane.most < 1024 ? const Duration(hours: 1) : Duration.zero,
      );
    }
    lane.times.failed(now, asked: limitOf(error));
  }

  // What the user does.

  @override
  Future<void> turnOn({String? recoveryKey}) => quietly(() async {
    final client = _signedIn;
    if (recoveryKey != null) {
      await _own.withRecovery(
        recoveryKey,
        (handle) => _ensure(client, handle, turnsOn: true),
      );
    } else {
      await _inTurn(() async {
        _require(client);
        if (_note.key != null) return;
        if (_own.status.state != IdentityState.confirmed) {
          throw const AccountException(AccountFailure.wrongState);
        }
        await _entry(client, _types.key);
        // Only the recovery key could help.
        if (await _missing(client) != SharingState.waitingForDevice) {
          throw const AccountException(AccountFailure.wrongState);
        }
        await _noteDown(client, _note.turnedOn());
      });
    }
    _wake();
    await _turn;
  });

  @override
  Future<void> turnOff({required bool everywhere}) => quietly(() async {
    final client = _signedIn;
    await _inTurn(() async {
      _require(client);
      if (!everywhere) {
        await _noteDown(client, _note.turnedOff());
        return _forgetState();
      }
      if (_own.status.state != IdentityState.confirmed) {
        throw const AccountException(AccountFailure.wrongState);
      }
      // First the key: whoever sees that stops. Seeing an empty kind alone,
      // they would write it again.
      await _put(client, _types.key, const {});
      for (final lane in _lanes) {
        if ((await _entry(client, lane.type))?.isNotEmpty ?? false) {
          await _put(client, lane.type, const {});
        }
      }
      await _noteDown(client, _note.replaced(null));
    });
    _wake();
    await _turn;
  });

  MatrixClient get _signedIn =>
      _client ?? (throw const AccountException(AccountFailure.wrongState));

  @override
  Map<String, Map<String, Object?>> valuesOf(SharedKind kind) => {
    for (final MapEntry(:key, value: row) in _shared.of(_account, kind).entries)
      key: ?row.record.value,
  };

  @override
  Map<String, SharedRecord> recordsOf(SharedKind kind) => {
    for (final MapEntry(:key, value: row) in _shared.of(_account, kind).entries)
      key: row.record,
  };

  @override
  String get device => _shared.device;

  @override
  Future<void> setValue(
    SharedKind kind,
    String key,
    Map<String, Object?>? value, {
    DateTime? at,
  }) => quietly(() async {
    _signedIn;
    final place = _placeOf(kind, key);
    final row = _shared[place];
    if (row == null && value == null) return;
    if (at != null &&
        row != null &&
        row.record.stamp.time >= at.millisecondsSinceEpoch) {
      return;
    }
    final now = at ?? _now();
    await _shared.put(
      place,
      row == null
          ? LocalRecord.first(key, value!, device: device, now: now)
          : row.changed(value, device: device, now: now),
    );
  });

  @override
  Stream<({SharedKind kind, String key})> get changes => _shared.changes
      .where((place) => place.accountId == _account)
      .map((place) => (kind: place.kind, key: place.key));
}
