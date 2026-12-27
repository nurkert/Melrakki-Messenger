// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart' show StoredBridge;
import 'package:sqflite_common/sqlite_api.dart';

import 'schema_steps.dart';

/// The bridges that the user has confirmed, in the database of our own work. A
/// row names a bot and a service, but no chat and no other person.
final class BridgeStore {
  const BridgeStore(this._db, {required this._now});

  /// Step 6 of the store, see `work_store.dart`.
  static Future<void> create(Transaction t) => t.execute(
    // Ready for the encrypted sync, as the drafts were.
    'CREATE TABLE bridges ('
    'id TEXT PRIMARY KEY, account_id TEXT NOT NULL, '
    'version INTEGER NOT NULL, changed_at INTEGER NOT NULL, '
    'device_id TEXT NOT NULL, is_deleted INTEGER NOT NULL, '
    'bot TEXT NOT NULL, service TEXT NOT NULL, '
    'confirmed_at INTEGER NOT NULL, is_for_new_chats INTEGER NOT NULL, '
    'identity TEXT, shown TEXT NOT NULL, stop TEXT, '
    'UNIQUE (account_id, bot, service))',
  );

  final Database _db;
  final DateTime Function() _now;

  /// Oldest first.
  Future<List<StoredBridge>> of(String accountId) async => [
    for (final row in await _db.query(
      'bridges',
      where: 'account_id = ? AND is_deleted = 0',
      whereArgs: [accountId],
      orderBy: 'rowid',
    ))
      StoredBridge(
        id: row['id']! as String,
        bot: row['bot']! as String,
        service: row['service']! as String,
        confirmedAt: DateTime.fromMillisecondsSinceEpoch(
          row['confirmed_at']! as int,
          isUtc: true,
        ),
        isForNewChats: row['is_for_new_chats'] == 1,
        identity: row['identity'] as String?,
        shown: row['shown']! as String,
        stop: row['stop'] as String?,
      ),
  ];

  /// All or nothing. With [isForGood], which a workplace device needs, nothing
  /// of what is [removed] stays in the file.
  Future<void> write(
    String accountId,
    String deviceId,
    List<StoredBridge> saved, {
    String? removed,
    bool isForGood = false,
  }) {
    Future<void> write() => _db.transaction((t) async {
      if (removed != null) {
        await t.delete(
          'bridges',
          where: 'id = ? AND account_id = ?',
          whereArgs: [removed, accountId],
        );
      }
      for (final one in saved) {
        // Only a row that could not be read can be in the way. It counted as
        // none, so the user has confirmed the same once more.
        await t.delete(
          'bridges',
          where: 'account_id = ? AND bot = ? AND service = ? AND id <> ?',
          whereArgs: [accountId, one.bot, one.service, one.id],
        );
        await t.rawInsert(
          'INSERT INTO bridges (id, account_id, version, changed_at, '
          'device_id, is_deleted, bot, service, confirmed_at, '
          'is_for_new_chats, identity, shown, stop) '
          'VALUES (?, ?, 1, ?, ?, 0, ?, ?, ?, ?, ?, ?, ?) '
          'ON CONFLICT (id) DO UPDATE SET version = version + 1, '
          'changed_at = max(changed_at + 1, excluded.changed_at), '
          'device_id = excluded.device_id, '
          'confirmed_at = excluded.confirmed_at, '
          'is_for_new_chats = excluded.is_for_new_chats, '
          'identity = excluded.identity, shown = excluded.shown, '
          'stop = excluded.stop',
          [
            one.id,
            accountId,
            _now().millisecondsSinceEpoch,
            deviceId,
            one.bot,
            one.service,
            one.confirmedAt.millisecondsSinceEpoch,
            one.isForNewChats ? 1 : 0,
            one.identity,
            one.shown,
            one.stop,
          ],
        );
      }
    });
    return removed != null && isForGood
        ? deleteForGood(_db, write, isSmall: true)
        : write();
  }

  Future<void> clear() => _db.delete('bridges');
}
