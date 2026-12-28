// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/matrix_client.dart';
import 'package:http/http.dart' as http;
import 'package:matrix/matrix.dart' show DeviceKeys, DeviceKeysList, SyncStatus;
import 'package:sqflite_common/sqlite_api.dart';

import 'fake_server.dart';
import 'storage.dart';

const _family = 'org.matrix.msc4140';
const _unstable = '/_matrix/client/unstable/$_family';

/// What a server has of a message that it sends later.
final class Waiting {
  Waiting(
    this.id,
    this.type,
    this.content,
    this.since,
    this.due, {
    this.room = roomId,
  });

  final String id;
  final String type;
  final Map<String, Object?> content;
  final DateTime since;
  final DateTime due;
  final String room;
}

/// Lets [server] send messages later as Synapse does: what is over it forgets,
/// and it knows a request again only until it is started anew.
///
/// It has a clock of its own, which stands still until a test moves it.
final class LaterServer {
  LaterServer(this.server) {
    offer();
    server
      ..date = now
      ..overrides['$_unstable/rooms/'] = _schedule
      ..overrides['$_unstable/delayed_events'] = _manage
      ..overrides['/rooms/${Uri.encodeComponent(roomId)}/messages'] = _history
      ..overrides['/rooms/${Uri.encodeComponent(roomId)}/send/'] = _send;
  }

  final FakeServer server;

  /// A fixed moment, so that no test depends on the day it runs. Where the
  /// client compares with its own messages, it has to be about now.
  static var start = _fixed;
  static final _fixed = DateTime.utc(2027, 3, 1, 10);

  static void startNow() => start = DateTime.fromMillisecondsSinceEpoch(
    DateTime.now().millisecondsSinceEpoch ~/ 60000 * 60000,
    isUtc: true,
  );
  var now = start;

  /// How long the test runs, whatever the clock says.
  var passed = Duration.zero;

  final waiting = <String, Waiting>{};

  /// Everything of the user in the chat, the oldest first.
  final chat = <Map<String, Object?>>[];
  final _answers = <String, String>{};
  final _sent = <String, String>{};
  var _count = 0;

  /// Whether it says at its time that it cannot send the next ones, and drops
  /// them.
  var drops = false;

  /// By the specification: what was cancelled is still known, and cancelling it
  /// again succeeds. Synapse forgets it.
  var keepsEnds = false;
  final _cancelled = <String, Waiting>{};
  final _dropped = <String, Waiting>{};

  /// What it says of one that it does not have any more.
  Object? end;

  /// Changes what it says about all that waits.
  Object? Function(List<Map<String, Object?>> entries)? lies;

  /// How often it was asked for all that waits.
  var listed = 0;

  /// Every request that changes something for later, as "cancel" and so on.
  final changes = <String>[];

  void offer({
    bool isOffered = true,
    bool isListed = true,
    int most = 100,
    Duration longest = const Duration(days: 90),
    bool isStable = false,
  }) {
    server.overrides['/_matrix/client/versions'] = (_) => (
      200,
      {
        'versions': [if (isListed) 'v1.17' else 'v1.20'],
        'unstable_features': {
          if (isListed && isOffered) _family: true,
          if (isStable) '$_family.stable': true,
        },
      },
    );
    server.overrides['/capabilities'] = (_) => (
      200,
      {
        'capabilities': {
          if (isOffered)
            isListed && !isStable
                ? '$_family.delayed_events'
                : 'm.delayed_events': {
              'max_delay_ms': longest.inMilliseconds,
              'max_scheduled': most,
            },
        },
      },
    );
    if (!isListed || isStable) {
      server.overrides['/rooms/${Uri.encodeComponent(roomId)}'
              '/delayed_event/'] =
          _schedule;
      server.overrides['/delayed_events/'] = _manage;
    }
  }

  /// It forgets which requests it has answered.
  void restart() => _answers.clear();

  (int, Object) _schedule(Call call) {
    final transaction = call.path.split('/').last;
    changes.add('schedule');
    final id = _answers[transaction] ??= () {
      final id = 'syd_${_count++}';
      waiting[id] = Waiting(
        id,
        Uri.decodeComponent(call.path.split('/').reversed.elementAt(1)),
        call.body['content']! as Map<String, Object?>,
        now,
        now.add(Duration(milliseconds: call.body['delay_ms']! as int)),
      );
      return id;
    }();
    return (200, {'delay_id': id});
  }

  static const _end = {'finalised_ts': 1};

  /// Another device of the user cancels it.
  void cancelElsewhere(String id) => _cancelled[id] = waiting.remove(id)!;

  Map<String, Object?> _entry(Waiting event) => {
    'delay_id': event.id,
    'room_id': event.room,
    'type': event.type,
    'delay': event.due.difference(event.since).inMilliseconds,
    'running_since': event.since.millisecondsSinceEpoch,
    'content': event.content,
  };

  (int, Object) _manage(Call call) {
    final parts = call.path.split('delayed_events').last.split('/');
    if (parts.length < 2) {
      listed++;
      final entries = [for (final event in waiting.values) _entry(event)];
      return (200, {'delayed_events': lies?.call(entries) ?? entries});
    }
    final id = Uri.decodeComponent(parts[1]);
    if (call.method == 'POST') changes.add(parts[2]);
    final event = waiting[id];
    if (event == null) {
      if (end != null && call.method == 'GET') {
        return (200, {..._entry(_dropped[id]!), 'finalised': end});
      }
      final ended = keepsEnds ? _cancelled[id] : null;
      if (ended == null) return (404, {'errcode': 'M_NOT_FOUND'});
      return switch (parts.elementAtOrNull(2)) {
        null => (200, {..._entry(ended), 'finalised': _end}),
        'cancel' => (200, <String, Object?>{}),
        _ => (409, {'errcode': 'M_UNKNOWN'}),
      };
    }
    if (call.method == 'GET') return (200, _entry(event));
    waiting.remove(id);
    if (parts[2] == 'cancel') _cancelled[id] = event;
    if (parts[2] == 'send') deliver(event);
    return (200, <String, Object?>{});
  }

  /// Puts [event] into the chat and tells of it.
  void deliver(Waiting event, {bool isTold = true}) {
    final json = {
      'type': event.type,
      'content': event.content,
      'sender': userId,
      'event_id': '\$later${chat.length}',
      'origin_server_ts': now.millisecondsSinceEpoch,
      'unsigned': <String, Object?>{'$_family.delay_id': event.id},
    };
    chat.add(json);
    if (isTold) server.pushRoom(timeline: [_copy(json)]);
  }

  static Map<String, Object?> _copy(Map<String, Object?> json) =>
      jsonDecode(jsonEncode(json)) as Map<String, Object?>;

  (int, Object) _send(Call call) {
    final [..., type, transaction] = call.path.split('/');
    final id = _sent[transaction] ??= () {
      final id = '\$sent${chat.length}';
      final json = {
        'type': Uri.decodeComponent(type),
        'content': call.body,
        'sender': userId,
        'event_id': id,
        'origin_server_ts': now.millisecondsSinceEpoch,
        'unsigned': <String, Object?>{'transaction_id': transaction},
      };
      chat.add(json);
      server.pushRoom(timeline: [_copy(json)]);
      return id;
    }();
    return (200, {'event_id': id});
  }

  (int, Object) _history(Call call) {
    final from = int.tryParse(call.url.queryParameters['from'] ?? '') ?? 0;
    final events = [...chat.reversed.skip(from).take(50)];
    return (
      200,
      {
        'chunk': [for (final event in events) _copy(event)],
        'start': '$from',
        if (from + 50 < chat.length) 'end': '${from + 50}',
      },
    );
  }

  /// Time goes by, and what is due goes out.
  void goOn(Duration time, {bool isTold = true}) {
    passed += time;
    server.date = now = now.add(time);
    final inOrder = [...waiting.values]..sort((a, b) => a.due.compareTo(b.due));
    for (final event in inOrder) {
      if (event.due.isAfter(now)) continue;
      waiting.remove(event.id);
      drops ? _dropped[event.id] = event : deliver(event, isTold: isTold);
    }
  }

  /// Somebody sets its clock.
  void setClock(Duration ahead) => server.date = now = now.add(ahead);

  /// What is in the chat of the user, as others read it, but for deleted ones.
  List<Object?> get texts => [
    for (final event in chat)
      (event['content']! as Map<String, Object?>)['body'],
  ];
}

/// The way of one device to the server, which can break anywhere.
final class LaterLine extends http.BaseClient {
  LaterLine(this.server);

  final FakeServer server;

  /// Requests that are still on their way after the device has given them up.
  final late = <http.Request Function()>[];

  /// Whether the next watched request gets there only with [arrive].
  var isSlow = false;

  Future<void> arrive() async {
    final all = [...late];
    late.clear();
    for (final request in all) {
      await server.send(request());
    }
  }

  /// Called around each request that has to do with messages for later, sends a
  /// file, or puts a message into the chat. What it throws is what the device sees.
  Future<void> Function(http.BaseRequest request, {required bool isAnswered})?
  onPoint;
  final _cut = Completer<void>();
  bool get isCut => _cut.isCompleted;

  /// The program has ended: nothing gets through any more.
  void cut() {
    if (!isCut) _cut.complete();
  }

  static bool _isWatched(Uri url) =>
      url.path.contains('delayed_event') ||
      url.path.contains('/send/') ||
      url.path.endsWith('/upload') && url.path.contains('/media/');

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final isWatched = _isWatched(request.url);
    if (isWatched) await onPoint?.call(request, isAnswered: false);
    if (isCut) throw const SocketException('cut');
    if (isWatched && isSlow) {
      isSlow = false;
      final bytes = await request.finalize().toBytes();
      late.add(
        () => http.Request(request.method, request.url)
          ..headers.addAll(request.headers)
          ..bodyBytes = bytes,
      );
      throw const SocketException('too slow');
    }
    final answer = await server.send(request);
    if (isWatched) await onPoint?.call(request, isAnswered: true);
    if (isCut) throw const SocketException('cut');
    return answer;
  }

  /// The server lives on, but does not wait for this one any more.
  @override
  void close() => server.close();
}

/// Tells of every change of the messages for later in a database, once it is
/// written.
final class WatchedDatabase implements Database {
  WatchedDatabase(this._db, this._onWritten, {this.isOfFiles = false});

  final Database _db;

  /// Then every change counts, also what is done together.
  final bool isOfFiles;
  final Future<void> Function() _onWritten;

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final result = await _db.insert(
      table,
      values,
      conflictAlgorithm: conflictAlgorithm,
    );
    if (table == 'scheduled' || isOfFiles) await _onWritten();
    return result;
  }

  @override
  Future<int> update(
    String table,
    Map<String, Object?> values, {
    String? where,
    List<Object?>? whereArgs,
    ConflictAlgorithm? conflictAlgorithm,
  }) async {
    final result = await _db.update(
      table,
      values,
      where: where,
      whereArgs: whereArgs,
      conflictAlgorithm: conflictAlgorithm,
    );
    if (isOfFiles) await _onWritten();
    return result;
  }

  @override
  Future<int> rawInsert(String sql, [List<Object?>? arguments]) async {
    final result = await _db.rawInsert(sql, arguments);
    if (sql.startsWith('INSERT INTO scheduled')) await _onWritten();
    return result;
  }

  @override
  Future<int> rawUpdate(String sql, [List<Object?>? arguments]) async {
    final result = await _db.rawUpdate(sql, arguments);
    if (sql.startsWith('UPDATE scheduled')) await _onWritten();
    return result;
  }

  @override
  Future<int> delete(
    String table, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    final result = await _db.delete(table, where: where, whereArgs: whereArgs);
    if (table == 'scheduled' || isOfFiles) await _onWritten();
    return result;
  }

  @override
  Future<T> transaction<T>(
    Future<T> Function(Transaction t) action, {
    bool? exclusive,
  }) async {
    final result = await _db.transaction(action, exclusive: exclusive);
    if (isOfFiles) await _onWritten();
    return result;
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) => _db.query(
    table,
    columns: columns,
    where: where,
    whereArgs: whereArgs,
    orderBy: orderBy,
    limit: limit,
  );

  @override
  Future<List<Map<String, Object?>>> rawQuery(
    String sql, [
    List<Object?>? arguments,
  ]) => _db.rawQuery(sql, arguments);

  @override
  Future<void> execute(String sql, [List<Object?>? arguments]) =>
      _db.execute(sql, arguments);

  @override
  Future<void> close() => _db.close();

  /// Whatever else the store needs has to be added here.
  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A device of the user with its files, on [LaterServer].
final class LaterDevice {
  LaterDevice(this.later, this.storage);

  final LaterServer later;
  final Storage storage;
  late LaterLine line;
  late MatrixAccount account;

  /// Where it is.
  LocalZone zone = const LocalZone(_utc);
  static Duration _utc(DateTime _) => Duration.zero;

  /// How far its clock is ahead.
  var clockError = Duration.zero;

  /// Called after each write.
  Future<void> Function()? onWritten;

  /// The same for the files.
  Future<void> Function()? onFileWritten;

  /// The databases by their names, to look into them.
  final opened = <String, Database>{};

  /// What lies here of files: which message each belongs to, whether it is
  /// still to be sent, and its bytes.
  Future<List<({String messageId, bool isUnsent})>> files() async => [
    for (final row in await opened['matrix_files']!.query(
      'files',
      orderBy: 'id',
    ))
      (
        messageId: row['message_id']! as String,
        isUnsent: row['is_unsent'] == 1,
      ),
  ];

  ScheduledMessages get scheduled => account.scheduled;
  MatrixClient get client => account.sdkClient! as MatrixClient;

  Future<void> open({
    DeviceProfile profile = const PersonalProfile(),
    Set<String>? chosenChats,
    int fileBudget = 1000 * 1000 * 1000,
  }) async {
    line = LaterLine(later.server);
    account = await MatrixAccount.open(
      profile: profile,
      chosenChats: chosenChats,
      fileBudget: fileBudget,
      openDatabase: (name) async {
        final db = await storage.open(name);
        opened[name] = db;
        return switch (name) {
          'matrix_work' => WatchedDatabase(db, () async => onWritten?.call()),
          'matrix_files' => WatchedDatabase(
            db,
            () async => onFileWritten?.call(),
            isOfFiles: true,
          ),
          _ => db,
        };
      },
      openSearchIndex: storage.openIndex,
      httpClient: line,
      allowLoopbackHttp: true,
      now: () => LaterServer.start.add(later.passed + clockError),
      loadLibrary: loadLibrary,
      scheduleTiming: (
        gap: Duration.zero,
        elapsed: () => later.passed,
        zone: zone,
      ),
    );
  }

  /// As if the server had named a second device of the user.
  void haveSecond() {
    final own = client.userDeviceKeys[client.userID!] ??= DeviceKeysList(
      client.userID!,
      client,
    );
    own.deviceKeys['OTHER'] = DeviceKeys.fromJson({
      'user_id': userId,
      'device_id': 'OTHER',
      'algorithms': <String>[],
      'keys': <String, String>{},
      'signatures': <String, Object?>{},
    }, client);
  }

  static var _marks = 1000;

  /// Until all news are here, and everything is done that can be done now.
  Future<void> settle() async {
    final mark = _marks++;
    var hasCome = false;
    final coming = client.onSync.stream.listen((sync) {
      hasCome |= sync.deviceOneTimeKeysCount?['signed_curve25519'] == mark;
    });
    final done = client.onSyncStatus.stream
        .firstWhere((s) => hasCome && s.status == SyncStatus.finished)
        .timeout(const Duration(seconds: 20));
    later.server.push({
      'device_one_time_keys_count': {'signed_curve25519': mark},
    });
    done.ignore();
    try {
      // Nothing more comes to a program that has ended meanwhile.
      await Future.any([done, line._cut.future]);
    } finally {
      await coming.cancel();
    }
    if (!line.isCut) await account.scheduled.settled();
  }

  Future<void> goOn(Duration time) async {
    later.goOn(time);
    await settle();
  }
}
