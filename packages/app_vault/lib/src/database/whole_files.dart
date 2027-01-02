// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sodium/sodium_sumo.dart';
import 'package:sqlite3/sqlite3.dart';

import 'key_literal.dart';

/// Whether each of [names] in [folder] is there, opens with [key] and has no
/// damaged page, with what its journal holds. Reads everything, on another
/// isolate. Changes nothing.
///
/// A journal of which SQLite takes nothing in counts as damage: without it the
/// file passes every check and has lost its last changes. One that is damaged
/// only further on is not noticed, because its end looks the same after every
/// end of the app in the middle of a change.
Future<bool> areWhole(
  SodiumSumo sodium,
  Directory folder,
  SecureKey key,
  Iterable<String> names,
) => _look(sodium, key, [for (final name in names) p.join(folder.path, name)]);

// Apart, so that nothing else travels to the other isolate.
Future<bool> _look(SodiumSumo sodium, SecureKey key, List<String> paths) =>
    sodium.runIsolated((keys, _) {
      try {
        return paths.every((path) => _isWhole(path, keys[0]));
      } finally {
        keys[0].dispose();
      }
    }, secureKeys: [key]);

bool _isWhole(String path, SecureKey key) {
  if (!File(path).existsSync()) return false;
  final journal = File('$path-wal');
  final hasJournal = journal.existsSync() && journal.lengthSync() > 0;
  Database? db;
  try {
    // Only to read: whoever may write moves the journal into the file.
    db = _open(
      hasJournal ? path : '${Uri.file(path)}?immutable=1',
      key,
      isUri: !hasJournal,
    );
    // The checksum of every page in the file, and then everything as the app
    // sees it, with the pages in the journal.
    if (db.select('PRAGMA cipher_integrity_check').isNotEmpty) return false;
    final [said] = db.select('PRAGMA quick_check(1)');
    if (said.values.single != 'ok') return false;
    return !hasJournal || _framesInUse(path) > 0;
  } on SqliteException {
    return false;
  } on FileSystemException {
    return false;
  } finally {
    db?.close();
  }
}

/// How much of the journal counts for the connection that has the file [path]
/// open. SQLite only tells it to who moves the journal, but it stands in the
/// index beside it, at a place that its documentation of the format names
/// (sqlite.org/walformat.html, "mxFrame").
int _framesInUse(String path) {
  final index = File('$path-shm').openSync();
  try {
    index.setPositionSync(16);
    final bytes = index.readSync(4);
    return bytes.length < 4
        ? 0
        : ByteData.sublistView(bytes).getUint32(0, Endian.host);
  } finally {
    index.closeSync();
  }
}

Database _open(String path, SecureKey key, {required bool isUri}) {
  final db = sqlite3.open(path, uri: isUri, mode: OpenMode.readOnly);
  try {
    // Without encryption the key would be ignored.
    if (db.select('PRAGMA cipher_version').isEmpty) {
      throw SqliteException(extendedResultCode: 1, message: 'not encrypted');
    }
    return db
      ..execute('PRAGMA key = "${keyLiteral(key)}"')
      ..execute('PRAGMA temp_store = MEMORY')
      ..select('SELECT count(*) FROM sqlite_master');
  } catch (_) {
    db.close();
    rethrow;
  }
}
