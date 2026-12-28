// SPDX-FileCopyrightText: 2019-Present Famedly GmbH
//
// SPDX-License-Identifier: AGPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:sqflite_common/sqflite.dart';

import 'zone_transaction_mixin.dart';

/// Key-Value store abstraction over Sqflite so that the sdk database can use
/// a single interface for all platforms. API is inspired by Hive.
class BoxCollection with ZoneTransactionMixin {
  final Database _db;
  final Set<String> boxNames;
  final String name;

  BoxCollection(this._db, this.boxNames, this.name);

  static Future<BoxCollection> open(
    String name,
    Set<String> boxNames, {
    Object? sqfliteDatabase,
    DatabaseFactory? sqfliteFactory,
    dynamic idbFactory,
    int version = 1,
  }) async {
    if (sqfliteDatabase is! Database) {
      throw ('You must provide a Database `sqfliteDatabase` for use on native.');
    }
    final batch = sqfliteDatabase.batch();
    for (final name in boxNames) {
      batch.execute(
        'CREATE TABLE IF NOT EXISTS $name (k TEXT PRIMARY KEY NOT NULL, v TEXT)',
      );
      batch.execute(
        'DROP INDEX IF EXISTS k_index',
      ); // Previously we have created a redundant index. We can safely remove it.
    }
    await batch.commit(noResult: true);
    return BoxCollection(sqfliteDatabase, boxNames, name);
  }

  Box<V> openBox<V>(String name) {
    if (!boxNames.contains(name)) {
      throw ('Box with name $name is not in the known box names of this collection.');
    }
    return Box<V>(name, this);
  }

  Batch? _activeBatch;

  /// What was changed in the running transaction, by box.
  final _changed = <Box<dynamic>, Set<String>>{};

  /// Boxes that were emptied in the running transaction. What is still in their
  /// tables is gone.
  final _cleared = <Box<dynamic>>{};

  /// Lists of the running transaction that are not in its batch yet. One that
  /// grows with every event would be encoded and written as a whole each time.
  final _lists = <Box<dynamic>, Map<String, Object?>>{};

  Future<void> transaction(
    Future<void> Function() action, {
    List<String>? boxNames,
  }) => zoneTransaction(
    () {
      // One inside of another is a part of it. With a batch of its own, what the
      // outer one writes after it would be stored at once, before the rest.
      _activeBatch ??= _db.batch();
      return action();
    },
    commit: () async {
      final batch = _activeBatch!;
      for (final MapEntry(key: box, value: lists) in _lists.entries) {
        for (final MapEntry(:key, :value) in lists.entries) {
          box._insert(batch, key, value);
        }
      }
      // What is written from now on is newer, and waits for the batch.
      _activeBatch = null;
      _lists.clear();
      await batch.commit(noResult: true);
      _forgetChanges();
    },
    rollback: () {
      // Nothing of it was stored, so the cache must not say otherwise.
      for (final MapEntry(key: box, value: keys) in _changed.entries) {
        keys.forEach(box._quickAccessCache.remove);
        box._quickAccessCachedKeys = null;
      }
      for (final box in _cleared) {
        box.clearQuickAccessCache();
      }
      _activeBatch = null;
      _lists.clear();
      _forgetChanges();
    },
  );

  void _forgetChanges() {
    _changed.clear();
    _cleared.clear();
  }

  Future<void> clear() => transaction(() async {
    for (final name in boxNames) {
      await _db.delete(name);
    }
  });

  Future<void> close() => zoneTransaction(_db.close);

  @Deprecated('use collection.deleteDatabase now')
  static Future<void> delete(String path, [dynamic factory]) =>
      (factory ?? databaseFactory).deleteDatabase(path);

  Future<void> deleteDatabase(String path, [dynamic factory]) async {
    await close();
    await (factory ?? databaseFactory).deleteDatabase(path);
  }
}

class Box<V> {
  final String name;
  final BoxCollection boxCollection;
  final Map<String, V?> _quickAccessCache = {};

  /// _quickAccessCachedKeys is only used to make sure that if you fetch all keys from a
  /// box, you do not need to have an expensive read operation twice. There is
  /// no other usage for this at the moment. So the cache is never partial.
  /// Once the keys are cached, they need to be updated when changed in put and
  /// delete* so that the cache does not become outdated.
  Set<String>? _quickAccessCachedKeys;

  static const Set<Type> allowedValueTypes = {
    List<dynamic>,
    Map<dynamic, dynamic>,
    String,
    int,
    double,
    bool,
  };

  Box(this.name, this.boxCollection) {
    if (!allowedValueTypes.any((type) => V == type)) {
      throw Exception(
        'Illegal value type for Box: "$V". Must be one of $allowedValueTypes',
      );
    }
  }

  String? _toString(V? value) {
    if (value == null) return null;
    switch (V) {
      case const (List<dynamic>):
      case const (Map<dynamic, dynamic>):
        return jsonEncode(value);
      case const (String):
      case const (int):
      case const (double):
      case const (bool):
      default:
        return value.toString();
    }
  }

  V? _fromString(Object? value) {
    if (value == null) return null;
    if (value is! String) {
      throw Exception(
        'Wrong database type! Expected String but got one of type ${value.runtimeType}',
      );
    }
    switch (V) {
      case const (int):
        return int.parse(value) as V;
      case const (double):
        return double.parse(value) as V;
      case const (bool):
        return (value == 'true') as V;
      case const (List<dynamic>):
        return List.unmodifiable(jsonDecode(value)) as V;
      case const (Map<dynamic, dynamic>):
        return Map.unmodifiable(jsonDecode(value)) as V;
      case const (String):
      default:
        return value as V;
    }
  }

  bool get _isCleared => boxCollection._cleared.contains(this);

  Future<List<String>> getAllKeys([Transaction? txn]) async {
    if (_quickAccessCachedKeys != null) return _quickAccessCachedKeys!.toList();

    final executor = txn ?? boxCollection._db;

    final result = _isCleared
        ? const <Map<String, Object?>>[]
        : await executor.query(name, columns: ['k']);
    final keys = result.map((row) => row['k'] as String).toSet();

    // Keys may have been written or deleted while the query ran, or in a
    // transaction that is not committed yet. The cache knows all of them; a
    // null value means that the key does not exist.
    for (final entry in _quickAccessCache.entries) {
      if (entry.value == null) {
        keys.remove(entry.key);
      } else {
        keys.add(entry.key);
      }
    }

    _quickAccessCachedKeys = keys;
    return keys.toList();
  }

  Future<Map<String, V>> getAllValues([Transaction? txn]) async {
    final executor = txn ?? boxCollection._db;

    final result = _isCleared
        ? const <Map<String, Object?>>[]
        : await executor.query(name);
    final values = Map.fromEntries(
      result.map(
        (row) => MapEntry(row['k'] as String, _fromString(row['v']) as V),
      ),
    );
    // Those of the running transaction are not in the table yet.
    for (final key in boxCollection._changed[this] ?? const <String>{}) {
      if (_quickAccessCache[key] case final value?) {
        values[key] = value;
      } else {
        values.remove(key);
      }
    }
    return values;
  }

  Future<V?> get(String key, [Transaction? txn]) async {
    if (_quickAccessCache.containsKey(key)) return _quickAccessCache[key];
    if (_isCleared) return null;

    final executor = txn ?? boxCollection._db;

    final result = await executor.query(
      name,
      columns: ['v'],
      where: 'k = ?',
      whereArgs: [key],
    );

    final value = result.isEmpty ? null : _fromString(result.single['v']);
    // A value written while the query ran is newer than the one just read.
    return _quickAccessCache.putIfAbsent(key, () => value);
  }

  Future<List<V?>> getAll(List<String> keys, [Transaction? txn]) async {
    if (_isCleared || !keys.any((key) => !_quickAccessCache.containsKey(key))) {
      return keys.map((key) => _quickAccessCache[key]).toList();
    }

    // The SQL operation might fail with more than 1000 keys. We define some
    // buffer here and half the amount of keys recursively for this situation.
    const getAllMax = 800;
    if (keys.length > getAllMax) {
      final half = keys.length ~/ 2;
      return [
        ...(await getAll(keys.sublist(0, half))),
        ...(await getAll(keys.sublist(half))),
      ];
    }

    final executor = txn ?? boxCollection._db;

    final list = <V?>[];

    final result = await executor.query(
      name,
      where: 'k IN (${keys.map((_) => '?').join(',')})',
      whereArgs: keys,
    );
    final resultMap = Map<String, V?>.fromEntries(
      result.map((row) => MapEntry(row['k'] as String, _fromString(row['v']))),
    );

    // We want to make sure that they values are returnd in the exact same
    // order than the given keys. That's why we do this instead of just return
    // `resultMap.values`.
    // Values in the cache are at least as new as the ones just read.
    for (final entry in resultMap.entries) {
      _quickAccessCache.putIfAbsent(entry.key, () => entry.value);
    }
    list.addAll(
      keys.map(
        (key) => _quickAccessCache.containsKey(key)
            ? _quickAccessCache[key]
            : resultMap[key],
      ),
    );

    return list;
  }

  Future<void> put(String key, V val) async {
    final txn = boxCollection._activeBatch;

    if (txn == null) {
      // Before the database has it: a transaction that begins meanwhile goes on
      // from this value, and must not be written over by it afterwards.
      _quickAccessCache[key] = val;
      _quickAccessCachedKeys?.add(key);
      try {
        await boxCollection._db.insert(name, {
          'k': key,
          'v': _toString(val),
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      } catch (_) {
        if (identical(_quickAccessCache[key], val)) {
          _quickAccessCache.remove(key);
          _quickAccessCachedKeys = null;
        }
        rethrow;
      }
    } else {
      (boxCollection._changed[this] ??= {}).add(key);
      if (val is List) {
        (boxCollection._lists[this] ??= {})[key] = val;
      } else {
        _insert(txn, key, val);
      }
      _quickAccessCache[key] = val;
      _quickAccessCachedKeys?.add(key);
    }
  }

  void _insert(Batch batch, String key, Object? val) => batch.insert(name, {
    'k': key,
    'v': _toString(val as V?),
  }, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<void> delete(String key, [Batch? txn]) async {
    txn ??= boxCollection._activeBatch;
    _noteDeleted([key]);

    if (txn == null) {
      await _deleteAtOnce([key], 'k = ?');
    } else {
      txn.delete(name, where: 'k = ?', whereArgs: [key]);
    }
  }

  Future<void> _deleteAtOnce(List<String> keys, String where) async {
    try {
      await boxCollection._db.delete(name, where: where, whereArgs: keys);
    } catch (_) {
      for (final key in keys) {
        if (_quickAccessCache[key] == null) _quickAccessCache.remove(key);
      }
      _quickAccessCachedKeys = null;
      rethrow;
    }
  }

  /// Before [keys] are deleted. A list that is to be written goes too.
  void _noteDeleted(Iterable<String> keys) {
    for (final key in keys) {
      // Set to null instead remove() so that inside of transactions null is
      // returned.
      _quickAccessCache[key] = null;
      _quickAccessCachedKeys?.remove(key);
    }
    if (boxCollection._activeBatch == null) return;
    (boxCollection._changed[this] ??= {}).addAll(keys);
    keys.forEach(boxCollection._lists[this]?.remove ?? (_) {});
  }

  Future<void> deleteAll(List<String> keys, [Batch? txn]) async {
    txn ??= boxCollection._activeBatch;
    _noteDeleted(keys);

    final placeholder = keys.map((_) => '?').join(',');
    if (txn == null) {
      await _deleteAtOnce(keys, 'k IN ($placeholder)');
    } else {
      txn.delete(name, where: 'k IN ($placeholder)', whereArgs: keys);
    }
  }

  void clearQuickAccessCache() {
    _quickAccessCache.clear();
    _quickAccessCachedKeys = null;
  }

  Future<void> clear([Batch? txn]) async {
    txn ??= boxCollection._activeBatch;
    if (boxCollection._activeBatch != null) {
      boxCollection._cleared.add(this);
      boxCollection._lists.remove(this);
    }

    if (txn == null) {
      await boxCollection._db.delete(name);
    } else {
      txn.delete(name);
    }

    clearQuickAccessCache();
  }
}
