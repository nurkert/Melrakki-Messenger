// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:ui' as ui;

import 'package:app_matrix/pictures.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite_common/sqlite_api.dart';

import '../chats/session_providers.dart';

/// Small pictures of those contacts of the device who stand in a chat, drawn
/// anew, in the main database of the vault. So they are there as early as the
/// names.
///
/// The table exists only while the contacts are used, and never on a device at
/// work. Nothing here fails: without a picture letters stand there.
final class BookShelf {
  BookShelf(this._database);

  final Database _database;

  static const _table = 'contact_pictures';

  /// As large as the largest place beside a name needs it, on any screen.
  static const side = 192;

  /// Each takes about ten thousand bytes, so all of them take as much as other
  /// pictures of people may take on a device that is to keep little.
  static const most = 800;

  Future<bool> get _isThere async => (await _database.query(
    'sqlite_master',
    where: "type = 'table' AND name = ?",
    whereArgs: [_table],
  )).isNotEmpty;

  Future<Map<String, String>> _marks() async => {
    for (final row in await _database.query(_table, columns: ['id', 'mark']))
      row['id']! as String: row['mark']! as String,
  };

  Future<void> _remove(String id) =>
      _database.delete(_table, where: 'id = ?', whereArgs: [id]);

  /// The one of the entry [id]. Null without one.
  Future<Uint8List?> read(String id) => _try(() async {
    if (!await _isThere) return null;
    final rows = await _database.query(
      _table,
      columns: ['data'],
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.firstOrNull?['data'] as Uint8List?;
  });

  /// Keeps of [pictures], as the system has them, what is new, and nothing of
  /// [looked] that has none any more, nor of anybody but [people]. Returns by
  /// entry which picture is here now, see [markOf].
  Future<Map<String, String>> keep(
    Map<String, Uint8List> pictures, {
    required Set<String> looked,
    required Set<String> people,
  }) async =>
      await _try(() async {
        await _database.execute(
          'CREATE TABLE IF NOT EXISTS $_table '
          '(id TEXT PRIMARY KEY NOT NULL, mark TEXT NOT NULL, '
          'data BLOB NOT NULL) WITHOUT ROWID',
        );
        final here = await _marks();
        for (final id in [...here.keys]) {
          if (people.contains(id) &&
              (!looked.contains(id) || pictures.containsKey(id))) {
            continue;
          }
          await _remove(id);
          here.remove(id);
        }
        for (final MapEntry(key: id, value: picture) in pictures.entries) {
          final mark = markOf(picture);
          if (here[id] == mark || here[id] == null && here.length >= most) {
            continue;
          }
          final drawn = await drawnSmall(picture);
          if (drawn == null) {
            await _remove(id);
            here.remove(id);
            continue;
          }
          await _database.insert(_table, {
            'id': id,
            'mark': mark,
            'data': drawn,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
          here[id] = mark;
        }
        return here;
      }) ??
      const {};

  /// With all pictures. Whoever calls it writes the file anew afterwards.
  Future<void> clear() =>
      _try(() => _database.execute('DROP TABLE IF EXISTS $_table'));

  /// The vault can close at any moment.
  static Future<T?> _try<T>(Future<T?> Function() work) async {
    try {
      return await work();
    } on DatabaseException {
      return null;
    }
  }

  /// Another one for another picture, and the same after each start.
  static String markOf(Uint8List picture) =>
      '${picture.length}-'
      '${picture.fold(0, (sum, byte) => (sum * 31 + byte) & 0xFFFFFFFF)}';

  /// Small, still, and with nothing of the file but what can be seen. Null if it
  /// is no picture: somebody else may have sent it to the user.
  static Future<Uint8List?> drawnSmall(Uint8List picture) async {
    ui.Image? image;
    try {
      image = await profilePicture(picture, side: side);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      return await redrawnProfile(
        data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
    } on Object {
      return null;
    } finally {
      image?.dispose();
    }
  }
}

final bookShelfProvider = Provider<BookShelf>(
  (ref) => BookShelf(ref.watch(localStoreProvider).database),
);
