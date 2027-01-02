// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_vault/app_vault.dart';
import 'package:app_vault/testing_vault.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'protection_support.dart' show fillPersonal;
import 'vault_child.dart';

/// "a" and "b" have taken two steps, and "b" has a second number in a table.
KnownSchema? _known(String name) => switch (name) {
  'a' => const {schemaVersion: 2},
  'b' => const {schemaVersion: 2, "SELECT v FROM other WHERE k = 'version'": 9},
  _ => null,
};

void main() {
  late Directory root;
  late Directory folder;
  late TestDeviceKeys keys;

  setUp(() {
    root = Directory.systemTemp.createTempSync('newer-');
    folder = Directory('${root.path}/vault');
    keys = TestDeviceKeys();
  });
  tearDown(() => root.deleteSync(recursive: true));

  Future<Vault> open() => testVault(folder, deviceKeys: keys, known: _known);

  /// Leaves a vault in which [change] was the last that happened.
  Future<void> fill(
    Future<void> Function(Future<Database> Function(String) open) change,
  ) async {
    final vault = await open();
    final session = await vault.create(
      recoveryKey: confirmed(oldRecoveryKey),
      passphrase: oldPassphrase,
      deviceSlot: true,
    );
    for (final name in ['a', 'b', 'c']) {
      final db = await session.openDatabase(name);
      await db.execute('CREATE TABLE notes (text TEXT)');
      await db.execute('PRAGMA user_version = 2');
    }
    await change(session.openDatabase);
    await session.close();
    await vault.release();
  }

  Map<String, List<int>> contents() => {
    for (final file in folder.listSync().whereType<File>())
      // The index of a journal is made anew by whoever reads it.
      if (!file.path.endsWith('-shm') && !file.path.endsWith('attempts'))
        p.basename(file.path): file.readAsBytesSync(),
  };

  final ways = <String, Future<VaultSession> Function(Vault)>{
    'the passphrase': (v) => v.unlockWithPassphrase(oldPassphrase),
    'the recovery key': (v) => v.unlockWithRecoveryKey(oldRecoveryKey),
    'the device': (v) => v.unlockWithDevice(),
  };

  Future<void> expectRefused() async {
    final before = contents();
    for (final MapEntry(key: name, value: way) in ways.entries) {
      final vault = await open();
      await expectLater(way(vault), throwsA(isA<VaultIsNewer>()), reason: name);
      expect(contents(), before, reason: name);
      await vault.release();
    }
  }

  Future<void> expectOpens() async {
    final vault = await open();
    final session = await vault.unlockWithPassphrase(oldPassphrase);
    expect(await (await session.openDatabase('a')).query('notes'), isEmpty);
    await session.close();
    await vault.release();
  }

  test('a vault of this version opens', () async {
    await fill((open) async {
      final b = await open('b');
      await b.execute('CREATE TABLE other (k TEXT, v TEXT)');
      await b.insert('other', {'k': 'version', 'v': '9'});
    });
    await expectOpens();
  });

  test('one with a higher number opens in no way and stays as it is', () async {
    await fill((open) async {
      await (await open('b')).execute('PRAGMA user_version = 3');
    });
    await expectRefused();
  });

  test('so does one with a higher number in a table', () async {
    await fill((open) async {
      final b = await open('b');
      await b.execute('CREATE TABLE other (k TEXT, v TEXT)');
      // As a text it would be lower than 9.
      await b.insert('other', {'k': 'version', 'v': '10'});
    });
    await expectRefused();
  });

  test('a file that nobody asks about does not count', () async {
    await fill((open) async {
      await (await open('c')).execute('PRAGMA user_version = 99');
    });
    await expectOpens();
  });

  test('the number counts when only the journal has it', () async {
    final copy = Directory('${root.path}/copy')..createSync();
    await fill((open) async {
      // Everything before is in the file, and the newer version was killed
      // right after this.
      final b = await open('b');
      await b.rawQuery('PRAGMA wal_checkpoint(TRUNCATE)');
      await b.execute('PRAGMA user_version = 3');
      for (final file in folder.listSync().whereType<File>()) {
        file.copySync(p.join(copy.path, p.basename(file.path)));
      }
    });
    folder.deleteSync(recursive: true);
    copy.renameSync(folder.path);
    expect(File('${folder.path}/b-wal').lengthSync(), isPositive);
    await expectRefused();
    // Also where nothing but the two files has survived.
    for (final file in folder.listSync().whereType<File>()) {
      if (file.path.endsWith('-shm')) file.deleteSync();
    }
    await expectRefused();
  });

  test('a damaged file hides no newer one and is not called newer', () async {
    await fill((open) async {});
    final a = File('${folder.path}/a');
    final whole = a.readAsBytesSync();
    a.writeAsBytesSync([for (final byte in whole) byte ^ 0xff]);
    final vault = await open();
    final session = await vault.unlockWithPassphrase(oldPassphrase);
    await expectLater(
      session.openDatabase('a'),
      throwsA(isA<DatabaseNotOpened>()),
    );
    await (await session.openDatabase('b')).execute('PRAGMA user_version = 3');
    await session.close();
    await vault.release();
    await expectRefused();
  });

  test('a vault without protection is refused the same way', () async {
    final openKeys = TestDeviceKeys();
    Future<Vault> unprotected() =>
        testVault(folder, openKeys: openKeys, known: _known);
    var vault = await unprotected();
    final session = await vault.createWithoutProtection(
      shown: KeyPlace.file,
      fill: fillPersonal,
    );
    await (await session.openDatabase('a')).execute('PRAGMA user_version = 3');
    await session.close();
    await vault.release();
    final before = contents();
    vault = await unprotected();
    await expectLater(
      vault.openWithoutProtection(),
      throwsA(isA<VaultIsNewer>()),
    );
    expect(contents(), before);
    // It can still be erased.
    await vault.erase();
    expect(await vault.isCreated(), isFalse);
    await vault.release();
  });
}
