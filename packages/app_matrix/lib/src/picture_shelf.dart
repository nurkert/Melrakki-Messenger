// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:typed_data';

import 'package:sqflite_common/sqlite_api.dart';

/// The pictures of people and chats in the database of the files: small ones,
/// each in one row, and in which chats they were shown. Has a limit of its own,
/// so that a film does not push out the faces of the list, nor they a film.
///
/// What is here is also known in memory, so that the interface can tell in the
/// frame it builds whether a picture comes at once.
final class PictureShelf {
  PictureShelf(this._db, this._budget);

  static const standardBudget = 40 * 1000 * 1000;

  /// On a device that is not to keep much.
  static const smallBudget = 8 * 1000 * 1000;

  /// What was not looked at for so long goes, also where there is room: whoever
  /// has taken a picture away does not want it to stay for ever.
  static const _longest = Duration(days: 90);

  final Database _db;
  final int _budget;

  String Function() accountOf = () => '';
  bool Function(String chatId) takes = (_) => true;
  DateTime Function() now = DateTime.now;

  var _here = <(String, String), _Shelved>{};
  var _bytes = 0;

  /// [clear] does not wait for its turn.
  var _clearings = 0;

  /// What changes something waits for the one before. Two at once would read
  /// what is here over each other, and count it twice.
  Future<void> _turn = Future.value();

  Future<T> _inTurn<T>(Future<T> Function() step) {
    final done = _turn.then((_) => step());
    _turn = done.then<void>((_) {}, onError: (_) {});
    return done;
  }

  static Future<void> create(Transaction t) async {
    await t.execute(
      'CREATE TABLE profile_pictures (account_id TEXT NOT NULL, '
      // The address on the server. Another picture has another one.
      'picture_id TEXT NOT NULL, '
      // About so many pixels on a side.
      'pixels INTEGER NOT NULL, '
      'used_at INTEGER NOT NULL, data BLOB NOT NULL, '
      'PRIMARY KEY (account_id, picture_id, pixels))',
    );
    // Empty for one that is in no chat, such as in the search for people.
    await t.execute(
      'CREATE TABLE profile_picture_chats (account_id TEXT NOT NULL, '
      'picture_id TEXT NOT NULL, chat_id TEXT NOT NULL, '
      'PRIMARY KEY (account_id, picture_id, chat_id))',
    );
  }

  /// Reads what is here, but no picture.
  Future<void> look() async {
    final clearings = _clearings;
    final pictures = await _db.rawQuery(
      'SELECT account_id, picture_id, pixels, used_at, length(data) AS size '
      'FROM profile_pictures',
    );
    final chats = await _db.query('profile_picture_chats');
    if (clearings != _clearings) return look();
    // At once: the list may ask meanwhile, and what stays was never away.
    final here = <(String, String), _Shelved>{};
    var bytes = 0;
    for (final row in pictures) {
      final size = row['size']! as int;
      (here[_keyOf(row)] ??= _Shelved()).sizes[row['pixels']! as int] = (
        size: size,
        usedAt: row['used_at']! as int,
      );
      bytes += size;
    }
    for (final row in chats) {
      here[_keyOf(row)]?.chats.add(row['chat_id']! as String);
    }
    _here = here;
    _bytes = bytes;
  }

  static (String, String) _keyOf(Map<String, Object?> row) =>
      (row['account_id']! as String, row['picture_id']! as String);

  /// The smallest size that is here and has [pixels] or more.
  int? _sizeFor(String pictureId, int pixels) {
    int? best;
    for (final size
        in _here[(accountOf(), pictureId)]?.sizes.keys ?? const <int>[]) {
      if (size >= pixels && (best == null || size < best)) best = size;
    }
    return best;
  }

  bool has(String pictureId, int pixels) => _sizeFor(pictureId, pixels) != null;

  /// Null if it is not here, or not [has]. An hour more or less does not matter
  /// for what goes first, and saves a write for each picture that is seen.
  Future<Uint8List?> read(
    String pictureId,
    int pixels, {
    required String chatId,
  }) async {
    final size = _sizeFor(pictureId, pixels);
    if (size == null) return null;
    final key = (accountOf(), pictureId);
    final rows = await _db.query(
      'profile_pictures',
      columns: ['data'],
      where: _one,
      whereArgs: [key.$1, key.$2, size],
    );
    if (rows.isEmpty) return null;
    // It is here, whatever becomes of the notes: nothing can be written on a
    // disk that is full.
    unawaited(_seen(key, size, chatId).onError((_, _) {}));
    return rows.single['data']! as Uint8List;
  }

  /// Notes that a picture was looked at in a chat.
  Future<void> _seen((String, String) key, int size, String chatId) {
    final time = now().millisecondsSinceEpoch;
    bool isOld(_Shelved shelved) =>
        (shelved.sizes[size]?.usedAt ?? time) <
        time - Duration.millisecondsPerHour;
    bool isNew(_Shelved shelved) =>
        !shelved.chats.contains(chatId) && takes(chatId);
    final before = _here[key];
    if (before == null || !isOld(before) && !isNew(before)) {
      return Future.value();
    }
    return _inTurn(() async {
      final shelved = _here[key];
      final known = shelved?.sizes[size];
      if (shelved == null || known == null) return;
      final (old, isAnother) = (isOld(shelved), isNew(shelved));
      if (!old && !isAnother) return;
      await _db.transaction((t) async {
        if (old) {
          await t.update(
            'profile_pictures',
            {'used_at': time},
            where: _one,
            whereArgs: [key.$1, key.$2, size],
          );
        }
        if (isAnother) await _note(t, key, chatId);
      });
      if (old) shelved.sizes[size] = (size: known.size, usedAt: time);
      if (isAnother) shelved.chats.add(chatId);
    });
  }

  static const _one = 'account_id = ? AND picture_id = ? AND pixels = ?';

  static Future<void> _note(
    Transaction t,
    (String, String) key,
    String chatId,
  ) => t.insert('profile_picture_chats', {
    'account_id': key.$1,
    'picture_id': key.$2,
    'chat_id': chatId,
  }, conflictAlgorithm: ConflictAlgorithm.ignore);

  /// Not if the chat may not be kept here.
  Future<void> add(
    String pictureId,
    int pixels,
    Uint8List data, {
    required String chatId,
  }) => _inTurn(() async {
    if (!takes(chatId) || data.length > _budget ~/ 4) return;
    final key = (accountOf(), pictureId);
    final time = now().millisecondsSinceEpoch;
    var isKept = false;
    await _db.transaction((t) async {
      // Taken out or signed out while it waited.
      if (!takes(chatId) || accountOf() != key.$1) return;
      isKept = true;
      await t.insert('profile_pictures', {
        'account_id': key.$1,
        'picture_id': key.$2,
        'pixels': pixels,
        'used_at': time,
        'data': data,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await _note(t, key, chatId);
    });
    if (!isKept) return;
    final shelved = _here[key] ??= _Shelved();
    _bytes += data.length - (shelved.sizes[pixels]?.size ?? 0);
    shelved.sizes[pixels] = (size: data.length, usedAt: time);
    shelved.chats.add(chatId);
    if (_bytes > _budget) await _makeRoom();
  });

  /// A tenth more than needed, so that not every new one does it again.
  Future<void> _makeRoom() async {
    final all = [
      for (final MapEntry(:key, :value) in _here.entries)
        for (final size in value.sizes.entries)
          (key: key, pixels: size.key, known: size.value),
    ]..sort((a, b) => a.known.usedAt.compareTo(b.known.usedAt));
    var left = _bytes;
    await _db.transaction((t) async {
      for (final (:key, :pixels, :known) in all) {
        if (left <= _budget * 0.9) break;
        left -= known.size;
        await t.delete(
          'profile_pictures',
          where: _one,
          whereArgs: [key.$1, key.$2, pixels],
        );
      }
      await _dropLoose(t);
    });
    await look();
  }

  /// Notes about pictures that are gone, and pictures of no chat.
  static Future<void> _dropLoose(Transaction t) async {
    const same = 'c.account_id = p.account_id AND c.picture_id = p.picture_id';
    await t.rawDelete(
      'DELETE FROM profile_pictures AS p WHERE NOT EXISTS '
      '(SELECT 1 FROM profile_picture_chats AS c WHERE $same)',
    );
    await t.rawDelete(
      'DELETE FROM profile_picture_chats AS c WHERE NOT EXISTS '
      '(SELECT 1 FROM profile_pictures AS p WHERE $same)',
    );
  }

  /// Whether anything was deleted.
  Future<bool> _delete(Future<void> Function(Transaction t) work) =>
      _inTurn(() async {
        if (_here.isEmpty) return false;
        final before = _bytes;
        await _db.transaction((t) async {
          await work(t);
          await _dropLoose(t);
        });
        await look();
        return _bytes != before;
      });

  Future<bool> refuse(String pictureId) => _delete(
    (t) => t.delete(
      'profile_pictures',
      where: 'account_id = ? AND picture_id = ?',
      whereArgs: [accountOf(), pictureId],
    ),
  );

  /// A picture that is shown in another chat too stays.
  Future<bool> removeChat(String chatId) => _delete(
    (t) => t.delete(
      'profile_picture_chats',
      where: 'account_id = ? AND chat_id = ?',
      whereArgs: [accountOf(), chatId],
    ),
  );

  Future<bool> dropOld(DateTime oldest) => _delete(
    (t) => t.delete(
      'profile_pictures',
      where: 'used_at < ?',
      whereArgs: [oldest.millisecondsSinceEpoch],
    ),
  );

  Future<bool> dropForgotten() => dropOld(now().subtract(_longest));

  /// Of all accounts: only what is shown in a [chosen] chat stays, and only if
  /// it was looked at since [oldest].
  Future<void> keepOnly(Set<String> chosen, DateTime oldest) =>
      _delete((t) async {
        for (final row in await t.query(
          'profile_picture_chats',
          distinct: true,
          columns: ['chat_id'],
        )) {
          if (chosen.contains(row['chat_id'])) continue;
          await t.delete(
            'profile_picture_chats',
            where: 'chat_id = ?',
            whereArgs: [row['chat_id']],
          );
        }
        await t.delete(
          'profile_pictures',
          where: 'used_at < ?',
          whereArgs: [oldest.millisecondsSinceEpoch],
        );
      });

  Future<void> clear(Transaction t) async {
    await t.delete('profile_pictures');
    await t.delete('profile_picture_chats');
    _here = {};
    _bytes = 0;
    _clearings++;
  }

  /// When everything that was begun is written.
  Future<void> get settled => _turn;
}

final class _Shelved {
  /// By their pixels.
  final sizes = <int, ({int size, int usedAt})>{};
  final chats = <String>{};
}
