// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_bridges/app_bridges.dart' show LoginNotes;
import 'package:sqflite_common/sqlite_api.dart';

typedef BotLoginRow = ({
  String? readTo,
  LoginNotes notes,
  List<Map<String, Object?>> locked,
  int toldTo,
});

/// What the bots of confirmed bridges have said about the accounts of the user,
/// by the chats in which they did, and how far each was read. In the database of
/// our own work.
final class BotLoginStore {
  const BotLoginStore(this._db);

  /// Step 8 of the store, see `work_store.dart`.
  static Future<void> create(Transaction t) => t.execute(
    'CREATE TABLE bot_logins (chat_id TEXT PRIMARY KEY, '
    'read_to TEXT, logins TEXT NOT NULL, locked TEXT NOT NULL, '
    'told_to INTEGER NOT NULL)',
  );

  /// Step 10. What was read before knows nothing of what the user has typed to
  /// a bot themself, so each chat is read once more. What is noted stays.
  static Future<void> addReader(Transaction t) => t.execute(
    'ALTER TABLE bot_logins ADD COLUMN reader INTEGER NOT NULL DEFAULT 0',
  );

  /// Goes up when the app learns to see more in the same messages.
  static const _reader = 1;

  final Database _db;

  /// [readTo] is the newest event that was taken in. Null as long as nobody has
  /// looked at the whole chat. [locked] are the messages before that, of the bot
  /// and of the user, for which
  /// there was no key, as the server has them. The user knows of those until
  /// [toldTo], in milliseconds of the server.
  Future<BotLoginRow?> of(String chatId) async {
    final rows = await _db.query(
      'bot_logins',
      where: 'chat_id = ?',
      whereArgs: [chatId],
    );
    return switch (rows.firstOrNull) {
      null => null,
      final row => (
        readTo: row['reader'] == _reader ? row['read_to'] as String? : null,
        notes: LoginNotes.read(row['logins']! as String),
        locked: (jsonDecode(row['locked']! as String) as List)
            .cast<Map<String, Object?>>(),
        toldTo: row['told_to']! as int,
      ),
    };
  }

  Future<void> save(String chatId, BotLoginRow row) =>
      _db.insert('bot_logins', {
        'chat_id': chatId,
        'read_to': row.readTo,
        'logins': row.notes.write(),
        'locked': jsonEncode(row.locked),
        'told_to': row.toldTo,
        'reader': _reader,
      }, conflictAlgorithm: ConflictAlgorithm.replace);

  /// The user is not in the chat any more.
  Future<void> removeChat(DatabaseExecutor t, String chatId) =>
      t.delete('bot_logins', where: 'chat_id = ?', whereArgs: [chatId]);

  /// For a workplace device, which reads nothing of a bot, so that nothing is
  /// here anyway.
  Future<void> keepOnly(Transaction t, String chosen) => t.delete(
    'bot_logins',
    where: 'chat_id NOT IN (SELECT value FROM json_each(?))',
    whereArgs: [chosen],
  );

  Future<void> clear() => _db.delete('bot_logins');
}
