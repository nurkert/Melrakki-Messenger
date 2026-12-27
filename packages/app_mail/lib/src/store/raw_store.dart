// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_core/stored.dart';
import 'package:meta/meta.dart';
import 'package:sqflite_common/sqlite_api.dart';

import 'mail_limits.dart';
import 'mail_steps.dart';

typedef StoredBytes = ({int id, int size});

/// Bytes of which not all pieces are here yet.
final class _Writing {
  _Writing(this.mailId);

  final int mailId;
  int? id;

  /// The mail was deleted meanwhile, or the account.
  var isCancelled = false;

  void check() {
    if (isCancelled) refuse(RefusalReason.notFound);
  }
}

/// The bytes of the mails of one account as they came, in a database file of
/// their own. They can all be loaded again, except for what was not sent yet.
///
/// They lie in pieces, like the files of `app_matrix`: a part of a large one can
/// be read, and the database never works long on one statement. What an
/// interruption leaves is marked and goes with the next start.
final class RawStore {
  RawStore._(this._db, this._budget, this._heldMails);

  static const pieceSize = 1024 * 1024;

  /// Deleted at once.
  static const _piecesAtOnce = 4;

  /// Stands for the whole mail where a part is named.
  static const wholeMail = '';

  final Database _db;
  final int _budget;

  /// The mails that nobody else has. Asked each time, so that no mark of this
  /// file can be wrong about it.
  final Future<Set<int>> Function() _heldMails;

  final _writing = <_Writing>{};

  /// How many of these are being finished.
  var _onlyCopies = 0;
  Future<void> _cleaning = Future.value();
  var _isClosed = false;

  static Future<RawStore> open(
    Database db, {
    required String accountId,
    required int budget,
    required Future<Set<int>> Function() heldMails,
  }) async {
    final [version] = await db.rawQuery('PRAGMA user_version');
    if (version.values.single == 0) {
      // Has to stand before the first table. Gives space back to the system.
      await db.rawQuery('PRAGMA auto_vacuum = INCREMENTAL');
      await db.execute('VACUUM');
    }
    await takeSteps(db, MailSteps.raw);
    await checkOwner(db, accountId);
    return RawStore._(db, budget, heldMails).._clean();
  }

  Future<StoredBytes?> find(int mailId, String part) async {
    final rows = await _db.query(
      'files',
      columns: ['id', 'size'],
      where: 'mail_id = ? AND part = ?',
      whereArgs: [mailId, part],
    );
    if (rows.isEmpty) return null;
    return (id: rows.single['id']! as int, size: rows.single['size']! as int);
  }

  /// Stores [bytes], which are found only once all of them are here. A whole
  /// mail takes the place of its parts.
  ///
  /// What can be loaded again may be lost with the power. What is the
  /// [isOnlyCopy] is on the disk itself when this completes.
  Future<StoredBytes> add(
    int mailId,
    String part,
    Stream<List<int>> bytes, {
    required DateTime now,
    bool isOnlyCopy = false,
  }) async {
    final writing = _Writing(mailId)..isCancelled = _isClosed;
    // Before anything is waited for, so that no deletion misses it.
    _writing.add(writing);
    try {
      writing.check();
      final id = writing.id = await _db.rawInsert(
        'INSERT INTO unfinished DEFAULT VALUES',
      );
      var size = 0;
      var position = 0;
      final waiting = BytesBuilder(copy: false);
      // A copy: everything behind a view would go to the isolate of the
      // database.
      Future<void> write(Uint8List data) {
        writing.check();
        return _db.insert('pieces', {
          'file_id': id,
          'position': position++,
          'data': Uint8List.fromList(data),
        });
      }

      await for (final chunk in bytes) {
        size += chunk.length;
        if (size > MailLimits.bytes) refuse(RefusalReason.tooLong);
        waiting.add(chunk);
        if (waiting.length < pieceSize) continue;
        final data = waiting.takeBytes();
        var start = 0;
        for (; data.length - start >= pieceSize; start += pieceSize) {
          await write(Uint8List.sublistView(data, start, start + pieceSize));
        }
        waiting.add(Uint8List.sublistView(data, start));
      }
      if (waiting.isNotEmpty) await write(waiting.takeBytes());
      Future<void> finish() => _db.transaction((t) async {
        writing.check();
        await _forget(
          t,
          part == wholeMail ? 'mail_id = ?' : 'mail_id = ? AND part = ?',
          [mailId, if (part != wholeMail) part],
        );
        await t.insert('files', {
          'id': id,
          'mail_id': mailId,
          'part': part,
          'size': size,
          'used_at': millisOf(now),
        });
        await t.delete('unfinished', where: 'id = ?', whereArgs: [id]);
      });
      await (isOnlyCopy ? _onTheDisk(finish) : finish());
      return (id: id, size: size);
    } finally {
      _writing.remove(writing);
      _clean();
    }
  }

  /// Apple's disks otherwise only promise to write. The last transaction takes
  /// along what the ones before have written.
  Future<void> _onTheDisk(Future<void> Function() finish) async {
    if (_onlyCopies++ == 0) await _db.execute('PRAGMA fullfsync = ON');
    try {
      await finish();
    } finally {
      if (--_onlyCopies == 0 && !_isClosed) {
        await _db.execute('PRAGMA fullfsync = OFF');
      }
    }
  }

  /// Fewer bytes at the end. Null if it was deleted.
  Future<Uint8List?> read(StoredBytes file, int start, int length) async {
    final from = min(max(0, start), file.size);
    final end = min(from + max<int>(0, length), file.size);
    final result = Uint8List(end - from);
    for (var at = from; at < end;) {
      final rows = await _db.rawQuery(
        'SELECT substr(data, ?, ?) AS data FROM pieces '
        'WHERE file_id = ? AND position = ? '
        'AND file_id IN (SELECT id FROM files)',
        [at % pieceSize + 1, end - at, file.id, at ~/ pieceSize],
      );
      if (rows.isEmpty) return null;
      final piece = rows.single['data']! as Uint8List;
      if (piece.isEmpty) return null;
      result.setAll(at - from, piece);
      at += piece.length;
    }
    return result;
  }

  /// It goes later than others now. An hour more or less does not matter, and
  /// saves a write for each look.
  Future<void> markUsed(StoredBytes file, DateTime now) => _db.update(
    'files',
    {'used_at': millisOf(now)},
    where: 'id = ? AND used_at < ?',
    whereArgs: [file.id, millisOf(now) - 3600 * 1000],
  );

  Future<Set<int>> mailIds() async => {
    for (final row in await _db.rawQuery('SELECT DISTINCT mail_id FROM files'))
      row['mail_id']! as int,
  };

  /// From here on nothing of these [mails] is found. The bytes follow in the
  /// background and, if that is interrupted, after the next start.
  Future<void> removeMails(Set<int> mails) async {
    if (mails.isEmpty) return;
    for (final writing in _writing) {
      if (mails.contains(writing.mailId)) writing.isCancelled = true;
    }
    final count = await _db.transaction(
      (t) => _forget(t, 'mail_id IN (SELECT value FROM json_each(?))', [
        jsonEncode([...mails]),
      ]),
    );
    if (count > 0) _clean();
  }

  /// The same, and completes when the bytes are gone from the file and its
  /// journal. The file is written anew for that, so it must not be large.
  Future<void> removeForGood(Set<int> mails) => deleteForGood(_db, () async {
    await removeMails(mails);
    _clean();
    await _cleaning;
    // The cleaning goes on in silence when something fails.
    if (_writing.isEmpty &&
        await _count('SELECT count(*) FROM unfinished') > 0) {
      throw const AccountException(AccountFailure.unexpected);
    }
  });

  static Future<int> _forget(
    Transaction t,
    String where,
    List<Object?> args,
  ) async {
    await t.rawInsert(
      'INSERT INTO unfinished SELECT id FROM files WHERE $where',
      args,
    );
    return t.delete('files', where: where, whereArgs: args);
  }

  void _clean() =>
      _cleaning = _cleaning.then((_) => _cleanUp()).onError((_, _) {});

  /// Deletes what was forgotten or broke off. If there is still too much, what
  /// was not used for the longest time follows.
  Future<void> _cleanUp() async {
    var hasDeleted = false;
    while (!_isClosed) {
      final rows = await _db.query('unfinished', columns: ['id']);
      final id = rows
          .map((row) => row['id']! as int)
          .where((id) => !_writing.any((w) => w.id == id && !w.isCancelled))
          .firstOrNull;
      if (id != null) {
        await _deletePieces(id);
        hasDeleted = true;
      } else if (!await _evict()) {
        break;
      }
    }
    if (!hasDeleted) return;
    for (var left = -1; !_isClosed;) {
      final before = left;
      left = await _count('PRAGMA freelist_count');
      if (left == 0 || left == before) break;
      await _db.rawQuery('PRAGMA incremental_vacuum(1024)');
    }
    // Otherwise the old pages stay in the journal for a while.
    if (!_isClosed) await _db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
  }

  Future<int> _count(String query) async =>
      (await _db.rawQuery(query)).single.values.single as int? ?? 0;

  Future<void> _deletePieces(int id) async {
    // From the end, so that what is left is always the beginning.
    while (!_isClosed) {
      final last = await _count(
        'SELECT max(position) FROM pieces WHERE file_id = $id',
      );
      final count = await _db.delete(
        'pieces',
        where: 'file_id = ? AND position > ?',
        whereArgs: [id, last - _piecesAtOnce],
      );
      if (count > 0) continue;
      await _db.delete('unfinished', where: 'id = ?', whereArgs: [id]);
      return;
    }
  }

  /// False if there is not too much, or nothing that may go.
  Future<bool> _evict() async {
    final tooMuch = await _count('SELECT sum(size) FROM files') - _budget;
    if (tooMuch <= 0) return false;
    final held = await _heldMails();
    final oldest = await _db.rawQuery(
      'SELECT id, size FROM files '
      'WHERE mail_id NOT IN (SELECT value FROM json_each(?)) '
      'ORDER BY used_at, id LIMIT 100',
      [
        jsonEncode([...held]),
      ],
    );
    final ids = <int>[];
    var size = 0;
    for (final row in oldest) {
      if (size >= tooMuch) break;
      ids.add(row['id']! as int);
      size += row['size']! as int;
    }
    if (ids.isEmpty) return false;
    await _db.transaction((t) => _forget(t, 'id IN (${ids.join(',')})', []));
    return true;
  }

  /// Completes when nothing more is to be deleted.
  @visibleForTesting
  Future<void> get cleaned => _cleaning;

  /// Ends after the step that is running, and nothing more is written. The
  /// database is closed by its owner.
  Future<void> close() {
    _isClosed = true;
    for (final writing in _writing) {
      writing.isCancelled = true;
    }
    return _cleaning;
  }
}

/// Writes down whose file this is, or refuses one of another account.
Future<void> checkOwner(Database db, String accountId) async {
  final rows = await db.query('owner');
  if (rows.isEmpty) {
    await db.insert('owner', {'account_id': accountId});
  } else if (rows.length != 1 || rows.single['account_id'] != accountId) {
    throw const AccountException(AccountFailure.startFailed);
  }
}
