// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_vault/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../../../app_matrix/test/support/stepped_database.dart';

export '../../../app_matrix/test/support/stepped_database.dart' show Point;

/// The files of a vault that hold mails, and beside them a folder that stands
/// for the place of the secrets.
base class MailStorage implements MailDatabases, MailSecrets {
  MailStorage(this.directory, this.key, {this.isPlain = false, this.point});

  static Future<MailStorage> temporary({bool isPlain = false}) async =>
      MailStorage(
        Directory.systemTemp.createTempSync('mail-'),
        await testKey(),
        isPlain: isPlain,
      );

  final Directory directory;
  final SecureKey key;

  /// Without encryption, but else as the app has them: the bytes of the files
  /// show what somebody with the key could find in every page and journal.
  final bool isPlain;

  /// Called before every call to a database.
  final Point? point;

  final opened = <String, Database>{};

  /// Thrown by [forget] and [delete].
  Exception? failure;

  @override
  Future<Database> open(String name) async =>
      opened[name] = await openFile('${directory.path}/$name.db');

  /// Opened by [openIndex] last.
  final indexes = <String, EncryptedSearchIndex>{};

  @override
  Future<SearchIndex> openIndex(String name) async => indexes[name] =
      await EncryptedSearchIndex.open(() => open(name), () async {
        await delete(name);
        return open(name);
      });

  int? free = 1 << 40;

  @override
  int? freeSpace() => free;

  Future<Database> openFile(String path) async {
    final db = isPlain
        ? PlainDatabase(await _openPlain(path))
        : await EncryptedDatabase.open(path, key);
    return point == null ? db : SteppedDatabase(db, point!);
  }

  static Future<Database> _openPlain(String path) =>
      databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          singleInstance: false,
          onConfigure: (db) async {
            // schema_test.dart compares these with the ones of the app.
            await db.rawQuery('PRAGMA journal_mode = WAL');
            await db.execute('PRAGMA secure_delete = ON');
            await db.execute('PRAGMA temp_store = MEMORY');
          },
        ),
      );

  @override
  Future<void> delete(String name) async {
    if (failure case final failure?) throw failure;
    await opened.remove(name)?.close();
    for (final end in ['', '-wal', '-shm']) {
      await point?.call();
      final file = File('${directory.path}/$name.db$end');
      if (file.existsSync()) file.deleteSync();
    }
  }

  File _secret(String accountId) => File('${directory.path}/secret-$accountId');

  void writeSecret(String accountId, String text) =>
      _secret(accountId).writeAsStringSync(text);

  bool hasSecret(String accountId) => _secret(accountId).existsSync();

  @override
  Future<void> forget(String accountId) async {
    if (failure case final failure?) throw failure;
    await point?.call();
    if (hasSecret(accountId)) _secret(accountId).deleteSync();
  }

  Future<MailStore> openStore({
    DeviceProfile profile = const PersonalProfile(),
    DateTime? oldest,
    int? budget,
    DateTime Function() now = DateTime.now,
  }) => MailStore.open(
    databases: this,
    secrets: this,
    profile: profile,
    oldest: oldest,
    budget: budget,
    now: now,
  );

  /// As a lock does.
  Future<void> closeAll() async {
    for (final db in opened.values) {
      await db.close();
    }
    opened.clear();
  }

  /// What would be left if the program was killed now. Only while nothing is
  /// being written.
  MailStorage snapshot() {
    final copy = Directory.systemTemp.createTempSync('mail-');
    for (final file in directory.listSync().whereType<File>()) {
      // SQLite makes it again from the journal.
      if (file.path.endsWith('-shm')) continue;
      file.copySync('${copy.path}/${file.uri.pathSegments.last}');
    }
    return MailStorage(copy, key, isPlain: isPlain);
  }

  /// Runs [work] on a file past all of the code.
  Future<T> inspect<T>(
    String name,
    Future<T> Function(Database db) work,
  ) async {
    final db = await openFile('${directory.path}/$name.db');
    try {
      return await work(db);
    } finally {
      await db.close();
    }
  }

  /// As a broken disk does.
  Future<void> overwrite(String name) async {
    final file = File('${directory.path}/$name');
    file.writeAsBytesSync(List.filled(file.lengthSync(), 0x5A));
  }

  List<String> get fileNames => [
    for (final file in directory.listSync().whereType<File>())
      file.uri.pathSegments.last,
  ]..sort();

  Future<void> dispose() async {
    await closeAll();
    directory.deleteSync(recursive: true);
  }
}

/// Deletes a mail that shares its lane with no other one, past all of the code.
Future<void> deletePastStore(Database db, int mailId) async {
  for (final table in [
    'knots', 'filed', 'topics', 'links', 'places', 'heads', //
    'order_facts', 'order_hands',
  ]) {
    await db.execute('DELETE FROM $table WHERE mail_id = $mailId');
  }
  await db.execute('DELETE FROM mails WHERE id = $mailId');
}

/// Every table with its rows, in a fixed order.
Future<Map<String, List<String>>> dumpOf(Database db) async => {
  for (final table in await db.query(
    'sqlite_master',
    where: "type = 'table' AND name NOT LIKE 'sqlite_stat%'",
    orderBy: 'name',
  ))
    '${table['name']}': [
      for (final row in await db.query('${table['name']}'))
        row.values.map((value) => '$value').join('|'),
    ]..sort(),
};
