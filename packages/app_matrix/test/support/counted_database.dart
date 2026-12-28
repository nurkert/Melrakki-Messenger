// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:sqflite_common/sqlite_api.dart';

import 'stepped_database.dart';

/// Counts what is read from a database and written to it. Unlike a time that says the
/// same on every computer.
final class CountedDatabase extends SteppedDatabase {
  CountedDatabase(Database to) : super(to, _none);

  static Future<void> _none() async {}
  static const _events = 'box_events';

  /// How many questions there were, by the table.
  final queries = <String, int>{};

  /// How many rows were written, by the table.
  final writes = <String, int>{};

  /// How many characters they had, in all tables.
  int written = 0;

  /// How many batches and single writes had events of chats in them. The search
  /// writes others afterwards, more of them the more there is.
  int eventWrites = 0;

  /// Called before each of them.
  Future<void> Function()? beforeCommit;

  void reset() {
    queries.clear();
    writes.clear();
    written = eventWrites = 0;
  }

  static void _add(Map<String, int> counts, String table) =>
      counts.update(table, (n) => n + 1, ifAbsent: () => 1);

  void _write(String table, Map<String, Object?> values) {
    _add(writes, table);
    for (final value in values.values) {
      if (value is String) written += value.length;
    }
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) {
    _add(queries, table);
    return super.query(
      table,
      distinct: distinct,
      columns: columns,
      where: where,
      whereArgs: whereArgs,
      groupBy: groupBy,
      having: having,
      orderBy: orderBy,
      limit: limit,
      offset: offset,
    );
  }

  @override
  Future<int> insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    _write(table, values);
    if (table == _events) eventWrites++;
    return super.insert(table, values, conflictAlgorithm: conflictAlgorithm);
  }

  @override
  Batch batch() => _CountedBatch(super.batch(), this);
}

final class _CountedBatch implements Batch {
  _CountedBatch(this._to, this._counts);

  final Batch _to;
  final CountedDatabase _counts;
  bool _hasEvents = false;

  @override
  void execute(String sql, [List<Object?>? arguments]) =>
      _to.execute(sql, arguments);

  @override
  void insert(
    String table,
    Map<String, Object?> values, {
    String? nullColumnHack,
    ConflictAlgorithm? conflictAlgorithm,
  }) {
    _counts._write(table, values);
    _hasEvents |= table == CountedDatabase._events;
    _to.insert(table, values, conflictAlgorithm: conflictAlgorithm);
  }

  @override
  void delete(String table, {String? where, List<Object?>? whereArgs}) =>
      _to.delete(table, where: where, whereArgs: whereArgs);

  @override
  Future<List<Object?>> commit({
    bool? exclusive,
    bool? noResult,
    bool? continueOnError,
  }) async {
    if (_hasEvents) _counts.eventWrites++;
    await _counts.beforeCommit?.call();
    return _to.commit(noResult: noResult);
  }

  // The SDK uses nothing else.
  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
