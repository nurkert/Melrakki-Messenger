// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';

import 'package:app_bridges/app_bridges.dart' show Leftovers;
import 'package:app_core/app_core.dart' show RefusalReason;
import 'package:matrix/matrix.dart';

import 'bot_chat_store.dart';
import 'matrix_client.dart';
import 'quiet.dart';

/// Deletes what may not stay in the chat with a bot. It lives as long as the
/// session, whether somebody talks to the bot or not, and goes on where the
/// program was ended.
final class BotChatSweep {
  /// [bot] is only named for a room that is none of the chats with bots.
  BotChatSweep(this._client, this._store, this.chatId, this._now, {String? bot})
    : bot = bot ?? _store.botIn(chatId)!;

  final MatrixClient _client;
  final BotChatStore _store;
  final String chatId;
  final String bot;
  final DateTime Function() _now;

  /// How long after [guard] a bot can still say secrets of a sign-in of which
  /// nobody knows any more.
  static const guardTime = Duration(minutes: 30);

  /// How long a line can still turn up of which nobody knows whether it was
  /// sent. By then the server has it or never gets it.
  static const lineTime = Duration(minutes: 2);

  /// The server forgets after a day which of its events was which line.
  static const _transactionTime = Duration(hours: 12);
  static const _requestTimeout = Duration(seconds: 35);
  static const _mostPages = 100;
  static const _mostGone = 2000;

  final _rows = <BotDeletion>[];

  /// What is deleted, for the versions that still come.
  final _gone = <String>{};

  /// What the bot has said since [guard] and nobody could read.
  final _unread = <String>{};

  /// The last event of the last sync that was read.
  String _newest = '';

  /// The [guard] of a talk that is running.
  BotGuard? _guard;

  /// The guard of one that has ended. Everything that the bot says until then
  /// goes, and from [_scanFrom] on also what it has said.
  BotGuard? _former;
  String? _scanFrom;
  Timer? _formerEnd;

  /// Whether the chat was looked through after its time.
  bool _isScanned = false;

  /// What syncs have left out since [guard] and nobody has read.
  final _gaps = <Object>{};

  /// Whether its time has run out. The timer knows it too, because the clock of
  /// the computer can be set back.
  bool _isFormerPast = false;

  final _changes = StreamController<Leftovers>.broadcast(sync: true);
  Leftovers _last = const Leftovers();
  Future<void> _writing = Future.value();
  bool _isUnwritten = false;
  Future<void>? _running;
  bool _isWanted = false;
  bool _isStopped = false;
  int _failures = 0;
  Timer? _again;

  Future<void> start() async {
    final room = _client.getRoomById(RoomId(chatId));
    if (room != null) {
      var other = '';
      for (final id in await _client.store.eventIds(room)) {
        if (!isServerId(id)) continue;
        // One of our own is stored before what stands in front of it.
        final event = await _client.store.getEventById(EventId(id), room);
        if (event != null &&
            (event.type == EventTypes.Redaction || !event.status.isSynced)) {
          if (other.isEmpty) other = id;
          continue;
        }
        _newest = id;
        break;
      }
      // Better than none, which would mean the whole chat.
      if (_newest.isEmpty) _newest = other;
    }
    _rows.addAll(await _store.deletions(chatId));
    // It may be allowed by now.
    for (final row in _rows) {
      row.isRefused = false;
    }
    if (_store.guardOf(chatId) case final guard?) _takeOver(guard);
    _tell();
    _wake();
  }

  /// Not one that the SDK has made for a message on its way.
  static bool isServerId(String id) => id.startsWith(r'$');

  /// Whether nothing is left to do or to wait for.
  bool get isIdle =>
      _rows.every((row) => row.isRefused) && _guard == null && _former == null;

  // What a talk asks for

  void guard() {
    // What was left out before it is none of its concern.
    if (_guard == null) _gaps.clear();
    _guard = (
      since: _guard?.since ?? _newest,
      until: _now().toUtc().add(guardTime),
    );
    _writeGuard();
  }

  void release() {
    final guard = _guard;
    if (guard == null) return;
    _guard = null;
    // Nobody can tell any more what they were.
    _unread.forEach(delete);
    _unread.clear();
    // The same goes for what is still missing: the chat is looked through once.
    if (_gaps.isNotEmpty) {
      _gaps.clear();
      _takeOver((since: guard.since, until: _former?.until ?? _now().toUtc()));
      _wake();
    }
    _writeGuard();
  }

  /// Nobody listens to the bot any more, so nobody else deletes what it says.
  void takeOver() {
    final guard = _guard;
    _guard = null;
    if (guard == null || _isStopped) return;
    _unread.clear();
    _takeOver(guard);
    _writeGuard();
    _wake();
  }

  void _takeOver(BotGuard guard) {
    // A clock that was set back must not make it endless.
    final latest = _now().toUtc().add(guardTime);
    final until = guard.until.isAfter(latest) ? latest : guard.until;
    _scanFrom ??= _former?.since ?? guard.since;
    _former = (since: _scanFrom!, until: until);
    _formerEnd?.cancel();
    final rest = until.difference(_now());
    _isFormerPast = rest <= Duration.zero;
    _isScanned = false;
    _formerEnd = Timer(rest.isNegative ? Duration.zero : rest, () {
      _isFormerPast = true;
      _endFormer();
    });
  }

  bool _hasFormer() {
    _endFormer();
    return _former != null && !_isFormerPast;
  }

  void _endFormer() {
    final former = _former;
    if (former == null) return;
    _isFormerPast = _isFormerPast || !former.until.isAfter(_now());
    // What was said before has to be found first.
    if (!_isFormerPast || _scanFrom != null) return;
    // What it has said in that time can come here later: the computer slept, or
    // a sync has left it out.
    if (!_isScanned) {
      _scanFrom = former.since;
      return _wake();
    }
    _former = null;
    _formerEnd?.cancel();
    _writeGuard();
  }

  void _writeGuard() {
    final (guard, former) = (_guard, _former);
    final value = guard == null || former == null
        ? guard ?? former
        : (
            since: former.since,
            until: guard.until.isAfter(former.until)
                ? guard.until
                : former.until,
          );
    _write(() => _store.setGuard(chatId, value));
  }

  BotDeletion? _rowOf(String id) =>
      _rows.where((row) => row.eventId == id).firstOrNull;

  void noteForDeletion(String id) => _noted(id);

  BotDeletion? _noted(String id) {
    if (_gone.contains(id) || _isStopped) return null;
    return _rowOf(id) ?? _add(BotDeletion(eventId: id, notedAt: _now()));
  }

  BotDeletion _add(BotDeletion row) {
    _rows.add(row);
    _write(() => _store.save(chatId, row));
    return row;
  }

  void delete(String id) {
    final row = _noted(id);
    if (row == null || row.isDue) return;
    row.isDue = true;
    _tell();
    _wake();
  }

  /// Notes a line that is about to leave as [transaction]. It is deleted even
  /// if the program ends in the next moment, once [written] has completed.
  BotDeletion noteLine(String transaction, String? seal) => _add(
    BotDeletion(
      transactionId: transaction,
      seal: seal,
      after: _newest,
      notedAt: _now(),
    ),
  );

  /// It certainly has not left.
  void lineNotSent(BotDeletion line) {
    _rows.remove(line);
    _write(() => _store.remove(line));
    _tell();
  }

  void lineSent(BotDeletion line, String id) => _named(line, id);

  /// Nobody knows whether it has left, so it is looked for.
  void lineUnknown(BotDeletion line) {
    if (!_rows.contains(line)) return;
    line.isDue = true;
    _tell();
    _wake();
  }

  void _named(BotDeletion line, String id) {
    if (line.eventId != null || !_rows.contains(line)) return;
    line.eventId = id;
    _write(() => _store.save(chatId, line));
    if (line.isDue) _wake();
  }

  /// The number and the beginning of an encrypted message, which no other one
  /// has. Encrypted text, and even that ends before the words of the user.
  static String? sealOf(Object? ciphertext) =>
      ciphertext is String && ciphertext.length >= _sealLength
      ? ciphertext.substring(0, _sealLength)
      : null;
  static const _sealLength = 44;

  // What happens in the chat

  void onUnreadable(String id) {
    if (_guard != null && !_hasFormer()) _unread.add(id);
  }

  void onReadable(String id) => _unread.remove(id);

  /// Something new in the chat, whoever it is from.
  void onEvent(MatrixEvent event) {
    if (event.stateKey != null || event.type == EventTypes.Redaction) return;
    if (event.senderId == _client.userID) {
      for (final row in [..._rows]) {
        if (row.eventId == null && _isLine(row, event)) {
          _named(row, event.eventId);
          break;
        }
      }
    }
    if (event.senderId != bot) return;
    final replaced = switch (event.content['m.relates_to']) {
      {'rel_type': RelationshipTypes.edit, 'event_id': final String id} => id,
      _ => null,
    };
    final isOfGone =
        replaced != null &&
        (_gone.contains(replaced) || (_rowOf(replaced)?.isDue ?? false));
    if (isOfGone || _hasFormer()) delete(event.eventId);
  }

  /// The sync that has brought [newest] is read.
  void onRead(String newest) => _newest = newest;

  String get newest => _newest;

  /// Reads what a sync has left out after the event [last] and before the
  /// position [from], and hands it to [tell], the oldest first. It asks until the
  /// server says it. If that comes too late, or if nobody can tell what is
  /// missing, [release] looks through the chat; after a restart, [start] does.
  Future<void> readGap(
    String? from,
    String last,
    void Function(Event event) tell,
  ) async {
    final gap = Object();
    if (_guard != null) _gaps.add(gap);
    if (from == null || last.isEmpty) return;
    for (var failures = 1; !_isStopped; failures++) {
      final List<MatrixEvent> missed;
      var isFound = false;
      try {
        final page = _after(last, from: from, onFound: () => isFound = true);
        missed = await page.toList();
      } catch (error) {
        await Future<void>.delayed(limitOf(error) ?? waitAfter(failures));
        continue;
      }
      // Without its end it is no gap but the whole chat, with every old
      // invitation and all that may stay.
      if (!isFound) return;
      for (final one in missed.reversed) {
        final room = _client.getRoomById(RoomId(chatId));
        if (room == null || _isStopped) return;
        var event = Event.fromMatrixEvent(one, room);
        try {
          event = await _client.readHere(event);
        } catch (_) {
          // It stays closed, and what follows it counts all the same.
        }
        if (_isStopped) return;
        onEvent(event);
        tell(event);
      }
      _gaps.remove(gap);
      return;
    }
  }

  bool _isLine(BotDeletion row, MatrixEvent event) {
    final transaction = event.unsigned?['transaction_id'];
    if (transaction == row.transactionId) return true;
    final source = event is Event ? event.originalSource : null;
    final seal = sealOf((source ?? event).content['ciphertext']);
    if (row.seal != null) return row.seal == seal;
    // In a readable chat nothing else tells after a day. Too much is deleted
    // rather than too little: it is only a command.
    return transaction == null &&
        event.type == EventTypes.Message &&
        _now().difference(row.notedAt) > _transactionTime;
  }

  // Writing

  void _write(Future<void> Function() work) {
    _writing = _writing.then((_) => work()).onError((_, _) {
      _isUnwritten = true;
    });
  }

  /// Completes when everything noted until now would survive the end of the
  /// program. Fails if it would not.
  Future<void> get written async {
    await _writing;
    if (!_isUnwritten) return;
    _isUnwritten = false;
    _writeGuard();
    for (final row in _rows) {
      if (row.row == null) _write(() => _store.save(chatId, row));
    }
    await _writing;
    if (_isUnwritten) throw StateError('not written');
  }

  // Leftovers

  Stream<Leftovers> get leftovers => Stream.multi((listener) {
    listener.addSync(_last);
    final changes = _changes.stream.listen(
      listener.addSync,
      onDone: listener.closeSync,
    );
    listener.onCancel = changes.cancel;
  });

  void _tell() {
    final refused = _rows.where((row) => row.isRefused).length;
    final waiting = _rows.where((row) => row.isDue).length - refused;
    if (waiting == _last.waiting && refused == _last.refused) return;
    _last = Leftovers(waiting: waiting, refused: refused);
    if (!_changes.isClosed) _changes.add(_last);
  }

  // The work

  /// The server answers again, so what has failed is tried at once.
  void onOnline() {
    if (_failures > 0) _wake();
  }

  void _wake() {
    if (_isStopped) return;
    _again?.cancel();
    _isWanted = true;
    _running ??= quietly(_run).onError((_, _) {}).whenComplete(() {
      _running = null;
      // Called for in the last moment.
      if (_isWanted) _wake();
    });
  }

  Future<void> _run() async {
    while (_isWanted && !_isStopped) {
      _isWanted = false;
      final wait = await _round();
      if (_isStopped) return;
      _failures = wait == null ? 0 : _failures + 1;
      if (wait == null) continue;
      final pause = waitAfter(_failures);
      _again = Timer(wait > pause ? wait : pause, _wake);
    }
  }

  /// Does what can be done. Null if nothing is left, or else how long to wait
  /// at least.
  Future<Duration?> _round() async {
    Duration? wait;
    void failed(Object error) {
      final limit = limitOf(error) ?? Duration.zero;
      if (wait == null || limit > wait!) wait = limit;
    }

    try {
      if (_scanFrom != null) await _scan();
      if (_rows.any((row) => row.isDue && row.eventId == null)) {
        if (!await _findLines()) failed(const Object());
      }
    } catch (error) {
      failed(error);
    }
    for (final row in [..._rows]) {
      if (_isStopped) return null;
      final id = row.eventId;
      if (id == null || !row.isDue || row.isRefused) continue;
      try {
        if (row.transactionId == null) await _deleteVersions(id);
        await _redact(id);
        _done(row, id);
      } on MatrixException catch (error) {
        if (error.error == MatrixError.M_FORBIDDEN) {
          row.isRefused = true;
          _write(() => _store.save(chatId, row));
          _tell();
        } else {
          failed(error);
        }
      } catch (error) {
        failed(error);
      }
    }
    return wait;
  }

  void _done(BotDeletion row, String id) {
    _gone.add(id);
    if (_gone.length > _mostGone) _gone.remove(_gone.first);
    _rows.remove(row);
    _write(() => _store.remove(row));
    _tell();
  }

  /// Also here at once: the news of it can get lost in a gap of the sync.
  Future<void> _redact(String id) async {
    final EventId? redaction;
    try {
      redaction = await _client
          .redactEvent(
            RoomId(chatId),
            EventId(id),
            _client.generateUniqueTransactionId(),
          )
          .timeout(_requestTimeout);
    } on MatrixException catch (error) {
      if (reasonOf(error) == RefusalReason.notFound) return;
      rethrow;
    }
    final room = _client.getRoomById(RoomId(chatId));
    if (redaction == null || room == null || _isStopped) return;
    await _client.applyLocally(
      room,
      JoinedRoomUpdate(
        timeline: TimelineUpdate(
          events: [
            MatrixEvent(
              type: EventTypes.Redaction,
              content: {},
              senderId: _client.userID!,
              eventId: redaction,
              originServerTs: DateTime.now(),
              redacts: EventId(id),
            ),
          ],
        ),
      ),
    );
  }

  /// The versions before the message: without it the server names none.
  Future<void> _deleteVersions(String id) async {
    final path =
        'v1/rooms/${Uri.encodeComponent(chatId)}/relations/'
        '${Uri.encodeComponent(id)}/${RelationshipTypes.edit}';
    String? from;
    for (var i = 0; i < _mostPages; i++) {
      final Map<String, Object?> page;
      try {
        page = await _client.ask(path, query: {'limit': '100', 'from': ?from});
      } on MatrixException catch (error) {
        // The message is gone, or the server knows no versions.
        if (const {
          RefusalReason.notFound,
          RefusalReason.notSupported,
        }.contains(reasonOf(error))) {
          return;
        }
        rethrow;
      }
      for (final event in _eventsIn(page)) {
        if (event.content.isNotEmpty) await _redact(event.eventId);
      }
      final next = page['next_batch'];
      if (next is! String || next == from) return;
      from = next;
    }
  }

  static List<MatrixEvent> _eventsIn(Map<String, Object?> page) => [
    if (page['chunk'] case final List<Object?> chunk)
      for (final json in chunk)
        if (json is Map<String, Object?>) ?_eventIn(json),
  ];

  static MatrixEvent? _eventIn(Map<String, Object?> json) {
    try {
      return MatrixEvent.fromJson(json);
    } catch (_) {
      return null;
    }
  }

  /// What was said in the chat after the event [until], newest first. The
  /// server is asked, since not everything has to be stored here.
  /// It starts at the position [from], or else at the end of the chat.
  Stream<MatrixEvent> _after(
    String until, {
    String? from,
    void Function()? onFound,
  }) async* {
    for (var i = 0; i < _mostPages; i++) {
      final page = await _client.ask(
        'v3/rooms/${Uri.encodeComponent(chatId)}/messages',
        query: {'dir': 'b', 'limit': '100', 'from': ?from},
      );
      for (final event in _eventsIn(page)) {
        if (event.eventId == until) {
          onFound?.call();
          return;
        }
        yield event;
      }
      final next = page['end'];
      if (next is! String || next == from) return;
      from = next;
    }
  }

  /// Notes everything that the bot has said since [_scanFrom].
  Future<void> _scan() async {
    final since = _scanFrom!;
    final wasPast = _isFormerPast;
    final said = <String>[];
    String? newest;
    await for (final event in _after(since)) {
      newest ??= event.eventId;
      if (event.senderId == bot &&
          event.stateKey == null &&
          event.type != EventTypes.Redaction &&
          event.content.isNotEmpty) {
        said.add(event.eventId);
      }
    }
    said.reversed.forEach(delete);
    // Another one can have begun earlier meanwhile.
    if (_scanFrom != since) return;
    _scanFrom = null;
    _isScanned = wasPast && _isFormerPast;
    if (_former case final former?) {
      _former = (since: newest ?? since, until: former.until);
    }
    _writeGuard();
    _endFormer();
  }

  /// Looks for lines of which it is not known whether they were sent. False if
  /// one can still turn up.
  Future<bool> _findLines() async {
    final open = [
      for (final row in _rows)
        if (row.isDue && row.eventId == null) row,
    ];
    final left = {...open};
    for (final after in {for (final row in open) row.after}) {
      // The oldest first: where nothing else tells, it is the first line after
      // the one that was the last then, not what the user has written since.
      final own = [
        await for (final event in _after(after))
          if (event.senderId == _client.userID && event.content.isNotEmpty)
            event,
      ].reversed;
      for (final event in own) {
        if (_rowOf(event.eventId) != null) continue;
        for (final row in left) {
          if (row.after == after && _isLine(row, event)) {
            _named(row, event.eventId);
            left.remove(row);
            break;
          }
        }
      }
    }
    var isDone = true;
    for (final row in left) {
      if (row.eventId != null) continue;
      if (_now().difference(row.notedAt).abs() < lineTime) {
        isDone = false;
      } else {
        lineNotSent(row);
      }
    }
    return isDone;
  }

  /// Tries once to delete everything, since nobody can do it later.
  Future<void> finish() async {
    takeOver();
    _scanFrom ??= _former?.since;
    for (final row in _rows) {
      row.isDue = true;
    }
    if (_scanFrom == null && _rows.every((row) => row.isRefused)) return;
    _tell();
    _wake();
    await _running?.timeout(const Duration(seconds: 10), onTimeout: () {});
  }

  Future<void> stop() async {
    _isStopped = true;
    _again?.cancel();
    _formerEnd?.cancel();
    // The lock must not wait for the server. What is not done is noted.
    await _running?.timeout(const Duration(seconds: 1), onTimeout: () {});
    await _writing;
    unawaited(_changes.close());
  }
}
