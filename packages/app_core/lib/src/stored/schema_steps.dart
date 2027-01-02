// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:sqflite_common/sqlite_api.dart';

import '../chat/account.dart';

/// Brings a database from one version to the next. One that was merged is never
/// changed: databases exist that have taken it already.
typedef SchemaStep = Future<void> Function(Transaction t);

/// Brings a database to the version `steps.length`, all in one transaction.
/// Throws [AccountFailure.startFailed] for a newer one and changes nothing in
/// it. If the newer app was killed, SQLite may still move its journal into the
/// file when the database closes: other bytes, the same content.
Future<void> takeSteps(Database db, List<SchemaStep> steps) async {
  final version =
      (await db.rawQuery('PRAGMA user_version')).single.values.single! as int;
  // No version of ours is negative. Such a file is not one to work on.
  if (version < 0 || version > steps.length) {
    throw const AccountException(AccountFailure.startFailed);
  }
  if (version == steps.length) return;
  await db.transaction((t) async {
    for (final step in steps.skip(version)) {
      await step(t);
    }
    await t.execute('PRAGMA user_version = ${steps.length}');
  });
}

/// Moves the journal of [db] into its file and empties it. Otherwise the old
/// pages, with what was deleted, stay there for a while. Fails if something
/// else keeps the database from that.
Future<void> emptyJournal(Database db) async {
  final result = await db.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
  if (result.firstOrNull?['busy'] != 0) {
    throw const AccountException(AccountFailure.unexpected);
  }
}

/// Something was deleted from [db], and copies of it can be left where rows have
/// moved from one page to another. For whoever has no time for [deleteForGood]
/// now: with this mark it does its work later, also if it has nothing to delete.
Future<void> markUntidy(DatabaseExecutor db) =>
    db.execute('PRAGMA application_id = 1');

/// Whether [db] has the mark of [markUntidy], or [deleteForGood] was interrupted.
Future<bool> isUntidy(DatabaseExecutor db) async =>
    (await db.rawQuery('PRAGMA application_id')).single.values.single != 0;

/// Runs [work], which deletes for good, and then writes [db] anew if anything
/// was changed. SQLite overwrites a row that is deleted, but not the copies
/// that stay in a page when its other rows move to the next one.
///
/// The mark lies in the head of the file. So the next time makes good what was
/// interrupted, although nothing is left to delete.
///
/// What was deleted before without this can have left copies too. A database
/// that [isSmall] is written anew each time for that.
Future<void> deleteForGood(
  Database db,
  Future<void> Function() work, {
  bool isSmall = false,
}) async {
  Future<Object?> number(String sql) async =>
      (await db.rawQuery(sql)).single.values.single;
  const changes = 'SELECT total_changes()';
  final wasInterrupted = await isUntidy(db);
  await markUntidy(db);
  final before = await number(changes);
  await work();
  if (isSmall || wasInterrupted || await number(changes) != before) {
    await db.execute('VACUUM');
    // What is new lies in the journal now, and what was deleted still in the
    // file. So the mark goes only after this.
    await emptyJournal(db);
  }
  await db.execute('PRAGMA application_id = 0');
  await emptyJournal(db);
}
