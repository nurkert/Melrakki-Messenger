// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'attachment_event.dart' show waitingFiles;

/// How far a message from here has come. The names are in the database.
///
/// Each is written before what it stands for is asked of the server, so that
/// after an end of the program it is never forgotten that something may have
/// happened.
enum RowState {
  /// The server cannot have it.
  waiting,

  /// The server may have it.
  handing,

  /// The server has said so.
  scheduled,

  /// The server may have cancelled it, for [ScheduledRow.next].
  cancelling,

  /// It may be among the usual messages of the chat.
  posting,

  missed,
  notSent,

  /// The server has said so once, and does not have it any more before its time.
  gone,
  sentEarly,
}

/// What follows when a message was taken back.
sealed class NextStep {
  const NextStep();

  static NextStep? _read(Object? text) {
    if (text is! String) return null;
    final json = jsonDecode(text) as Map<String, Object?>;
    return switch (json) {
      {
        'content': final Map<String, Object?> content,
        'due': final int due,
        'offset': final int offset,
      } =>
        Replace(
          content,
          due: DateTime.fromMillisecondsSinceEpoch(due, isUtc: true),
          offset: Duration(milliseconds: offset),
        ),
      _ => const SendNow(),
    };
  }

  Map<String, Object?> _toJson();
}

/// It is scheduled again with this.
final class Replace extends NextStep {
  const Replace(this.content, {required this.due, required this.offset});

  final Map<String, Object?> content;
  final DateTime due;
  final Duration offset;

  @override
  Map<String, Object?> _toJson() => {
    'content': content,
    'due': due.millisecondsSinceEpoch,
    'offset': offset.inMilliseconds,
  };
}

/// It goes out as a usual message.
final class SendNow extends NextStep {
  const SendNow();

  @override
  Map<String, Object?> _toJson() => const {};
}

/// The master key of somebody and the devices that a message was encrypted for,
/// by the ID of the person.
typedef Recipients = Map<String, ({String? identity, Set<String> devices})>;

/// A message that this device has scheduled, as it is stored.
final class ScheduledRow {
  const ScheduledRow({
    required this.id,
    required this.chatId,
    required this.state,
    required this.due,
    required this.offset,
    required this.content,
    required this.target,
    this.transaction,
    this.delayId,
    this.sealed,
    this.leftAt,
    this.recipients,
    this.next,
    this.problem,
    this.isChangeLost = false,
    this.isTold = false,
  });

  factory ScheduledRow._read(Map<String, Object?> row) {
    Map<String, Object?>? map(String column) => switch (row[column]) {
      final String text => jsonDecode(text) as Map<String, Object?>,
      _ => null,
    };
    final target = map('target')!;
    final sealed = map('sealed');
    final leftAt = row['left_at'] as int?;
    return ScheduledRow(
      id: row['id']! as String,
      chatId: row['chat_id']! as String,
      // One that this version does not know is looked for before anything is done
      // with it.
      state: RowState.values.asNameMap()[row['state']] ?? RowState.notSent,
      due: DateTime.fromMillisecondsSinceEpoch(
        row['due_at']! as int,
        isUtc: true,
      ),
      offset: Duration(milliseconds: row['chosen_offset']! as int),
      content: map('content')!,
      target: SendTarget(
        replyTo: target['replyTo'] as String?,
        threadId: target['threadId'] as String?,
      ),
      transaction: row['transaction_id'] as String?,
      delayId: row['delay_id'] as String?,
      sealed: sealed == null
          ? null
          : (
              type: sealed['type']! as String,
              content: sealed['content']! as Map<String, Object?>,
            ),
      leftAt: leftAt == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(leftAt, isUtc: true),
      recipients: map('recipients')?.map((user, value) {
        final of = value! as Map<String, Object?>;
        return MapEntry(user, (
          identity: of['identity'] as String?,
          devices: {...(of['devices']! as List).cast<String>()},
        ));
      }),
      next: NextStep._read(row['next']),
      problem: _readProblem(row['problem'] as String?),
      isChangeLost: row['is_change_lost'] == 1,
      isTold: row['is_told'] == 1,
    );
  }

  static AccountException? _readProblem(String? text) {
    if (text == null) return null;
    final names = text.split(' ');
    return AccountException(
      AccountFailure.values.asNameMap()[names.first] ??
          AccountFailure.unexpected,
      RefusalReason.values.asNameMap()[names.elementAtOrNull(1)],
    );
  }

  final String id;
  final String chatId;
  final RowState state;
  final DateTime due;

  /// How far the clocks here were ahead of UTC at [due].
  final Duration offset;

  /// As it was before it was encrypted, with what it answers.
  final Map<String, Object?> content;
  final SendTarget target;

  /// Of the last request to schedule or send it.
  final String? transaction;

  /// How the server calls it.
  final String? delayId;

  /// As it was handed over.
  final ({String type, Map<String, Object?> content})? sealed;

  /// When it first may have left this device, by the clock of the server.
  final DateTime? leftAt;
  final Recipients? recipients;

  /// With [RowState.cancelling]. Null if it goes for good.
  final NextStep? next;
  final AccountException? problem;
  final bool isChangeLost;
  final bool isTold;

  /// Whether its files lie here, under its [id].
  bool get hasFiles => content[waitingFiles] is String;

  /// With other words from the beginning: the server has nothing of it.
  ScheduledRow anew({
    Map<String, Object?>? content,
    DateTime? due,
    Duration? offset,
    AccountException? problem,
    RowState state = RowState.waiting,
    String? transaction,
    DateTime? leftAt,
  }) => ScheduledRow(
    id: id,
    chatId: chatId,
    state: state,
    due: due ?? this.due,
    offset: offset ?? this.offset,
    content: content ?? this.content,
    target: target,
    transaction: transaction,
    leftAt: leftAt,
    problem: problem,
  );

  /// The same message in another [state]. What is not named stays, but for
  /// [next] and [problem].
  ScheduledRow become(
    RowState state, {
    Map<String, Object?>? content,
    DateTime? due,
    Duration? offset,
    String? transaction,
    String? delayId,
    ({String type, Map<String, Object?> content})? sealed,
    DateTime? leftAt,
    Recipients? recipients,
    NextStep? next,
    AccountException? problem,
    bool isChangeLost = false,
    bool isTold = false,
  }) => ScheduledRow(
    id: id,
    chatId: chatId,
    state: state,
    due: due ?? this.due,
    offset: offset ?? this.offset,
    content: content ?? this.content,
    target: target,
    transaction: transaction ?? this.transaction,
    delayId: delayId ?? this.delayId,
    sealed: sealed ?? this.sealed,
    leftAt: leftAt ?? this.leftAt,
    recipients: recipients ?? this.recipients,
    next: next,
    problem: problem,
    isChangeLost: isChangeLost,
    isTold: isTold,
  );

  Map<String, Object?> _toRow() => {
    'id': id,
    'chat_id': chatId,
    'state': state.name,
    'due_at': due.millisecondsSinceEpoch,
    'chosen_offset': offset.inMilliseconds,
    'content': jsonEncode(content),
    'target': jsonEncode({
      'replyTo': target.replyTo,
      'threadId': target.threadId,
    }),
    'transaction_id': transaction,
    'delay_id': delayId,
    'sealed': switch (sealed) {
      null => null,
      (:final type, :final content) => jsonEncode({
        'type': type,
        'content': content,
      }),
    },
    'left_at': leftAt?.millisecondsSinceEpoch,
    'recipients': switch (recipients) {
      null => null,
      final all => jsonEncode({
        for (final MapEntry(:key, :value) in all.entries)
          key: {
            'identity': value.identity,
            'devices': [...value.devices],
          },
      }),
    },
    'next': switch (next) {
      null => null,
      final next => jsonEncode(next._toJson()),
    },
    'problem': switch (problem) {
      null => null,
      AccountException(:final failure, :final reason) => [
        failure.name,
        ?reason?.name,
      ].join(' '),
    },
    'is_change_lost': isChangeLost ? 1 : 0,
    'is_told': isTold ? 1 : 0,
  };
}

/// The messages that this device has scheduled, in the database of the
/// unfinished work. What other devices have scheduled is never stored.
final class ScheduledStore {
  ScheduledStore._(this._db, this._rows, this.limits, this._now);

  /// Step 5 of the store, see `work_store.dart`.
  static Future<void> create(Transaction t) async {
    // Ready for the encrypted sync, as the drafts were.
    await t.execute(
      'CREATE TABLE scheduled ('
      'id TEXT PRIMARY KEY, '
      'account_id TEXT NOT NULL, chat_id TEXT NOT NULL, '
      'version INTEGER NOT NULL, changed_at INTEGER NOT NULL, '
      'device_id TEXT NOT NULL, is_deleted INTEGER NOT NULL, '
      'state TEXT NOT NULL, due_at INTEGER NOT NULL, '
      'chosen_offset INTEGER NOT NULL, content TEXT NOT NULL, '
      'target TEXT NOT NULL, transaction_id TEXT, delay_id TEXT, '
      'sealed TEXT, left_at INTEGER, recipients TEXT, next TEXT, '
      'problem TEXT, is_change_lost INTEGER NOT NULL, '
      'is_told INTEGER NOT NULL)',
    );
    // What the server said last, so that it is offered without a connection.
    await t.execute(
      'CREATE TABLE schedule_limits ('
      'account_id TEXT PRIMARY KEY, longest INTEGER NOT NULL, '
      'most INTEGER NOT NULL, is_listed INTEGER NOT NULL)',
    );
  }

  static Future<ScheduledStore> open(
    Database db, {
    required DateTime Function() now,
  }) async {
    final limits = (await db.query('schedule_limits')).firstOrNull;
    return ScheduledStore._(
      db,
      {
        for (final row in await db.query('scheduled', orderBy: 'due_at, id'))
          row['id']! as String: ScheduledRow._read(row),
      },
      limits == null
          ? null
          : ScheduleLimits(
              longest: Duration(milliseconds: limits['longest']! as int),
              most: limits['most']! as int,
              isListed: limits['is_listed'] == 1,
            ),
      now,
    );
  }

  final Database _db;
  final DateTime Function() _now;
  final Map<String, ScheduledRow> _rows;
  ScheduleLimits? limits;

  /// Told when rows went that nobody has cancelled.
  void Function()? onCleared;

  /// Whose they are, and which device writes them.
  ({String accountId, String deviceId})? owner;

  Iterable<ScheduledRow> get rows => _rows.values;
  ScheduledRow? operator [](String id) => _rows[id];

  /// All of them or none, whenever the program ends.
  Future<void> add(List<ScheduledRow> rows) async {
    final (:accountId, :deviceId) = owner!;
    final values = [
      for (final row in rows)
        {
          ...row._toRow(),
          'account_id': accountId,
          'version': 1,
          'changed_at': _now().millisecondsSinceEpoch,
          'device_id': deviceId,
          'is_deleted': 0,
        },
    ];
    // At once, so that [clear] takes them along.
    for (final row in rows) {
      _rows[row.id] = row;
    }
    final names = values.first.keys;
    final places = '(${names.map((_) => '?').join(', ')})';
    try {
      await _db.rawInsert(
        'INSERT INTO scheduled (${names.join(', ')}) '
        'VALUES ${values.map((_) => places).join(', ')}',
        [for (final row in values) ...row.values],
      );
    } catch (_) {
      for (final row in rows) {
        _rows.remove(row.id);
      }
      rethrow;
    }
  }

  /// Never brings back one that was removed. False then.
  Future<bool> save(ScheduledRow row) async {
    if (!_rows.containsKey(row.id)) return false;
    final values = row._toRow()..remove('id');
    final count = await _db.rawUpdate(
      'UPDATE scheduled SET version = version + 1, '
      'changed_at = max(changed_at + 1, ?), '
      '${values.keys.map((name) => '$name = ?').join(', ')} WHERE id = ?',
      [_now().millisecondsSinceEpoch, ...values.values, row.id],
    );
    if (count == 0 || !_rows.containsKey(row.id)) return false;
    _rows[row.id] = row;
    return true;
  }

  Future<void> remove(String id) async {
    await _db.delete('scheduled', where: 'id = ?', whereArgs: [id]);
    _rows.remove(id);
  }

  Future<void> setLimits(ScheduleLimits? value) async {
    if (value == limits) return;
    limits = value;
    if (value == null) {
      await _db.delete('schedule_limits');
      return;
    }
    await _db.insert('schedule_limits', {
      'account_id': owner!.accountId,
      'longest': value.longest.inMilliseconds,
      'most': value.most,
      'is_listed': value.isListed ? 1 : 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  /// The message keys that open what still waits. Whoever shortens or deletes
  /// keys leaves these, see [KeptSweep]: they open nothing else.
  Set<String> get keysInUse => {
    for (final row in rows)
      if (row.sealed?.content['session_id'] case final String id) id,
  };

  /// For a workplace device: nothing stays of chats that [goes] names. The
  /// caller deletes the rows for good.
  Future<void> removeChats(bool Function(String chatId) goes) async {
    for (final row in [...rows]) {
      if (goes(row.chatId)) await remove(row.id);
    }
    onCleared?.call();
  }

  Future<void> clear() async {
    _rows.clear();
    limits = null;
    onCleared?.call();
    await _db.delete('scheduled');
    await _db.delete('schedule_limits');
  }
}
