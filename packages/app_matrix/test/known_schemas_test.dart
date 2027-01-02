// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_core/stored.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:app_matrix/src/trust_store.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/former_databases.dart';
import 'support/storage.dart';

void main() {
  setUpAll(loadLibrary);

  // Otherwise a vault of a newer version would be opened, or one of this
  // version refused.
  test('the app knows the numbers of every file of an account', () async {
    final storage = await Storage.temporary();
    addTearDown(() => storage.directory.deleteSync(recursive: true));
    final account = await storage.openAccount();
    addTearDown(account.close);
    expect(storage.opened.keys, unorderedEquals(matrixSchemas.keys));
    for (final MapEntry(key: name, value: schema) in matrixSchemas.entries) {
      for (final MapEntry(key: number, value: newest) in schema.entries) {
        final [row] = await storage.opened[name]!.rawQuery(number);
        expect('${row.values.single}', '$newest', reason: '$name: $number');
      }
    }
  });

  test('a file of the SDK from a newer version is refused', () async {
    final storage = await Storage.temporary();
    addTearDown(() => storage.directory.deleteSync(recursive: true));
    await (await storage.openAccount()).close();
    final db = await storage.open('matrix');
    await db.update('box_client', {'v': '9999'}, where: "k = 'version'");
    await db.close();
    await expectLater(storage.openAccount(), throwsA(isA<AccountException>()));
  });

  /// The number that each file has of each kind.
  Future<Map<String, String>> numbersOf(Storage storage) async => {
    for (final MapEntry(key: name, value: schema) in matrixSchemas.entries)
      for (final statement in schema.keys)
        '$name: $statement': await storage.inspect(
          name,
          (db) async =>
              '${(await db.rawQuery(statement)).single.values.single}',
        ),
  };

  for (final profile in [
    const PersonalProfile(),
    const WorkplaceProfile(KeptDays.seven),
  ]) {
    test('the steps alone bring every file to this version, '
        '${profile.runtimeType}', () async {
      final storage = await Storage.temporary();
      addTearDown(() => storage.directory.deleteSync(recursive: true));
      await (await storage.openAccount(profile: profile)).close();
      final newest = await numbersOf(storage);
      expect(newest, {
        for (final MapEntry(key: name, value: schema) in matrixSchemas.entries)
          for (final MapEntry(key: statement, value: number) in schema.entries)
            '$name: $statement': '$number',
      });
      await storage.inspect('matrix', (db) async {
        await db.execute('PRAGMA user_version = 0');
        await db.update('box_client', {'v': '11'}, where: "k = 'version'");
      });
      for (final (name, former) in [
        ('matrix_trust', formerTrust),
        ('matrix_work', formerWork),
      ]) {
        for (final end in ['', '-wal', '-shm']) {
          final file = File('${storage.directory.path}/$name.db$end');
          if (file.existsSync()) file.deleteSync();
        }
        await storage.inspect(name, (db) => writeFormer(db, former, 1));
      }
      await storage.inspect('matrix_files', (db) async {
        for (final row in await db.query(
          'sqlite_master',
          where: "type = 'table' AND name LIKE '%picture%'",
        )) {
          await db.execute('DROP TABLE ${row['name']}');
        }
        await db.execute('PRAGMA user_version = 1');
      });
      expect(await numbersOf(storage), isNot(newest));

      for (final name in matrixSchemas.keys) {
        await storage.inspect(
          name,
          (db) => bringMatrixForward(name, db, profile),
        );
      }
      expect(await numbersOf(storage), newest);
      await (await storage.openAccount(profile: profile)).close();
    });
  }

  for (final name in ['matrix_trust', 'matrix_work', 'matrix_files']) {
    test('a disk that is full in a step of $name is told apart', () async {
      final storage = await Storage.temporary();
      addTearDown(() => storage.directory.deleteSync(recursive: true));
      await storage.inspect(name, (db) async {
        // As little room as on a full disk.
        await db.execute('CREATE TABLE one (n INTEGER)');
        final [pages] = await db.rawQuery('PRAGMA page_count');
        await db.rawQuery('PRAGMA max_page_count = ${pages.values.single}');
        await expectLater(
          bringMatrixForward(name, db, const PersonalProfile()),
          throwsA(isA<NoRoomForStep>()),
        );
      });
    });
  }

  test(
    'the mark of a copy stays, and stops whoever does not expect it',
    () async {
      final storage = await Storage.temporary();
      addTearDown(() => storage.directory.deleteSync(recursive: true));
      await storage.inspect(matrixMarked, (db) async {
        await writeFormer(db, formerTrust, 1);
        await db.execute('PRAGMA user_version = ${1 + markOfCopy}');
        await expectLater(
          TrustStore.open(db),
          throwsA(isA<AccountException>()),
        );
        await bringMatrixForward(matrixMarked, db, const PersonalProfile());
        expect(await versionOf(db), TrustStore.steps.length + markOfCopy);
        await db.execute('PRAGMA user_version = ${TrustStore.steps.length}');
        await TrustStore.open(db);
      });
    },
  );

  test('a file that is none of an account takes no steps', () async {
    final storage = await Storage.temporary();
    addTearDown(() => storage.directory.deleteSync(recursive: true));
    await storage.inspect(
      'another',
      (db) => expectLater(
        () => bringMatrixForward('another', db, const PersonalProfile()),
        throwsA(anything),
      ),
    );
  });
}
