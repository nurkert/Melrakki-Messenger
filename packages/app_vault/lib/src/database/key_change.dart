// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as p;
import 'package:sodium/sodium_sumo.dart';
import 'package:sqlite3/sqlite3.dart';

import '../vault/protection.dart';

/// A database was not copied. Contains no text of SQLite, which could be a
/// statement with a key.
final class KeyNotChanged implements Exception {
  const KeyNotChanged(this.failure, [this.database]);

  final ProtectionFailure failure;
  final String? database;

  @override
  String toString() => 'KeyNotChanged(${failure.name})';
}

/// Copies databases into files with another key, on another isolate.
///
/// SQLite's own backup does it page by page. Between two databases of SQLCipher
/// it reads with one key and writes with the other, and everything else stays:
/// row numbers, versions, the search index. The old files stay as they are, so
/// it can end at any moment.
///
/// It does not notice a damaged page: it writes an empty one with a valid
/// checksum in its place and reports success. So every page of the old file is
/// checked before.
final class KeyChange {
  KeyChange(this._sodium);

  final SodiumSumo _sodium;

  /// Read by the other isolate between two steps.
  final Pointer<Uint8> _stop = calloc<Uint8>();

  /// Takes effect after the running step: some milliseconds while copying, but
  /// the check of one file cannot be interrupted.
  void stop() => _stop.value = 1;

  bool get isStopped => _stop.value != 0;

  void dispose() => calloc.free(_stop);

  Future<void> copy({
    required Directory from,
    required Directory to,
    required List<String> names,
    required SecureKey oldKey,
    required SecureKey newKey,
    void Function(ProtectionProgress progress)? onProgress,
  }) async {
    final progress = ReceivePort();
    progress.listen((message) {
      final (done, total) = message as (int, int);
      onProgress?.call((done: done, total: total));
    });
    final result = await _run(
      _sodium,
      [oldKey, newKey],
      (
        from: from.path,
        to: to.path,
        names: names,
        stop: _stop.address,
        port: progress.sendPort,
      ),
    ).whenComplete(progress.close);
    if (result case (final failure, final name)) {
      throw KeyNotChanged(failure, name);
    }
  }

  // Static, so that nothing else travels to the other isolate.
  static Future<(ProtectionFailure, String?)?> _run(
    SodiumSumo sodium,
    List<SecureKey> keys,
    _Task task,
  ) => sodium.runIsolated((keys, _) async {
    try {
      return await _copyAll(task, keys[0], keys[1]);
    } finally {
      for (final key in keys) {
        key.dispose();
      }
    }
  }, secureKeys: keys);

  static Future<(ProtectionFailure, String?)?> _copyAll(
    _Task task,
    SecureKey oldKey,
    SecureKey newKey,
  ) async {
    final stop = Pointer<Uint8>.fromAddress(task.stop);
    final sizes = {
      for (final name in task.names)
        name: File(p.join(task.from, name)).lengthSync(),
    };
    final total = sizes.values.fold(0, (sum, size) => sum + size) * 3;
    var done = 0;
    task.port.send((done, total));
    for (final MapEntry(key: name, value: size) in sizes.entries) {
      Database? source;
      Database? copy;
      // Of a damaged file SQLite says the same for both, but nobody else has
      // written the copy.
      try {
        source = _open(p.join(task.from, name), oldKey, OpenMode.readWrite);
        if (!_isWhole(source)) return (ProtectionFailure.damaged, name);
        done += size;
        task.port.send((done, total));
        if (stop.value != 0) return (ProtectionFailure.stopped, null);
        copy = _open(p.join(task.to, name), newKey, OpenMode.readWriteCreate)
          ..execute('PRAGMA journal_mode = MEMORY')
          ..execute('PRAGMA synchronous = FULL')
          ..execute('PRAGMA fullfsync = ON');
        final isWhole = await _copy(source, copy, (part) {
          task.port.send((done + (size * part).round(), total));
          return stop.value == 0;
        });
        if (!isWhole) return (ProtectionFailure.stopped, null);
        done += size;
        // SQLite gives the copy of an empty file its first page.
        final pages = max(1, _pages(source));
        copy.close();
        copy = _open(p.join(task.to, name), newKey, OpenMode.readWrite);
        if (_pages(copy) != pages || !_isWhole(copy)) {
          return (ProtectionFailure.failed, null);
        }
        done += size;
        task.port.send((done, total));
        if (stop.value != 0) return (ProtectionFailure.stopped, null);
      } on SqliteException catch (error) {
        return switch (error.resultCode) {
          SqlError.SQLITE_FULL => (ProtectionFailure.diskFull, null),
          SqlError.SQLITE_CORRUPT ||
          SqlError.SQLITE_NOTADB => (ProtectionFailure.damaged, name),
          _ => (ProtectionFailure.failed, null),
        };
      } on KeyNotChanged catch (error) {
        return (error.failure, null);
      } on Exception {
        return (ProtectionFailure.failed, null);
      } finally {
        copy?.close();
        source?.close();
      }
    }
    return null;
  }

  static Database _open(String path, SecureKey key, OpenMode mode) {
    final db = sqlite3.open(path, mode: mode);
    try {
      if (db.select('PRAGMA cipher_version').isEmpty) {
        throw const KeyNotChanged(ProtectionFailure.failed);
      }
      final literal = key.runUnlockedSync(
        (bytes) =>
            [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')]
                .join(),
      );
      db
        ..execute('PRAGMA key = "x\'$literal\'"')
        ..execute('PRAGMA temp_store = MEMORY')
        ..select('SELECT count(*) FROM sqlite_master');
      return db;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  /// Whether the checksum of every page is right.
  static bool _isWhole(Database db) =>
      db.select('PRAGMA cipher_integrity_check').isEmpty;

  static int _pages(Database db) =>
      db.select('PRAGMA page_count').first.values.first! as int;

  /// Pages in one step: 8 MiB, some milliseconds.
  static const _step = 2048;

  /// False if [goesOn] said so. Then the copy is not finished.
  static Future<bool> _copy(
    Database from,
    Database to,
    bool Function(double part) goesOn,
  ) => runZoned(
    () async {
      final lastStep = Stopwatch()..start();
      var last = -1.0;
      await for (final part in from.backup(to, nPage: _step)) {
        if (!goesOn(part)) return false;
        if (part != last) lastStep.reset();
        last = part;
        // Somebody else has the file open, and SQLite would wait for ever.
        if (lastStep.elapsed > const Duration(seconds: 10)) {
          throw const KeyNotChanged(ProtectionFailure.busy);
        }
      }
      return true;
    },
    // The package rests for 250 ms after each step, so that others can use the
    // database. Nobody else does.
    zoneSpecification: ZoneSpecification(
      createTimer: (_, parent, zone, _, callback) =>
          parent.createTimer(zone, Duration.zero, callback),
    ),
  );
}

typedef _Task = ({
  String from,
  String to,
  List<String> names,
  int stop,
  SendPort port,
});
