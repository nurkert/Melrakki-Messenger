// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_vault/app_vault.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('protection-'));
  tearDown(() => root.deleteSync(recursive: true));

  for (final part in ProtectionPart.values) {
    test('${part.name} works here, as often as asked', () async {
      final folder = Directory('${root.path}/try');
      for (var i = 0; i < 3; i++) {
        await checkProtection(part, folder);
        expect(root.listSync(), isEmpty, reason: 'nothing may stay');
      }
    });
  }

  test('what an ended try has left is in nobody\'s way', () async {
    final folder = Directory('${root.path}/try')..createSync();
    File('${folder.path}/try.db').writeAsStringSync('half a database');
    File('${folder.path}/try.db-wal').writeAsStringSync('half a log');
    await checkProtection(ProtectionPart.database, folder);
    expect(root.listSync(), isEmpty);
  });

  test('a folder that cannot be written is a failure', () async {
    File('${root.path}/taken').writeAsStringSync('');
    await expectLater(
      checkProtection(ProtectionPart.database, Directory('${root.path}/taken')),
      throwsA(isA<ProtectionNotTried>()),
    );
  });
}
