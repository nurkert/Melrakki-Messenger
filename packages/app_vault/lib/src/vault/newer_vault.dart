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

/// What [lookInto] has found.
typedef Look = ({
  /// A newer version of the app has written one of the databases.
  bool isNewer,

  /// Those that have to take steps before this version can use them. One
  /// without a table is not among them: it is only about to be made.
  Set<String> behind,
});

/// Looks into the databases [known] of [folder], on another isolate. Changes
/// nothing in them.
///
/// A file that cannot be read says nothing. Whoever opens it afterwards says
/// what is wrong with it.
Future<Look> lookInto(
  SodiumSumo sodium,
  Directory folder,
  SecureKey key,
  Map<String, KnownSchema> known,
) => _look(sodium, key, folder.path, known);

/// Whether each of [names] in [folder] opens with [key].
Future<bool> allOpen(
  SodiumSumo sodium,
  Directory folder,
  SecureKey key,
  List<String> names,
) =>
    _tryAll(sodium, key, [for (final name in names) p.join(folder.path, name)]);

// Apart, so that nothing else travels to the other isolate.
Future<Look> _look(
  SodiumSumo sodium,
  SecureKey key,
  String folder,
  Map<String, KnownSchema> known,
) => sodium.runIsolated((keys, _) {
  final behind = <String>{};
  var isNewer = false;
  try {
    for (final MapEntry(key: name, value: schema) in known.entries) {
      _read(p.join(folder, name), keys[0], (db) {
        for (final MapEntry(key: statement, value: highest) in schema.entries) {
          final found = _numberIn(db, statement);
          if (found == null) continue;
          if (found > highest) isNewer = true;
          if (found < highest && !_isEmpty(db)) behind.add(name);
        }
        return true;
      });
    }
  } finally {
    keys[0].dispose();
  }
  return (isNewer: isNewer, behind: behind);
}, secureKeys: [key]);

Future<bool> _tryAll(SodiumSumo sodium, SecureKey key, List<String> paths) =>
    sodium.runIsolated((keys, _) {
      try {
        return paths.every((path) => _read(path, keys[0], _isEmpty) != null);
      } finally {
        keys[0].dispose();
      }
    }, secureKeys: [key]);

bool _isEmpty(Database db) =>
    db.select('SELECT count(*) FROM sqlite_master').single.values.single == 0;

/// Null if it cannot be read.
bool? _read(String path, SecureKey key, bool Function(Database db) use) {
  Database? db;
  try {
    db = _openToLook(path);
    // Without encryption the key would be ignored, and nothing may be said
    // about such a file. The usual opening refuses it.
    if (db.select('PRAGMA cipher_version').isEmpty) return null;
    db.execute('PRAGMA key = "${keyLiteral(key)}"');
    return use(db);
  } on SqliteException {
    return null;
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

/// Null if there is none, as in a file without the table.
int? _numberIn(Database db, String statement) {
  final ResultSet rows;
  try {
    rows = db.select(statement);
  } on SqliteException catch (error) {
    // No such table.
    if (error.resultCode == SqlError.SQLITE_ERROR) return null;
    rethrow;
  }
  return rows.isEmpty ? null : int.tryParse('${rows.first.values.first}') ?? 0;
}
