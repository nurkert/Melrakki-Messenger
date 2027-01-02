// SPDX-License-Identifier: AGPL-3.0-or-later

/// A real vault for the tests of other packages, which may not use libsodium
/// themselves. The app must not import this: the passphrase is cheap to guess.
library;

import 'dart:io';

import 'package:sodium/sodium_sumo.dart';

import 'app_vault.dart';

/// Without [deviceKeys] it is like Linux or a Mac build without a signature.
/// With [openKeys] it may have no protection.
Future<Vault> testVault(
  Directory directory, {
  TestDeviceKeys? deviceKeys,
  TestDeviceKeys? openKeys,
  DateTime Function()? now,
  KnownSchema? Function(String name)? known,
  CopiedBefore copied = Vault.onlyBehind,
  Set<String> marks = const {},
}) async => Vault(
  sodium: await SodiumSumoInit.init(),
  directory: directory,
  slots: FileSlotStore(directory),
  deviceKeys: deviceKeys,
  openKeys: openKeys == null ? null : OpenKeys(system: openKeys),
  cost: PassphraseCost.minimum,
  now: now ?? DateTime.now,
  known: known ?? (_) => null,
  copied: copied,
  marks: marks,
);

/// Stands for a key store with biometrics, in memory.
class TestDeviceKeys implements DeviceKeyHolder {
  final _keys = <String, SecureKey>{};

  /// What a program finds that starts when this one ends right now.
  TestDeviceKeys copy() => TestDeviceKeys()
    .._keys.addAll({
      for (final MapEntry(:key, :value) in _keys.entries) key: value.copy(),
    });

  /// As if the person cancelled or the device had no biometrics.
  bool refuses = false;

  /// How often the person was asked, and what they take their time for.
  int asked = 0;
  Future<void>? thinking;

  @override
  Future<void> store(String id, SecureKey key) async =>
      refuses ? throw StateError('refused') : _keys[id] = key.copy();

  @override
  Future<SecureKey?> release(String id) async {
    asked++;
    await thinking;
    return refuses ? null : _keys[id]?.copy();
  }

  @override
  Future<void> keepOnly(String? id) async =>
      _keys.removeWhere((other, _) => other != id);
}
