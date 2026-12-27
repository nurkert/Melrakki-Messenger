// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_vault/app_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('safety-'));
  tearDown(() => root.deleteSync(recursive: true));

  for (final part in SafetyPart.values) {
    test('${part.name} works here, as often as asked', () async {
      final folder = Directory('${root.path}/try');
      for (var i = 0; i < 3; i++) {
        await checkSafety(part, folder);
        expect(root.listSync(), isEmpty, reason: 'nothing may stay');
      }
    });
  }

  test('what an ended try has left is in nobody\'s way', () async {
    final folder = Directory('${root.path}/try')..createSync();
    File('${folder.path}/try.db').writeAsStringSync('half a database');
    File('${folder.path}/try.db-wal').writeAsStringSync('half a log');
    await checkSafety(SafetyPart.database, folder);
    expect(root.listSync(), isEmpty);
  });

  test('a folder that cannot be written is a failure', () async {
    File('${root.path}/taken').writeAsStringSync('');
    await expectLater(
      checkSafety(SafetyPart.database, Directory('${root.path}/taken')),
      throwsA(isA<SafetyNotTried>()),
    );
  });

  test('only what cannot be written is taken for a full disk', () {
    // READONLY, IOERR while writing, FULL, CANTOPEN; also with more detail.
    for (final code in [8, 10, 778, 13, 14]) {
      expect(judgeDatabaseFault(_Fault(code)), isA<SafetyNotTried>());
    }
    // ERROR, CORRUPT, NOTADB, and a fault without a number.
    for (final code in [1, 11, 26, null]) {
      expect(judgeDatabaseFault(_Fault(code)), isA<SafetyFailed>());
    }
  });
}

final class _Fault extends DatabaseException {
  _Fault(this._code) : super('');

  final int? _code;

  @override
  int? getResultCode() => _code;

  @override
  Object? get result => null;
}
