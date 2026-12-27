// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What every store does with its database. Real steps, also of a process that
// is killed meanwhile, are tested where the stores are.
library;

import 'package:app_core/app_core.dart';
import 'package:app_core/stored.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:test/test.dart';

void main() {
  late Database db;
  setUp(() async {
    db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
  });
  tearDown(() => db.close());

  Future<Object?> pragma(String name) async =>
      (await db.rawQuery('PRAGMA $name')).single.values.single;
  final startFailed = throwsA(
    isA<AccountException>().having(
      (e) => e.failure,
      'failure',
      AccountFailure.startFailed,
    ),
  );

  test('takes the missing steps only, and none back', () async {
    final taken = <int>[];
    SchemaStep step(int number) => (t) async {
      taken.add(number);
      await t.execute('CREATE TABLE step$number (value TEXT)');
    };
    await takeSteps(db, [step(1)]);
    await takeSteps(db, [step(1), step(2)]);
    await takeSteps(db, [step(1), step(2)]);
    expect(taken, [1, 2]);
    expect(await pragma('user_version'), 2);
    await expectLater(takeSteps(db, [step(1)]), startFailed);
    await db.execute('PRAGMA user_version = -1');
    await expectLater(takeSteps(db, [step(1)]), startFailed);
  });

  test('a deletion that was interrupted is made good', () async {
    await takeSteps(db, [(t) => t.execute('CREATE TABLE a (value TEXT)')]);
    await expectLater(
      deleteForGood(db, () async => throw StateError('invented')),
      throwsStateError,
    );
    expect(await pragma('application_id'), 1);
    await deleteForGood(db, () async {});
    expect(await pragma('application_id'), 0);
    await deleteForGood(db, () async => db.delete('a'), isSmall: true);
    expect(await pragma('application_id'), 0);
  });
}
