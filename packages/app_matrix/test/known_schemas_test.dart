// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
