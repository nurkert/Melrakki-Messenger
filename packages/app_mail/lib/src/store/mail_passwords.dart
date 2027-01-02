// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_core/stored.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'mail_ports.dart';

/// The passwords of the accounts, in a database file of the vault that holds
/// nothing else. They are read when a connection is opened and kept nowhere.
final class MailPasswords implements MailSecrets {
  MailPasswords._(this._db);

  static const databaseName = 'mail_passwords';

  /// New ones go to the end.
  static const steps = <SchemaStep>[_create];

  static Future<void> _create(Transaction t) => t.execute(
    'CREATE TABLE passwords (account_id TEXT PRIMARY KEY, '
    'password TEXT NOT NULL) WITHOUT ROWID',
  );

  final Database _db;

  static Future<MailPasswords> open(MailDatabases databases) =>
      guarded(() async {
        final db = await databases.open(databaseName);
        await takeSteps(db, steps);
        return MailPasswords._(db);
      });

  Future<String?> of(String accountId) => guarded(() async {
    final rows = await _db.query(
      'passwords',
      where: 'account_id = ?',
      whereArgs: [accountId],
    );
    return rows.isEmpty ? null : rows.single['password']! as String;
  });

  Future<void> keep(String accountId, String password) => guarded(() async {
    if (password.isEmpty || password.length > 1000) {
      throw const AccountException.refused(RefusalReason.invalidInput);
    }
    // The former one goes for good.
    await deleteForGood(
      _db,
      () => _db.insert('passwords', {
        'account_id': accountId,
        'password': password,
      }, conflictAlgorithm: ConflictAlgorithm.replace),
      isSmall: true,
    );
  });

  @override
  Future<void> forget(String accountId) => guarded(
    () => deleteForGood(
      _db,
      () => _db.delete(
        'passwords',
        where: 'account_id = ?',
        whereArgs: [accountId],
      ),
      isSmall: true,
    ),
  );
}
