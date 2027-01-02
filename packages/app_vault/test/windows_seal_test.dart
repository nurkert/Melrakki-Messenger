// SPDX-License-Identifier: AGPL-3.0-or-later
//
// CI runs this file on Windows as well, where the system really seals the key.
import 'dart:io';
import 'dart:typed_data';

import 'package:app_vault/app_vault.dart';
import 'package:app_vault/src/keys/windows_seal.dart';
import 'package:flutter_test/flutter_test.dart';

import 'protection_support.dart';
import 'vault_child.dart';

void main() {
  late Directory root;
  setUp(() => root = Directory.systemTemp.createTempSync('sealed-'));
  tearDown(() => root.deleteSync(recursive: true));

  test('Windows opens what it has sealed, and nothing else', () {
    const seal = WindowsSeal();
    final key = Uint8List.fromList(List.generate(32, (i) => i));
    final sealed = seal.seal(key);
    expect(sealed.length, greaterThan(32));
    expect(seal.seal(key), isNot(sealed));
    expect(seal.open(sealed), key);
    expect(seal.open(Uint8List.fromList(sealed)..[60] ^= 1), isNull);
    expect(seal.open(Uint8List.fromList(sealed)..last ^= 1), isNull);
    expect(seal.open(key), isNull);
    expect(seal.open(Uint8List(0)), isNull);
  }, skip: Platform.isWindows ? null : 'only Windows has the function');

  test('the vault of a system without a plugin, there and back', () async {
    final place = Platform.isWindows ? KeyPlace.system : KeyPlace.file;
    final directory = Directory('${root.path}/vault');
    Future<Vault> open() => platformVault(
      directory,
      const BiometricPromptText(title: 'T', subtitle: 'S', cancel: 'C'),
      known: (_) => null,
      copied: Vault.onlyBehind,
      marks: const {},
      hasKeyStore: false,
    );
    final vault = await open();
    expect(await vault.newKeyPlace(), place);
    await fillOthers(
      await vault.createWithoutProtection(shown: place, fill: fillPersonal),
    );
    final [key] = Directory('${directory.path}.keys').listSync();
    // Windows wraps it, anywhere else it lies there as it is.
    expect(
      (key as File).lengthSync(),
      Platform.isWindows ? greaterThan(32) : 32,
    );
    await vault.release();

    final again = await open();
    expect(await again.isProtected(), isFalse);
    await requireWhole(await again.openWithoutProtection());
    await requireWhole(
      await again.addProtection(
        recoveryKey: confirmed(newRecoveryKey),
        passphrase: newPassphrase,
      ),
    );
    expect(again.hasRemains, isFalse);
    expect(key.existsSync(), isFalse);
    await requireWhole(
      await again.removeProtection(shown: place, passphrase: newPassphrase),
    );
    expect(again.hasRemains, isFalse);
    await again.release();

    final third = await open();
    expect(await third.isCreated(), isTrue);
    await requireWhole(await third.openWithoutProtection());
    await third.erase();
    expect(await third.isCreated(), isFalse);
    await third.release();
  }, skip: Platform.isLinux ? 'Linux asks its keyring through a plugin' : null);
}
