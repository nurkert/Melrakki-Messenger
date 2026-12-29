// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:sqflite_common/sqlite_api.dart';

/// Something in the chat with a bot that has to go.
final class BotDeletion {
  BotDeletion({
    this.eventId,
    this.transactionId,
    this.seal,
    this.after = '',
    required this.notedAt,
    this.isDue = false,
    this.isRefused = false,
  });

  /// Its row, once it is written.
  int? row;

  /// Null as long as the server has not named it.
  String? eventId;

  /// How a line of the user was sent, and with [seal] how its encrypted text
  /// begins. The server names the first only for a day. The line itself is not
  /// kept anywhere.
  final String? transactionId;
  final String? seal;

  /// The last event of the chat before that line. Empty without one.
  final String after;
  final DateTime notedAt;

  /// Whether it is time. After a restart it is for all of them.
  bool isDue;

  /// Whether the server does not allow it.
  bool isRefused;
}

/// Since when a bot can have said secrets of which nobody knows any more, and
/// until when it still can.
typedef BotGuard = ({String since, DateTime until});

/// The chats with the bots of bridges, in the database of our own work. Holds
/// IDs, but nothing of what was said.
final class BotChatStore {
  BotChatStore._(
    this._db,
    this._chats,
    this._guards,
    this._devices,
    this._unusedRooms,
  );

  /// Step 7 of the store, see `work_store.dart`.
  static Future<void> create(Transaction t) async {
    await t.execute(
      'CREATE TABLE bot_chats (chat_id TEXT PRIMARY KEY, bot TEXT NOT NULL, '
      'is_used INTEGER NOT NULL, guard_since TEXT, guard_until INTEGER)',
    );
    await t.execute(
      'CREATE TABLE bot_deletions (position INTEGER PRIMARY KEY AUTOINCREMENT, '
      'chat_id TEXT NOT NULL, event_id TEXT, transaction_id TEXT, seal TEXT, '
      'after TEXT NOT NULL, noted_at INTEGER NOT NULL, '
      'is_refused INTEGER NOT NULL)',
    );
    await t.execute(
      'CREATE TABLE bot_devices (bot TEXT NOT NULL, device_id TEXT NOT NULL, '
      'ed25519_key TEXT NOT NULL, PRIMARY KEY (bot, device_id, ed25519_key))',
    );
  }

  /// Step 9 of the store.
  static Future<void> addGroupRooms(Transaction t) =>
      t.execute('CREATE TABLE group_rooms (chat_id TEXT PRIMARY KEY)');

  static Future<BotChatStore> open(Database db) async {
    final chats = await db.query('bot_chats', orderBy: 'is_used DESC, rowid');
    return BotChatStore._(
      db,
      {
        for (final row in chats)
          row['chat_id']! as String: row['bot']! as String,
      },
      {
        for (final row in chats)
          if (row case {
            'chat_id': final String chatId,
            'guard_since': final String since,
            'guard_until': final int until,
          })
            chatId: (
              since: since,
              until: DateTime.fromMillisecondsSinceEpoch(until, isUtc: true),
            ),
      },
      {
        for (final row in await db.query('bot_devices'))
          (
            row['bot']! as String,
            row['device_id']! as String,
            row['ed25519_key']! as String,
          ),
      },
      {
        for (final row in await db.query('group_rooms'))
          row['chat_id']! as String,
      },
    );
  }

  final Database _db;

  /// The bots by their chats. The one in use comes first.
  final Map<String, String> _chats;
  final Map<String, BotGuard> _guards;
  final Set<(String, String, String)> _devices;

  /// The rooms that were made for a group at a service and have become none.
  /// The user leaves them, after a restart as well.
  final Set<String> _unusedRooms;

  Set<String> get unusedRooms => {..._unusedRooms};

  Future<void> addUnusedRoom(String chatId) async {
    if (!_unusedRooms.add(chatId)) return;
    await _db.insert('group_rooms', {
      'chat_id': chatId,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  /// From now on there can be a group in [chatId].
  Future<void> useRoom(String chatId) async {
    _unusedRooms.remove(chatId);
    await _db.delete('group_rooms', where: 'chat_id = ?', whereArgs: [chatId]);
  }

  Iterable<String> get chatIds => [..._chats.keys];

  bool has(String chatId) => _chats.containsKey(chatId);

  String? botIn(Object? chatId) => _chats[chatId];

  bool isBot(String userId) => _chats.containsValue(userId);

  Iterable<String> chatsWith(String bot) => [
    for (final MapEntry(:key, :value) in _chats.entries)
      if (value == bot) key,
  ];

  /// From now on [chatId] is the chat with [bot]. Counts at once.
  Future<void> use(String chatId, String bot) async {
    final others = {..._chats}..remove(chatId);
    _chats
      ..clear()
      ..[chatId] = bot
      ..addAll(others);
    await _db.transaction((t) async {
      await t.update(
        'bot_chats',
        {'is_used': 0},
        where: 'bot = ?',
        whereArgs: [bot],
      );
      await t.rawInsert(
        'INSERT INTO bot_chats (chat_id, bot, is_used) VALUES (?, ?, 1) '
        'ON CONFLICT (chat_id) DO UPDATE SET bot = excluded.bot, is_used = 1',
        [chatId, bot],
      );
    });
  }

  BotGuard? guardOf(String chatId) => _guards[chatId];

  Future<void> setGuard(String chatId, BotGuard? guard) async {
    guard == null ? _guards.remove(chatId) : _guards[chatId] = guard;
    await _db.update(
      'bot_chats',
      {
        'guard_since': guard?.since,
        'guard_until': guard?.until.millisecondsSinceEpoch,
      },
      where: 'chat_id = ?',
      whereArgs: [chatId],
    );
  }

  /// Oldest first. All are due.
  Future<List<BotDeletion>> deletions(String chatId) async => [
    for (final row in await _db.query(
      'bot_deletions',
      where: 'chat_id = ?',
      whereArgs: [chatId],
      orderBy: 'position',
    ))
      BotDeletion(
        eventId: row['event_id'] as String?,
        transactionId: row['transaction_id'] as String?,
        seal: row['seal'] as String?,
        after: row['after']! as String,
        notedAt: DateTime.fromMillisecondsSinceEpoch(row['noted_at']! as int),
        isDue: true,
        isRefused: row['is_refused'] == 1,
      )..row = row['position']! as int,
  ];

  Future<void> save(String chatId, BotDeletion deletion) async {
    final values = {
      'chat_id': chatId,
      'event_id': deletion.eventId,
      'transaction_id': deletion.transactionId,
      'seal': deletion.seal,
      'after': deletion.after,
      'noted_at': deletion.notedAt.millisecondsSinceEpoch,
      'is_refused': deletion.isRefused ? 1 : 0,
    };
    if (deletion.row case final row?) {
      await _db.update(
        'bot_deletions',
        values,
        where: 'position = ?',
        whereArgs: [row],
      );
    } else {
      deletion.row = await _db.insert('bot_deletions', values);
    }
  }

  Future<void> remove(BotDeletion deletion) async {
    if (deletion.row case final row?) {
      await _db.delete(
        'bot_deletions',
        where: 'position = ?',
        whereArgs: [row],
      );
    }
  }

  /// Whether the user has compared this device of [bot] by hand. The key
  /// belongs to it, because a device chooses its ID itself.
  bool isCheckedDevice(String bot, String? deviceId, String? ed25519Key) =>
      _devices.contains((bot, deviceId, ed25519Key));

  /// Whose devices the user has compared.
  Set<String> get checkedBots => {for (final (bot, _, _) in _devices) bot};

  Future<void> addCheckedDevice(
    String bot,
    String deviceId,
    String ed25519Key,
  ) async {
    await _db.insert('bot_devices', {
      'bot': bot,
      'device_id': deviceId,
      'ed25519_key': ed25519Key,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    _devices.add((bot, deviceId, ed25519Key));
  }

  Future<void> removeCheckedDevices(String bot) async {
    _devices.removeWhere((device) => device.$1 == bot);
    await _db.delete('bot_devices', where: 'bot = ?', whereArgs: [bot]);
  }

  static const _tables = ['bot_chats', 'bot_deletions', 'group_rooms'];

  /// The user is not in the chat any more.
  Future<void> removeChat(Transaction t, String chatId) async {
    _forget((id) => id == chatId);
    for (final table in _tables) {
      await t.delete(table, where: 'chat_id = ?', whereArgs: [chatId]);
    }
  }

  /// For a workplace device, which never writes to a bot, so that nothing is
  /// here anyway.
  Future<void> keepOnly(Transaction t, Set<String> chosen, String json) async {
    _forget((id) => !chosen.contains(id));
    for (final table in _tables) {
      await t.delete(
        table,
        where: 'chat_id NOT IN (SELECT value FROM json_each(?))',
        whereArgs: [json],
      );
    }
  }

  void _forget(bool Function(String chatId) goes) {
    _chats.removeWhere((id, _) => goes(id));
    _guards.removeWhere((id, _) => goes(id));
    _unusedRooms.removeWhere(goes);
  }

  Future<void> clear() async {
    _forget((_) => true);
    _devices.clear();
    for (final table in [..._tables, 'bot_devices']) {
      await _db.delete(table);
    }
  }
}
