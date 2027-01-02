// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_core/stored.dart' show NoRoomForStep, markOfCopy;
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:sodium/sodium_sumo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../database/encrypted_database.dart';
import '../database/free_space.dart';
import '../database/key_change.dart';
import '../keys/device_key_holder.dart';
import '../keys/key_slots.dart';
import '../keys/new_recovery_key.dart';
import '../keys/slot.dart';
import '../lock/auto_lock.dart';
import '../search/encrypted_search_index.dart';
import 'copy_before.dart';
import 'file_system.dart';
import 'newer_vault.dart';
import 'protection.dart';

/// What [VaultSession.bringForward] has to do.
@internal
final class Forward {
  Forward({
    required this.sodium,
    required this.copy,
    required this.known,
    required this.behind,
    required this.copied,
    this.marks = const {},
    this.marked = const {},
  });

  /// For a vault in which nothing is behind.
  Forward.nothing(SodiumSumo sodium, Directory vault)
    : this(
        sodium: sodium,
        copy: CopyBefore(vault),
        known: const {},
        behind: const {},
        copied: const {},
      );

  final SodiumSumo sodium;
  final CopyBefore copy;
  final Map<String, KnownSchema> known;
  Set<String> behind;

  /// With those that are [behind].
  final Set<String> copied;

  /// Those that get a mark for them, see `Vault.marks`.
  final Set<String> marks;

  /// Those that have a mark now.
  Set<String> marked;

  /// Whether the copy that counts is from this session. Any other one has
  /// nothing to do with the vault as it is.
  bool isOwn = false;

  /// What makes the copy now.
  KeyChange? copying;
}

/// The open vault. Owns the vault key and every open database, so that
/// [close] can take both away.
final class VaultSession implements LockTarget {
  VaultSession({
    required this.directory,
    required this._key,
    required this._slots,
    required this._deviceKeys,
    required this._cost,
    required this._forward,
    this.isProtected = true,
  });

  static const mainDatabase = 'app.db';

  /// How long unfinished work and each later step may delay the lock.
  static const patience = Duration(seconds: 2);

  final Directory directory;

  /// Whether a secret is needed to open the vault again. If not, it cannot be
  /// locked, only closed.
  final bool isProtected;

  final SecureKey _key;
  final KeySlots _slots;
  final DeviceKeyHolder? _deviceKeys;
  final PassphraseCost _cost;
  final Forward _forward;

  final _databases = <String, Future<Database>>{};
  final _unfinishedWork = <Future<void> Function()>[];
  final _afterLock = <Future<void> Function()>[];
  final _keyUses = <Future<void>>{};
  Future<void> _filesClosed = Future.value();
  final _released = Completer<void>();
  Future<void>? _closing;
  Future<void>? _locking;

  /// Never for a vault without protection.
  bool get isLocked => isProtected && isClosed;

  /// Whether the key is gone, by [lock] or [close].
  bool get isClosed => _locking != null;

  @override
  bool get canLock => isProtected;

  /// Completes after [close], once every database is really closed and every
  /// copy of the key is destroyed. That is normally before the callbacks of
  /// [addAfterLock]. But SQLite cannot be stopped inside a statement, so one
  /// that runs longer than [patience] keeps its file and key until it ends.
  Future<void> get released => _released.future;

  /// Whether databases can be used: neither closed nor suspended.
  bool get isOpen => !isClosed && _closing == null;

  /// Called before the databases close, on lock and on suspension, for example
  /// to send what waits in the outbox. They use databases they already hold;
  /// [openDatabase] refuses by then. All of them together have [patience].
  /// Failures are ignored: what is not finished stays in the database.
  void addUnfinishedWork(Future<void> Function() finish) =>
      _unfinishedWork.add(finish);

  /// Called when the vault is closed, for example to clear caches or restart
  /// the process. Also limited to [patience]. See [released] for what a long
  /// statement can still hold then.
  void addAfterLock(Future<void> Function() clear) => _afterLock.add(clear);

  /// Opens a database file of this vault, or returns the open one. After
  /// [suspend] and [resume] it must be fetched again.
  ///
  /// Throws until [bringForward] is done, but for the [mainDatabase]. Without
  /// these files nobody has a token or a password, so nothing can connect while
  /// there is a copy that could be put back.
  Future<Database> openDatabase(String name) async {
    _requireOpen();
    if (name != mainDatabase) _requireForward();
    return _opened(name);
  }

  /// An account that fails to open closes what it was given. Trying again needs
  /// databases that are open.
  Future<Database> _opened(String name) async {
    while (true) {
      final opening = _databases[name] ??= _open(name);
      final database = await opening;
      if (database.isOpen) return database;
      _requireOpen();
      if (identical(_databases[name], opening)) {
        unawaited(_databases.remove(name));
      }
    }
  }

  Future<Database> _open(String name) async {
    try {
      final path = p.join(directory.path, name);
      return await _withKey((key) => EncryptedDatabase.open(path, key));
    } catch (_) {
      unawaited(_databases.remove(name));
      rethrow;
    }
  }

  /// Deletes a database file of this vault and opens an empty one in its place.
  /// Only for what can be made again, such as a search index. The old database
  /// is closed.
  Future<Database> replaceDatabase(String name) {
    _requireOpen();
    _requireForward();
    if (name == mainDatabase) throw ArgumentError('it cannot be made again');
    final old = _databases[name];
    // With its own copy of the key from the start: a lock waits for that.
    final next = _withKey((key) async {
      await _deleteFiles(name, old);
      return EncryptedDatabase.open(p.join(directory.path, name), key);
    });
    _databases[name] = next;
    unawaited(
      next.then(
        (_) {},
        onError: (_) {
          if (identical(_databases[name], next)) {
            unawaited(_databases.remove(name));
          }
        },
      ),
    );
    return next;
  }

  /// Deletes a database file of this vault with its journals, such as the ones
  /// of an account that is removed. The database is closed. Does nothing if
  /// there is none.
  Future<void> deleteDatabase(String name) {
    _requireOpen();
    _requireForward();
    if (name == mainDatabase) throw ArgumentError('the vault needs it');
    final old = _databases.remove(name);
    // A lock waits for the file to be closed, as it waits for a copy of the key.
    final deleted = _withKey((_) => _deleteFiles(name, old));
    // So does a suspension, which no longer finds it among the open ones.
    _filesClosed = Future.wait([_filesClosed, _ignoring(deleted)]);
    return deleted;
  }

  Future<void> _deleteFiles(String name, Future<Database>? open) async {
    if (open != null) await _ignoring(open.then(EncryptedDatabase.close));
    final path = p.join(directory.path, name);
    for (final end in ['', '-wal', '-shm', '-journal']) {
      final file = File('$path$end');
      if (file.existsSync()) await file.delete();
    }
  }

  /// Whether databases have to take steps before this version can use them, or
  /// something is left of that: a copy that counts, or a mark.
  bool get needsForward =>
      _forward.behind.isNotEmpty ||
      _forward.marked.isNotEmpty ||
      _forward.copy.counts;

  /// Brings the databases that are behind to this version. To be called before
  /// any other than the [mainDatabase] is opened.
  ///
  /// All of them are copied first. Then [steps] gets the names of those that are
  /// behind and a way to open the ones that were copied. **It must not connect
  /// to anything.** Afterwards the copy is deleted.
  ///
  /// Throws [VaultNotForward] with what is the case now. It can be called again
  /// then. A person who asks for that sets [isAsked]; by itself it is tried only
  /// [CopyBefore.mostTries] times if the app ends in the middle.
  ///
  /// With [withoutCopy] nothing is copied and no steps run here: whoever opens
  /// a database has it take them, and if one fails, nothing can be put back.
  ///
  /// A lock or a suspension in the middle makes it fail with a [StateError], and
  /// then the next call begins anew.
  Future<void> bringForward(
    Future<void> Function(
      Set<String> behind,
      Future<Database> Function(String name) open,
    )
    steps, {
    bool isAsked = false,
    bool withoutCopy = false,
  }) => _forwarding ??= _bringForward(
    steps,
    isAsked: isAsked,
    withoutCopy: withoutCopy,
  ).whenComplete(() => _forwarding = null);
  Future<void>? _forwarding;

  Future<void> _bringForward(
    Future<void> Function(Set<String>, Future<Database> Function(String))
    steps, {
    required bool isAsked,
    required bool withoutCopy,
  }) async {
    _requireOpen();
    final copy = _forward.copy;
    final behind = _forward.behind;
    if (behind.isNotEmpty) {
      // From a try in this session that did not come to its end.
      if (_forward.isOwn && copy.counts) await _putBack();
      // Or from an end before the copy counted. It may not get into a new one.
      await _unmark();
      if (isAsked) copy.tries = 0;
      if (!withoutCopy) {
        final tries = copy.tries;
        if (tries >= CopyBefore.mostTries) {
          throw const VaultNotForward(NotForward.givenUp);
        }
        // Making the copy may end the app as well.
        copy.tries = tries + 1;
        try {
          await _copyBefore();
        } catch (_) {
          copy.tries = tries;
          rethrow;
        }
        try {
          await steps({...behind}, _openCopied);
          await _requireSteps(behind);
          _requireOpen();
        } catch (error) {
          if (!isOpen) {
            // That was no fault of the steps.
            copy.tries = tries;
            throw StateError('the vault is closed');
          }
          await _putBack();
          if (_isFull(error)) {
            // Nor was this. Without the copy there may be enough.
            copy.tries = tries;
            throw const VaultNotForward(NotForward.noRoom);
          }
          throw const VaultNotForward(NotForward.putBack);
        }
      }
      // Whatever happens now, they are done.
      _forward.behind = const {};
    }
    try {
      await copy.drop();
    } on FileSystemException {
      throw const VaultNotForward(NotForward.copyStays);
    }
    _forward.isOwn = false;
    await _unmark();
    copy.tries = 0;
  }

  static bool _isFull(Object error) => switch (error) {
    NoRoomForStep() => true,
    KeyNotChanged(:final failure) => failure == ProtectionFailure.diskFull,
    DatabaseException() => error.getResultCode() == 13, // SQLITE_FULL
    FileSystemException() => isDiskFull(error),
    _ => false,
  };

  /// From now on a version of the app that knows of no copies leaves the vault
  /// alone. In the file itself and not only in its journal, which goes first
  /// when the copy is put back.
  Future<void> _mark() async {
    for (final name in _forward.marks) {
      final db = await _opened(name);
      await db.execute('PRAGMA fullfsync = ON');
      await db.execute('PRAGMA checkpoint_fullfsync = ON');
      _forward.marked = {..._forward.marked, name};
      await _setNumber(db, (found) => found + markOfCopy);
      CopyBefore.onChange?.call();
      final [log] = await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      if (log['busy'] != 0) throw StateError('the mark is not in the file');
    }
  }

  Future<void> _unmark() async {
    try {
      for (final name in _forward.marked) {
        await _setNumber(
          await _opened(name),
          (found) => found >= markOfCopy ? found - markOfCopy : found,
        );
      }
      _forward.marked = const {};
    } catch (error) {
      if (!isOpen) throw StateError('the vault is closed');
      throw VaultNotForward(
        _isFull(error) ? NotForward.noRoom : NotForward.unfinished,
      );
    }
  }

  /// After a copy that was not made. Nothing was changed, so a former version
  /// may use the vault. Also after a lock in the middle, when the files are
  /// closing already; that waits for this. A mark that stays nevertheless goes
  /// with the next opening.
  Future<void> _dropMarks() async {
    for (final name in _forward.marked) {
      try {
        await _withKey((key) async {
          final db = await EncryptedDatabase.open(
            p.join(directory.path, name),
            key,
          );
          try {
            await _setNumber(
              db,
              (found) => found >= markOfCopy ? found - markOfCopy : found,
            );
          } finally {
            await EncryptedDatabase.close(db);
          }
        });
        _forward.marked = _forward.marked.difference({name});
      } on Exception {
        // It stays among them.
      }
    }
  }

  static Future<void> _setNumber(
    Database db,
    int Function(int found) change,
  ) async {
    final [row] = await db.rawQuery(schemaVersion);
    CopyBefore.onChange?.call();
    await db.execute('$schemaVersion = ${change(row.values.single! as int)}');
  }

  Future<Database> _openCopied(String name) async {
    _requireOpen();
    if (!_forward.copied.contains(name)) throw ArgumentError('not copied');
    return _opened(name);
  }

  Future<void> _requireSteps(Set<String> behind) async {
    for (final name in behind) {
      final db = await _openCopied(name);
      for (final MapEntry(key: statement, value: newest)
          in _forward.known[name]!.entries) {
        final rows = await db.rawQuery(statement);
        if (rows.isEmpty) continue;
        final found = int.tryParse('${rows.first.values.first}') ?? 0;
        final isMarked =
            statement == schemaVersion && _forward.marked.contains(name);
        if (found < newest + (isMarked ? markOfCopy : 0)) {
          throw StateError('$name has not taken its steps, or lost its mark');
        }
      }
    }
  }

  Future<void> _copyBefore() async {
    final copy = _forward.copy;
    final names = [..._forward.copied]..sort();
    var size = 0;
    for (final name in names) {
      for (final end in ['', '-wal']) {
        final file = File('${p.join(directory.path, name)}$end');
        if (file.existsSync()) size += file.lengthSync();
      }
    }
    int? missing() {
      final free = freeSpace();
      return free == null || free >= size ? null : size - free;
    }

    if (missing() case final missing?) {
      throw VaultNotForward(NotForward.noRoom, missing: missing);
    }
    final change = _forward.copying = KeyChange(_forward.sodium);
    try {
      final to = await copy.begin();
      await _withKey(
        (key) => _withKey(
          (same) => change.copy(
            from: directory,
            to: to,
            names: names,
            oldKey: key,
            newKey: same,
          ),
        ),
      );
      _requireOpen();
      await _mark();
      _requireOpen();
      copy.finish();
      _forward.isOwn = true;
    } catch (error) {
      // What a full disk has taken comes back before it is asked for.
      await copy.tidy();
      await _dropMarks();
      if (!isOpen) throw StateError('the vault is closed');
      final isFull = _isFull(error);
      throw VaultNotForward(
        isFull ? NotForward.noRoom : NotForward.notCopied,
        missing: isFull ? missing() : null,
      );
    } finally {
      _forward.copying = null;
      change.dispose();
    }
  }

  /// Also closes the files. One that does not close keeps its place, and so
  /// does everything else then.
  Future<void> _putBack() async {
    try {
      await Future.wait([
        for (final name in _forward.copied)
          if (_databases.remove(name) case final open?)
            _ignoring(open.then(EncryptedDatabase.close)),
      ]).timeout(const Duration(seconds: 30));
      await _filesClosed.timeout(const Duration(seconds: 30));
      final copy = _forward.copy;
      await copy.putBack(copy.names(), _forward.marked);
      _forward
        ..marked = _forward.marked.difference(_forward.copied)
        ..isOwn = false;
    } on Exception {
      throw const VaultNotForward(NotForward.unfinished);
    }
  }

  /// Bytes that are free where the files of the vault lie, if the system says so.
  int? freeSpace() => freeSpaceAt(directory.path);

  /// Opens the search index [name], in a database file of its own.
  Future<SearchIndex> openSearchIndex(String name) => EncryptedSearchIndex.open(
    () => openDatabase(name),
    () => replaceDatabase(name),
  );

  /// Sets or replaces the passphrase. The vault key stays the same: whoever
  /// has an old copy of the slot and the old passphrase can still open it.
  Future<void> changePassphrase(String passphrase) {
    _requireOpen();
    _requireProtected();
    if (passphrase.isEmpty) throw ArgumentError('the passphrase is empty');
    return _withKey(
      (key) => _slots.writePassphraseSlot(key, passphrase, cost: _cost),
    );
  }

  /// Gives [use] a copy of the key, because it takes a while and [lock] may
  /// destroy the key meanwhile. The lock waits for the copy to be gone.
  Future<T> _withKey<T>(Future<T> Function(SecureKey key) use) {
    final key = _key.copy();
    final result = use(key).whenComplete(key.dispose);
    final done = _ignoring(result);
    _keyUses.add(done);
    unawaited(done.then((_) => _keyUses.remove(done)));
    return result;
  }

  Future<void> replaceRecoveryKey(ConfirmedRecoveryKey recoveryKey) {
    _requireOpen();
    _requireProtected();
    return _slots.writeRecoverySlot(_key, recoveryKey.text);
  }

  /// Creates the device slot, or creates it again after the enrolled
  /// biometrics changed. Asks for them once.
  Future<void> renewDeviceSlot() {
    _requireOpen();
    _requireProtected();
    final holder = _deviceKeys;
    if (holder == null) throw StateError('no device slot on this system');
    return _slots.writeDeviceSlot(_key, holder);
  }

  /// Closes the databases but keeps the key, for a phone that puts the app to
  /// sleep. An open database file would get the app killed there.
  @override
  Future<void> suspend() => _closing ??= Future.microtask(_close);

  @override
  Future<void> resume() async {
    await _closing;
    if (!isClosed) _closing = null;
  }

  /// A copy of the key for `Vault`, which destroys it.
  @internal
  SecureKey copyKey() {
    _requireOpen();
    return _key.copy();
  }

  /// Throws [NotProtected] for a vault without protection. Whoever only wants
  /// the files closed, as at the end of the program, calls [close].
  @override
  Future<void> lock() =>
      isProtected ? close() : Future.error(const NotProtected());

  /// Closes everything and destroys the key, of either kind of vault.
  Future<void> close() => _locking ??= Future.microtask(_lock);

  Future<void> _lock() async {
    await suspend();
    await _limited([..._keyUses]);
    _key.dispose();
    unawaited(
      Future.wait([_filesClosed, ..._keyUses]).whenComplete(_released.complete),
    );
    await _limited([for (final clear in _afterLock) Future.sync(clear)]);
  }

  Future<void> _close() async {
    _forward.copying?.stop();
    await _limited([for (final finish in _unfinishedWork) Future.sync(finish)]);
    _filesClosed = Future.wait([
      _filesClosed,
      for (final database in _databases.values)
        _ignoring(database.then(EncryptedDatabase.close)),
    ]);
    _databases.clear();
    await _limited([_filesClosed, ?_forwarding]);
  }

  void _requireForward() {
    if (needsForward) throw StateError('the steps are not done');
  }

  void _requireOpen() {
    if (!isOpen) throw StateError('the vault is closed');
  }

  /// Its key lay open. A slot for a passphrase would only pretend that it does
  /// not, so there is no way to add one here.
  void _requireProtected() {
    if (!isProtected) throw const NotProtected();
  }

  static Future<void> _limited(List<Future<void>> work) =>
      Future.wait(work.map(_ignoring)).timeout(patience, onTimeout: () => []);

  static Future<void> _ignoring(Future<Object?> work) =>
      work.then((_) {}, onError: (_) {});
}
