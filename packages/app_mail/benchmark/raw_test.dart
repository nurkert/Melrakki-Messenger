// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Measures how the bytes of mails are best kept. Not a part of the checks:
//     dart test benchmark/raw_test.dart
@Timeout(Duration(minutes: 20))
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_vault/testing.dart';
import 'package:sqflite_common/sqlite_api.dart';
import 'package:test/test.dart';

final _random = Random(1);

/// Like a mail: mostly base64, which gets a quarter smaller at best.
Uint8List _bytes(int length) {
  const letters =
      'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';
  return Uint8List.fromList([
    for (var i = 0; i < length; i++)
      i % 78 == 76
          ? 13
          : i % 78 == 77
          ? 10
          : letters.codeUnitAt(_random.nextInt(64)),
  ]);
}

void _say(String line) => stdout.writeln(line);

double _ms(Stopwatch watch) => watch.elapsedMicroseconds / 1000;

Future<void> _create(Database db) async {
  await db.execute(
    'CREATE TABLE pieces (file_id INTEGER NOT NULL, '
    'position INTEGER NOT NULL, data BLOB NOT NULL, '
    'UNIQUE (file_id, position))',
  );
  await db.execute(
    'CREATE TABLE mails (id INTEGER PRIMARY KEY, received_at INTEGER, '
    'subject TEXT)',
  );
  await db.execute('CREATE INDEX by_time ON mails (received_at)');
}

Future<void> _add(DatabaseExecutor db, int id, Uint8List all, int size) async {
  for (var at = 0, n = 0; at < all.length; at += size, n++) {
    await db.insert('pieces', {
      'file_id': id,
      'position': n,
      'data': Uint8List.fromList(
        Uint8List.sublistView(all, at, min(at + size, all.length)),
      ),
    });
  }
}

void main() {
  late Directory folder;
  late SecureKey key;
  setUp(() async {
    folder = Directory.systemTemp.createTempSync('raw-');
    key = await testKey();
  });
  tearDown(() => folder.deleteSync(recursive: true));

  Future<Database> open(String name) =>
      EncryptedDatabase.open('${folder.path}/$name.db', key);

  test('pieces of one large attachment, 32 MB', () async {
    final all = _bytes(32 * 1024 * 1024);
    for (final kib in [64, 256, 512, 1024, 4096]) {
      final db = await open('pieces$kib');
      await _create(db);
      final write = Stopwatch()..start();
      await _add(db, 1, all, kib * 1024);
      write.stop();
      final read = Stopwatch()..start();
      var slowest = 0.0;
      for (var n = 0; n * kib * 1024 < all.length; n++) {
        final one = Stopwatch()..start();
        await db.query(
          'pieces',
          columns: ['data'],
          where: 'file_id = 1 AND position = ?',
          whereArgs: [n],
        );
        slowest = max(slowest, _ms(one));
      }
      read.stop();
      _say(
        'pieces of $kib KiB: write ${(32000 / _ms(write)).round()} MB/s, '
        'read ${(32000 / _ms(read)).round()} MB/s, '
        'slowest piece ${slowest.toStringAsFixed(1)} ms',
      );
      await db.close();
    }
  });

  test('does a large write hold up the list?', () async {
    final all = _bytes(32 * 1024 * 1024);
    for (final isApart in [false, true]) {
      final db = await open('list$isApart');
      await _create(db);
      await db.transaction((t) async {
        final batch = t.batch();
        for (var i = 0; i < 20000; i++) {
          batch.insert('mails', {'received_at': i, 'subject': 'invented $i'});
        }
        await batch.commit(noResult: true);
      });
      final files = isApart ? await open('files') : db;
      if (isApart) await _create(files);
      var isDone = false;
      final writing = _add(
        files,
        1,
        all,
        1024 * 1024,
      ).then((_) => isDone = true);
      final times = <double>[];
      while (!isDone) {
        final one = Stopwatch()..start();
        await db.query('mails', orderBy: 'received_at DESC', limit: 50);
        times.add(_ms(one));
        await Future<void>.delayed(const Duration(milliseconds: 1));
      }
      await writing;
      times.sort();
      _say(
        '${isApart ? 'a file of its own' : 'the same file'}: a page takes '
        '${times[times.length ~/ 2].toStringAsFixed(1)} ms, '
        'slowest ${times.last.toStringAsFixed(1)} ms, ${times.length} pages',
      );
      await db.close();
      if (isApart) await files.close();
    }
  });

  test('2,000 usual mails of 30 KB, one transaction for each', () async {
    final all = _bytes(30 * 1024);
    for (final full in [false, true]) {
      final db = await open('usual$full');
      if (full) await db.execute('PRAGMA fullfsync = ON');
      await _create(db);
      final watch = Stopwatch()..start();
      for (var i = 0; i < 2000; i++) {
        await _add(db, i, all, 1024 * 1024);
      }
      watch.stop();
      _say(
        'fullfsync $full: ${(_ms(watch) / 2000).toStringAsFixed(2)} ms for each',
      );
      final packed = gzip.encode(all).length;
      _say('gzip leaves ${100 * packed ~/ all.length} % of base64');
      final vacuum = Stopwatch()..start();
      await db.execute('VACUUM');
      _say('VACUUM of 60 MB: ${_ms(vacuum).round()} ms');
      await db.close();
    }
  });
}
