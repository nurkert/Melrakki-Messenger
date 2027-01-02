// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sodium/sodium_sumo.dart';
import 'package:sqlite3/sqlite3.dart';

import '../database/key_literal.dart';

/// What this version of the app knows of a database: statements that read a
/// number out of it, and the highest one of each that it can work with.
typedef KnownSchema = Map<String, int>;

/// The statement for a number that SQLite keeps in the head of the file.
const schemaVersion = 'PRAGMA user_version';

/// A newer version of the app has written to the vault. None of its databases
/// was opened to work with it, and none was changed.
final class VaultIsNewer implements Exception {
  const VaultIsNewer();

  @override
  String toString() => 'VaultIsNewer';
}

/// Looks into the databases [names] of [folder], on another isolate, and says
/// whether a newer version of the app has written one of them. [known] has to
/// name them. Changes nothing in them.
///
/// A file that cannot be read says nothing. Whoever opens it afterwards says
/// what is wrong with it.
Future<bool> isFromNewerApp(
  SodiumSumo sodium,
  Directory folder,
  SecureKey key,
  Map<String, KnownSchema> known,
) {
  final paths = {
    for (final MapEntry(key: name, value: schema) in known.entries)
      p.join(folder.path, name): schema,
  };
  return _look(sodium, key, paths);
}

// Apart, so that nothing else travels to the other isolate.
Future<bool> _look(
  SodiumSumo sodium,
  SecureKey key,
  Map<String, KnownSchema> paths,
) => sodium.runIsolated((keys, _) {
  try {
    return paths.entries.any((file) => _isNewer(file.key, file.value, keys[0]));
  } finally {
    keys[0].dispose();
  }
}, secureKeys: [key]);

bool _isNewer(String path, KnownSchema schema, SecureKey key) {
  Database? db;
  try {
    db = _openToLook(path);
    // Without encryption the key would be ignored, and nothing may be said
    // about such a file. The usual opening refuses it.
    if (db.select('PRAGMA cipher_version').isEmpty) return false;
    db.execute('PRAGMA key = "${keyLiteral(key)}"');
    return schema.entries.any(
      (entry) => _numberIn(db!, entry.key) > entry.value,
    );
  } on SqliteException {
    return false;
  } finally {
    db?.close();
  }
}

/// SQLite may not even make its files beside the database, unless the app ended
/// without closing it: then the last changes are only in the journal. That one
/// stays as it is too, because moving it into the file needs the right to write.
Database _openToLook(String path) {
  final journal = File('$path-wal');
  if (journal.existsSync() && journal.lengthSync() > 0) {
    return sqlite3.open(path, mode: OpenMode.readOnly);
  }
  return sqlite3.open(
    '${Uri.file(path)}?immutable=1',
    uri: true,
    mode: OpenMode.readOnly,
  );
}

/// 0 if there is none yet, as in an empty file.
int _numberIn(Database db, String statement) {
  final ResultSet rows;
  try {
    rows = db.select(statement);
  } on SqliteException catch (error) {
    // No such table.
    if (error.resultCode == SqlError.SQLITE_ERROR) return 0;
    rethrow;
  }
  return rows.isEmpty ? 0 : int.tryParse('${rows.first.values.first}') ?? 0;
}
