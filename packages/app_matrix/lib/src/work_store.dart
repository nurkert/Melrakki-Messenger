// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';

import 'package:app_core/app_core.dart';
import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'bot_chat_store.dart';
import 'bot_login_store.dart';
import 'bridge_store.dart';
import 'scheduled_store.dart';
import 'schema_steps.dart';
import 'shared_store.dart';

/// What the queue of [StoredAction]s does. The names are in the database.
enum ActionKind {
  delete,
  takeBackReaction,
  pin,
  unpin,
  read,
  markUnread,

  /// A choice in a poll that can still change, see `ActionQueue.holdVote`.
  vote,
}

/// Something to tell the server that the SDK would forget while offline.
final class StoredAction {
  const StoredAction({
    required this.id,
    required this.chatId,
    required this.kind,
    this.target = '',
    this.value,
    this.lane,
    this.hasFailed = false,
  });

  /// Goes to the server with it, which so does nothing twice.
  final String id;
  final String chatId;
  final ActionKind kind;

  /// The event it is about. With [ActionKind.read] none if only the mark for an
  /// unread chat is to go.
  final String target;

  /// The reason with [ActionKind.delete], [public] with [ActionKind.read], the
  /// chosen answers as JSON with [ActionKind.vote].
  final String? value;

  /// What was read with [ActionKind.read]: [mainLane], the first message of a
  /// thread, or null for everything. With [ActionKind.delete] the transaction of
  /// the message that takes its place, without which it stays.
  final String? lane;
  final bool hasFailed;

  static const public = 'public';

  /// As the server calls it. No event has such an ID.
  static const mainLane = 'main';

  StoredAction withFailure({required bool hasFailed}) => StoredAction(
    id: id,
    chatId: chatId,
    kind: kind,
    target: target,
    value: value,
    lane: lane,
    hasFailed: hasFailed,
  );
}

/// Our own unfinished work of an account: drafts, what the server has not been
/// told yet, what goes out later, the chats the user has asked to join, those that
/// others have ended, the pinned chats, and what is remembered of the lanes.
final class WorkStore {
  WorkStore._(
    this._db,
    this._now,
    this.shared,
    this.scheduled,
    this.bridges,
    this.botChats,
    this.botLogins,
    this.actions,
    this.asked,
    this.endings,
    this._unknownEndings, {
    required this._hasMoved,
  });

  /// New ones go to the end. Their numbers are given at the merge.
  @visibleForTesting
  static const steps = <SchemaStep>[
    _createFirst,
    _shareDrafts,
    _addLanes,
    _rememberLanes,
    ScheduledStore.create,
    BridgeStore.create,
    BotChatStore.create,
    BotLoginStore.create,
    BotChatStore.addGroupRooms,
    BotLoginStore.addReader,
  ];

  final Database _db;
  final DateTime Function() _now;

  /// Holds the drafts, and all else that the devices of an account may share.
  final SharedStore shared;

  /// What this device has the server send later.
  final ScheduledStore scheduled;

  /// The bridges that the user has confirmed.
  final BridgeStore bridges;

  /// The chats with their bots, and what has to be deleted there.
  final BotChatStore botChats;

  /// What those have said about the accounts of the user.
  final BotLoginStore botLogins;

  /// As they were when the store was opened, oldest first.
  final List<StoredAction> actions;

  /// The names of the chats the user has asked to join, by their IDs. The SDK
  /// drops what the server says about them, which it does only once.
  final Map<String, String?> asked;

  /// What the user has not dismissed yet, by the IDs of the chats.
  final Map<String, ChatEnding> endings;

  /// The chats whose ending only a newer version of the app knows. As with
  /// unknown actions, the rows wait for it, but they go like all others.
  final Map<String, DateTime> _unknownEndings;

  bool _hasEnded(String chatId) =>
      endings.containsKey(chatId) || _unknownEndings.containsKey(chatId);

  /// Whether the drafts of an earlier version were taken over, see
  /// [moveDrafts].
  bool _hasMoved;

  static Future<WorkStore> open(
    Database db, {
    DateTime Function() now = DateTime.now,
  }) async {
    await takeSteps(db, steps);
    final actions = ActionKind.values.asNameMap();
    final kinds = EndingKind.values.asNameMap();
    final ended = await db.query('ended_chats', orderBy: 'time');
    return WorkStore._(
      db,
      now,
      await SharedStore.open(db),
      await ScheduledStore.open(db, now: now),
      BridgeStore(db, now: now),
      await BotChatStore.open(db),
      BotLoginStore(db),
      [
        for (final row in await db.query('actions', orderBy: 'position'))
          if (actions[row['kind']] case final kind?)
            StoredAction(
              id: row['id']! as String,
              chatId: row['chat_id']! as String,
              kind: kind,
              target: row['target']! as String,
              value: row['value'] as String?,
              lane: row['lane'] as String?,
              hasFailed: row['has_failed'] == 1,
            ),
      ],
      {
        for (final row in await db.query('asked_chats'))
          row['chat_id']! as String: row['name'] as String?,
      },
      {
        for (final row in ended)
          if (kinds[row['kind']] case final kind?)
            row['chat_id']! as String: ChatEnding(
              chatId: row['chat_id']! as String,
              kind: kind,
              name: row['name'] as String?,
              by: Person(row['by_id']! as String, row['by_name']! as String),
              reason: row['reason'] as String?,
              time: DateTime.fromMillisecondsSinceEpoch(row['time']! as int),
            ),
      },
      {
        for (final row in ended)
          if (!kinds.containsKey(row['kind']))
            row['chat_id']! as String: DateTime.fromMillisecondsSinceEpoch(
              row['time']! as int,
            ),
      },
      hasMoved: (await db.query('moved')).isNotEmpty,
    );
  }

  static Future<void> _createFirst(Transaction t) async {
    // Ready for the encrypted sync: see "Stored data" in the plan.
    await t.execute(
      'CREATE TABLE drafts ('
      'id TEXT PRIMARY KEY DEFAULT (lower(hex(randomblob(16)))), '
      'account_id TEXT NOT NULL, chat_id TEXT NOT NULL, '
      'version INTEGER NOT NULL, changed_at INTEGER NOT NULL, '
      'device_id TEXT NOT NULL, is_deleted INTEGER NOT NULL, '
      'text TEXT NOT NULL, reply_to TEXT, edit_of TEXT, '
      'UNIQUE (account_id, chat_id))',
    );
    await t.execute(
      'CREATE TABLE actions (position INTEGER PRIMARY KEY AUTOINCREMENT, '
      'id TEXT NOT NULL UNIQUE, chat_id TEXT NOT NULL, '
      'kind TEXT NOT NULL, target TEXT NOT NULL, value TEXT, '
      'has_failed INTEGER NOT NULL)',
    );
    await t.execute(
      'CREATE TABLE asked_chats (chat_id TEXT PRIMARY KEY, name TEXT)',
    );
    await t.execute(
      'CREATE TABLE ended_chats (chat_id TEXT PRIMARY KEY, '
      'kind TEXT NOT NULL, name TEXT, by_id TEXT NOT NULL, '
      'by_name TEXT NOT NULL, reason TEXT, time INTEGER NOT NULL)',
    );
  }

  /// The drafts become shared records. They keep their IDs, versions and times.
  static Future<void> _shareDrafts(Transaction t) async {
    // In SQL alone, so that no later change of the code changes this step.
    await t.execute(
      'CREATE TABLE shared ('
      'id TEXT PRIMARY KEY DEFAULT (lower(hex(randomblob(16)))), '
      'account_id TEXT NOT NULL, kind TEXT NOT NULL, key TEXT NOT NULL, '
      'value TEXT, version INTEGER NOT NULL, changed_at INTEGER NOT NULL, '
      'device_id TEXT NOT NULL, is_deleted INTEGER NOT NULL, '
      'seen TEXT, unknown TEXT, shared_at INTEGER, shared_by TEXT, '
      'others TEXT, known TEXT, UNIQUE (account_id, kind, key))',
    );
    await t.execute(
      'INSERT INTO shared (id, account_id, kind, key, value, version, '
      'changed_at, device_id, is_deleted) '
      "SELECT id, account_id, 'drafts', chat_id, "
      "CASE is_deleted WHEN 0 THEN json_object('text', text, "
      "'replyTo', reply_to, 'editOf', edit_of, 'threadId', NULL, "
      "'behind', NULL) END, "
      'version, max(changed_at, 1), device_id, is_deleted FROM drafts',
    );
    await t.execute('DROP TABLE drafts');
    // What was taken over from another database file.
    await t.execute('CREATE TABLE moved (name TEXT PRIMARY KEY)');
  }

  /// Lanes can be read one by one.
  static Future<void> _addLanes(Transaction t) =>
      t.execute('ALTER TABLE actions ADD COLUMN lane TEXT');

  static Future<void> _rememberLanes(Transaction t) async {
    // Ready for the encrypted sync, as the drafts were.
    await t.execute(
      'CREATE TABLE lanes ('
      'id TEXT PRIMARY KEY DEFAULT (lower(hex(randomblob(16)))), '
      'account_id TEXT NOT NULL, chat_id TEXT NOT NULL, '
      'kind TEXT NOT NULL, lane_key TEXT NOT NULL, '
      'version INTEGER NOT NULL, changed_at INTEGER NOT NULL, '
      'device_id TEXT NOT NULL, is_deleted INTEGER NOT NULL, '
      'finished_after TEXT, UNIQUE (account_id, chat_id, kind, lane_key))',
    );
    // How many columns there are depends on the device, so they stay on it.
    await t.execute(
      'CREATE TABLE lane_columns ('
      'account_id TEXT NOT NULL, chat_id TEXT NOT NULL, '
      'kind TEXT NOT NULL, lane_key TEXT NOT NULL, '
      'place INTEGER NOT NULL, used_at INTEGER NOT NULL, '
      'PRIMARY KEY (account_id, chat_id, kind, lane_key))',
    );
  }

  static SharedPlace _placeOf(String accountId, String chatId) =>
      (accountId: accountId, kind: SharedKind.drafts, key: chatId);

  static Draft? _draftIn(LocalRecord? row) => switch (row?.record.value) {
    null => null,
    final value => Draft.fromJson(value),
  };

  Draft? draftOf(String accountId, String chatId) =>
      _draftIn(shared[_placeOf(accountId, chatId)]);

  /// By their chats.
  Map<String, Draft> draftsOf(String accountId) => {
    for (final MapEntry(:key, value: row)
        in shared.of(accountId, SharedKind.drafts).entries)
      key: ?_draftIn(row),
  };

  /// Completes once it is written, see [SharedStore.put]. That does not wait
  /// for the pause if it [isUrgent].
  Future<void> saveDraft(
    String accountId,
    String chatId,
    Draft? draft, {
    bool isUrgent = false,
  }) {
    final place = _placeOf(accountId, chatId);
    final row = shared[place];
    final next = draft == null || draft.isEmpty ? null : draft;
    final isWritten = next == _draftIn(row)
        ? shared.written()
        : shared.put(place, _changed(place, row, next));
    return isUrgent ? shared.flush() : isWritten;
  }

  /// The version of a draft that lost against [draftOf] without having been
  /// known to it. The latest, if there are several.
  Draft? otherDraftOf(String accountId, String chatId) =>
      switch (shared[_placeOf(accountId, chatId)]?.others.lastOrNull?.value) {
        null => null,
        final value => Draft.fromJson(value),
      };

  Iterable<Draft> otherVersionsOf(String accountId) => [
    for (final row in shared.of(accountId, SharedKind.drafts).values)
      for (final other in row.others)
        if (other.value case final value?) Draft.fromJson(value),
  ];

  /// Each takes the place of the other one, so doing it twice changes nothing.
  Future<void> swapDraft(String accountId, String chatId) =>
      _changeOthers(accountId, chatId, (row, other) {
        return row.swapped(other, device: shared.device, now: _now());
      });

  Future<void> dropOtherDraft(String accountId, String chatId) =>
      _changeOthers(accountId, chatId, (row, other) => row.without(other));

  Future<void> _changeOthers(
    String accountId,
    String chatId,
    LocalRecord Function(LocalRecord row, SharedRecord other) change,
  ) async {
    final place = _placeOf(accountId, chatId);
    final row = shared[place];
    final other = row?.others.lastOrNull;
    if (row == null || other == null) return;
    await shared.put(place, change(row, other), tells: true);
  }

  /// [next] is null only where there is a [row].
  LocalRecord _changed(
    SharedPlace place,
    LocalRecord? row,
    Draft? next, {
    bool keepsOld = false,
  }) {
    final value = next?.toJson();
    if (row == null) {
      return LocalRecord.first(
        place.key,
        value!,
        device: shared.device,
        now: _now(),
      );
    }
    // Fields of a newer version of the app stay here too.
    if ((row.record.value?['behind'], value?['behind'])
        case (final Map<String, Object?> old, final Map<String, Object?> behind)
        when !keepsOld) {
      value!['behind'] = {...old, ...behind};
    }
    return row.changed(
      value,
      device: shared.device,
      now: _now(),
      keepsOld: keepsOld,
    );
  }

  static SharedPlace _pinOf(String accountId, String chatId) =>
      (accountId: accountId, kind: SharedKind.pins, key: chatId);

  /// Also of chats that are not on this device yet.
  PinOrder pinsOf(String accountId) => PinOrder({
    for (final MapEntry(key: chatId, value: row)
        in shared.of(accountId, SharedKind.pins).entries)
      chatId: ?row.record.value,
  });

  /// See [PinOrder.place]. Holds at once and completes once it is written.
  Future<void> pin(String accountId, String chatId, {required String? after}) {
    final numbers = pinsOf(accountId).place(chatId, after: after);
    for (final MapEntry(key: id, value: number) in numbers.entries) {
      final place = _pinOf(accountId, id);
      final value = PinOrder.valueOf(number);
      final (:device, :now) = (device: shared.device, now: _now());
      shared
          .put(
            place,
            shared[place]?.changed(value, device: device, now: now) ??
                LocalRecord.first(id, value, device: device, now: now),
          )
          .ignore();
    }
    // All of them in one step.
    return shared.flush();
  }

  Future<void> unpin(String accountId, String chatId) {
    final place = _pinOf(accountId, chatId);
    if (shared[place] case final row? when !row.record.isDeleted) {
      shared
          .put(place, row.changed(null, device: shared.device, now: _now()))
          .ignore();
    }
    return shared.flush();
  }

  /// Takes over what an earlier version kept in another database file. That it
  /// is done is noted together with the drafts: whoever is stopped before the
  /// other file is cleared must not get older texts back over newer ones.
  Future<void> moveDrafts(String accountId, Map<String, Draft> drafts) async {
    if (_hasMoved) return;
    for (final MapEntry(key: chatId, value: draft) in drafts.entries) {
      final place = _placeOf(accountId, chatId);
      final row = shared[place];
      if (draft.isEmpty || draft == _draftIn(row)) continue;
      // The field showed the one that comes now. The other one is not lost.
      final hasOther = row != null && !row.record.isDeleted;
      shared
          .put(place, _changed(place, row, draft, keepsOld: hasOther))
          .ignore();
    }
    await shared.flush(
      within: (t) => t.execute("INSERT INTO moved VALUES ('drafts')"),
    );
    _hasMoved = true;
  }

  /// How many columns are remembered for one chat. The ones that were stored
  /// longest ago go first.
  @visibleForTesting
  static const mostColumns = 200;

  /// What stands behind the kind of a lane in a row of its own for
  /// [LaneNote.waited], as JSON. Earlier versions of the app do not know such a
  /// kind and leave it alone.
  static const _waited = '.waited';

  Future<List<LaneNote>> laneNotes(String accountId, String chatId) async {
    final finished = <LaneId, String?>{};
    final waited = <LaneId, Set<String>>{};
    final columns = <LaneId, int>{};
    LaneId? laneIn(Map<String, Object?> row, [String end = '']) {
      final name = row['kind']! as String;
      if (!name.endsWith(end)) return null;
      return switch (LaneKind.values.asNameMap()[name.substring(
        0,
        name.length - end.length,
      )]) {
        // Of a newer version of the app.
        null => null,
        final kind => LaneId(kind, row['lane_key']! as String),
      };
    }

    for (final row in await _db.query(
      'lanes',
      where: 'account_id = ? AND chat_id = ? AND is_deleted = 0',
      whereArgs: [accountId, chatId],
    )) {
      final after = row['finished_after'] as String?;
      if (laneIn(row) case final lane?) finished[lane] = after;
      if (laneIn(row, _waited) case final lane? when after != null) {
        waited[lane] = {...(jsonDecode(after) as List).cast<String>()};
      }
    }
    for (final row in await _db.query(
      'lane_columns',
      where: 'account_id = ? AND chat_id = ?',
      whereArgs: [accountId, chatId],
    )) {
      if (laneIn(row) case final lane?) columns[lane] = row['place']! as int;
    }
    return [
      for (final lane in {...finished.keys, ...columns.keys, ...waited.keys})
        LaneNote(
          lane,
          column: columns[lane],
          finishedAfter: finished[lane],
          waited: waited[lane] ?? const {},
        ),
    ];
  }

  /// What [note] leaves open stays as it is, except for what has waited: that is
  /// always all of it.
  Future<void> saveLaneNote(String accountId, String chatId, LaneNote note) {
    final LaneNote(lane: LaneId(:kind, :key), :waited) = note;
    final lane = [accountId, chatId, kind.name, key];
    final now = _now().millisecondsSinceEpoch;
    return _db.transaction((t) async {
      for (final (kind, value) in [
        (kind.name, note.finishedAfter),
        if (waited.isNotEmpty)
          ('${kind.name}$_waited', jsonEncode([...waited])),
      ]) {
        if (value == null) continue;
        await t.rawInsert(
          'INSERT INTO lanes (account_id, chat_id, kind, lane_key, version, '
          'changed_at, device_id, is_deleted, finished_after) '
          'VALUES (?, ?, ?, ?, 1, ?, ?, 0, ?) '
          'ON CONFLICT (account_id, chat_id, kind, lane_key) DO UPDATE SET '
          'version = version + 1, '
          'changed_at = max(changed_at + 1, excluded.changed_at), '
          'device_id = excluded.device_id, is_deleted = 0, '
          'finished_after = excluded.finished_after '
          'WHERE finished_after IS NOT excluded.finished_after',
          [accountId, chatId, kind, key, now, shared.device, value],
        );
      }
      if (waited.isEmpty) {
        await t.delete(
          'lanes',
          where: 'account_id = ? AND chat_id = ? AND kind = ? AND lane_key = ?',
          whereArgs: [accountId, chatId, '${kind.name}$_waited', key],
        );
      }
      if (note.column case final column?) {
        await t.rawInsert(
          'INSERT OR REPLACE INTO lane_columns '
          '(account_id, chat_id, kind, lane_key, place, used_at) '
          'VALUES (?, ?, ?, ?, ?, ?)',
          [...lane, column, now],
        );
        await t.rawDelete(
          'DELETE FROM lane_columns WHERE rowid IN ('
          'SELECT rowid FROM lane_columns '
          'WHERE account_id = ? AND chat_id = ? '
          'ORDER BY used_at DESC, rowid DESC LIMIT -1 OFFSET $mostColumns)',
          [accountId, chatId],
        );
      }
    });
  }

  /// Completes when all drafts are written.
  Future<void> finish() => shared.flush();

  Future<void> close() => shared.close();

  /// Stores [added] and removes the actions it makes needless, together.
  Future<void> replace(Iterable<String> removed, [StoredAction? added]) =>
      _db.transaction((t) async {
        for (final id in removed) {
          await t.delete('actions', where: 'id = ?', whereArgs: [id]);
        }
        if (added == null) return;
        await t.insert('actions', {
          'id': added.id,
          'chat_id': added.chatId,
          'kind': added.kind.name,
          'target': added.target,
          'value': added.value,
          'lane': added.lane,
          'has_failed': added.hasFailed ? 1 : 0,
        });
      });

  Future<void> setFailed(String id, {required bool hasFailed}) => _db.update(
    'actions',
    {'has_failed': hasFailed ? 1 : 0},
    where: 'id = ?',
    whereArgs: [id],
  );

  Future<void> addAsked(String chatId, String? name) async {
    asked[chatId] = name;
    await _db.insert('asked_chats', {
      'chat_id': chatId,
      'name': name,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> removeAsked(String chatId) async {
    if (!asked.containsKey(chatId)) return;
    asked.remove(chatId);
    await _db.delete('asked_chats', where: 'chat_id = ?', whereArgs: [chatId]);
  }

  Future<void> addEnding(ChatEnding ending) async {
    endings[ending.chatId] = ending;
    _unknownEndings.remove(ending.chatId);
    await _db.insert('ended_chats', {
      'chat_id': ending.chatId,
      'kind': ending.kind.name,
      'name': ending.name,
      'by_id': ending.by.id,
      'by_name': ending.by.name,
      'reason': ending.reason,
      'time': ending.time.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> removeEnding(String chatId) async {
    final isKnown = endings.remove(chatId) != null;
    if (_unknownEndings.remove(chatId) == null && !isKnown) return;
    await _db.delete('ended_chats', where: 'chat_id = ?', whereArgs: [chatId]);
  }

  /// Nothing of a chat that the user is no longer in stays, except for an
  /// ending and that its draft and its pin were deleted. With [keepsDraft] the
  /// draft stays too. What was to go out later stays: `scheduled_messages.dart`
  /// finds out what became of it.
  Future<void> removeChat(String chatId, {bool keepsDraft = false}) async {
    if (!keepsDraft) {
      shared.deleteAll(SharedKind.drafts, chatId, now: _now());
    }
    shared.deleteAll(SharedKind.pins, chatId, now: _now());
    actions.removeWhere((action) => action.chatId == chatId);
    asked.remove(chatId);
    await shared.flush(
      within: (t) async {
        for (final table in [
          'actions',
          'asked_chats',
          'lanes',
          'lane_columns',
        ]) {
          await t.delete(table, where: 'chat_id = ?', whereArgs: [chatId]);
        }
        await botChats.removeChat(t, chatId);
        await botLogins.removeChat(t, chatId);
      },
    );
  }

  /// For a workplace device: nothing stays of chats that are not [chosen]. One
  /// that others have ended keeps its ending and the draft, see [dropOld].
  Future<void> keepOnly(Set<String> chosen) => deleteForGood(_db, () async {
    bool goes(String chatId) => !chosen.contains(chatId);
    await shared.erase(
      (place, _) =>
          place.kind != SharedKind.shortcuts &&
          goes(place.key) &&
          !(place.kind == SharedKind.drafts && _hasEnded(place.key)),
    );
    // As the draft: whoever wrote it still has to know that it did not go out.
    await scheduled.removeChats((chatId) => goes(chatId) && !_hasEnded(chatId));
    actions.removeWhere((action) => goes(action.chatId));
    asked.removeWhere((chatId, _) => goes(chatId));
    await _db.transaction((t) async {
      final json = jsonEncode([...chosen]);
      for (final table in const [
        'actions',
        'asked_chats',
        'lanes',
        'lane_columns',
      ]) {
        await t.delete(
          table,
          where: 'chat_id NOT IN (SELECT value FROM json_each(?))',
          whereArgs: [json],
        );
      }
      await botChats.keepOnly(t, chosen, json);
      await botLogins.keepOnly(t, json);
    });
  });

  /// The user knows that others have ended a chat. On a workplace device its
  /// draft goes with that, as the chat is not chosen any more.
  Future<void> dismissForGood(String chatId) => deleteForGood(_db, () async {
    await removeEnding(chatId);
    await shared.erase((place, _) => place.key == chatId);
  }, isSmall: true);

  /// For a workplace device: deletes the drafts that nobody has touched since
  /// [oldest], the endings from before, and what was noted of lanes until then.
  Future<void> dropOld(DateTime oldest, {required DateTime now}) =>
      deleteForGood(_db, () async {
        // Written while the clock was ahead. From here on they grow old.
        await shared.dateBack(now);
        final time = oldest.millisecondsSinceEpoch;
        await shared.erase(
          (place, stamp) =>
              place.kind == SharedKind.drafts && (stamp?.time ?? 0) < time,
        );
        // It names messages. A lane that goes on finds a free column.
        await _db.transaction((t) async {
          for (final (table, column) in const [
            ('lanes', 'changed_at'),
            ('lane_columns', 'used_at'),
          ]) {
            await t.delete(table, where: '$column < ?', whereArgs: [time]);
            await t.rawUpdate(
              'UPDATE $table SET $column = ?1 WHERE $column > ?1',
              [now.millisecondsSinceEpoch],
            );
          }
        });
        for (final (chatId, ended) in [
          for (final ending in endings.values) (ending.chatId, ending.time),
          for (final MapEntry(:key, :value) in _unknownEndings.entries)
            (key, value),
        ]) {
          if (ended.isBefore(oldest)) await removeEnding(chatId);
        }
      }, isSmall: true);

  Future<void> clearActions() async {
    actions.clear();
    await _db.delete('actions');
  }

  /// For a workplace device, see [deleteForGood].
  Future<void> clearForGood() => deleteForGood(_db, clear);

  Future<void> clear() async {
    await shared.clear();
    await scheduled.clear();
    await bridges.clear();
    await botChats.clear();
    await botLogins.clear();
    await clearActions();
    asked.clear();
    await _db.delete('asked_chats');
    endings.clear();
    _unknownEndings.clear();
    await _db.delete('ended_chats');
    await _db.delete('lanes');
    await _db.delete('lane_columns');
    // Otherwise the old pages stay in the journal for a while.
    await _db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
  }
}
