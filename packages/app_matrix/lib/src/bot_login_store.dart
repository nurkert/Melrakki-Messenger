// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_bridges/app_bridges.dart' show LoginNotes;
import 'package:sqflite_common/sqlite_api.dart';

/// What the bots of confirmed bridges have said about the accounts of the user,
/// by the chats in which they did, and how far each was read. In the database of
/// our own work.
final class BotLoginStore {
  const BotLoginStore(this._db);

  /// Step 8 of the store, see `work_store.dart`.
  static Future<void> create(Transaction t) => t.execute(
    'CREATE TABLE bot_logins (chat_id TEXT PRIMARY KEY, '
    'read_to TEXT, logins TEXT NOT NULL, locked TEXT NOT NULL)',
  );

  final Database _db;

  /// [readTo] is the newest event that was taken in. Null as long as nobody has
  /// looked at the whole chat. [locked] are the messages before that for which
  /// there was no key, as the server has them.
  Future<
    ({String? readTo, LoginNotes notes, List<Map<String, Object?>> locked})?
  >
  of(String chatId) async {
    final rows = await _db.query(
      'bot_logins',
      where: 'chat_id = ?',
      whereArgs: [chatId],
    );
    return switch (rows.firstOrNull) {
      null => null,
      final row => (
        readTo: row['read_to'] as String?,
        notes: LoginNotes.read(row['logins']! as String),
        locked: (jsonDecode(row['locked']! as String) as List)
            .cast<Map<String, Object?>>(),
      ),
    };
  }

  Future<void> save(
    String chatId,
    String? readTo,
    LoginNotes notes,
    List<Map<String, Object?>> locked,
  ) => _db.insert('bot_logins', {
    'chat_id': chatId,
    'read_to': readTo,
    'logins': notes.write(),
    'locked': jsonEncode(locked),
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
