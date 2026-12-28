// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:sqflite_common/sqlite_api.dart';

/// What somebody changed about the shortcuts, in the vault. It belongs to the
/// hands of the person and not to an account, so signing out keeps it.
///
/// One row for each changed action and system, with what comparing several
/// devices needs. Beside them, the keys that held here before another device
/// changed them.
final class ShortcutStore {
  ShortcutStore._(this._database, this._system);

  static Future<ShortcutStore> open(Database database, KeySystem system) async {
    await database.execute(
      'CREATE TABLE IF NOT EXISTS shortcuts ('
      'id TEXT PRIMARY KEY DEFAULT (lower(hex(randomblob(16)))), '
      "account_id TEXT NOT NULL DEFAULT '', "
      'system TEXT NOT NULL, '
      'action TEXT NOT NULL, '
      'combo TEXT, '
      'version INTEGER NOT NULL, '
      'changed_at INTEGER NOT NULL, '
      "device_id TEXT NOT NULL DEFAULT '', "
      'is_deleted INTEGER NOT NULL, '
      'UNIQUE (account_id, system, action))',
    );
    await database.execute(
      'CREATE TABLE IF NOT EXISTS shortcuts_before ('
      'system TEXT NOT NULL, '
      'action TEXT NOT NULL, '
      'combo TEXT, '
      'PRIMARY KEY (system, action))',
    );
    return ShortcutStore._(database, system);
  }

  final Database _database;
  final KeySystem _system;

  /// Rows of a newer version of the app, with actions that are unknown here,
  /// are among them and stay as they are.
  Future<KeyChoices> read() async => KeyChoices(_system, [
    for (final row in await _rowsOf('shortcuts', 'account_id = ? AND ', ['']))
      if (row case {
        'action': final String action,
        'changed_at': final int time,
        'device_id': final String device,
        'is_deleted': final int isDeleted,
      })
        KeyChoice(
          action,
          Stamp(time, device),
          combo: switch (row['combo']) {
            null => null,
            final String combo => combo,
            _ => KeyChoice.unreadable,
          },
          isFirst: isDeleted == 1,
        ),
  ]);

  /// What held here before, by the name of the action.
  Future<Map<String, String?>> readBefore() async => {
    for (final row in await _rowsOf('shortcuts_before', '', const []))
      if (row['action'] case final String action)
        action: switch (row['combo']) {
          final String combo => combo,
          _ => null,
        },
  };

  Future<List<Map<String, Object?>>> _rowsOf(
    String table,
    String where,
    List<Object?> args,
  ) => _database.query(
    table,
    where: '${where}system = ?',
    whereArgs: [...args, _system.name],
  );

  /// Writes [news] in the place of what is there, and all of [before].
  Future<void> write(
    List<KeyChoice> news,
    Map<String, String?> before,
  ) => _database.transaction((t) async {
    for (final KeyChoice(:action, :stamp, :combo, :isFirst) in news) {
      await t.rawInsert(
        'INSERT INTO shortcuts '
        '(system, action, combo, version, changed_at, device_id, is_deleted) '
        'VALUES (?, ?, ?, 1, ?, ?, ?) '
        'ON CONFLICT (account_id, system, action) DO UPDATE SET '
        'combo = excluded.combo, version = version + 1, '
        'changed_at = excluded.changed_at, device_id = excluded.device_id, '
        'is_deleted = excluded.is_deleted',
        [
          _system.name,
          action,
          isFirst ? null : combo,
          stamp.time,
          stamp.device,
          if (isFirst) 1 else 0,
        ],
      );
    }
    await t.delete(
      'shortcuts_before',
      where: 'system = ?',
      whereArgs: [_system.name],
    );
    for (final MapEntry(:key, :value) in before.entries) {
      await t.insert('shortcuts_before', {
        'system': _system.name,
        'action': key,
        'combo': value,
      });
    }
  });
}
