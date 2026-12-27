// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import 'open_keys.dart';
import 'system_key_store.dart';

/// What Android shows while it asks for biometrics. Apple uses its own text.
final class BiometricPromptText {
  const BiometricPromptText({
    required this.title,
    required this.subtitle,
    required this.cancel,
  });

  final String title;
  final String subtitle;
  final String cancel;
}

/// Keychain on Apple, Keystore on Android and the Secret Service on Linux,
/// through `flutter_secure_storage`.
///
/// Read in its source, versions 11.2.0 and 0.4.3 (Apple):
/// - Apple: the flags become a `SecAccessControl`, on macOS in the data
///   protection keychain. There a build needs a provisioning profile and the
///   entitlement `keychain-access-groups`; a signature alone is not enough.
///   Without them every call fails, also listing, so `mayUseKeychain` decides
///   before this class is used. The project lacks the entitlement, because
///   Xcode does not build with it unless a certificate signs.
/// - Android: the Keystore key requires strong biometrics on every use and is
///   lost when the enrolment changes. The encrypted entry itself lies in the
///   app's private preferences, which are useless without the Keystore.
///   Biometrics need Android 9; before that, writing fails.
/// - Linux, 3.0.3: one entry of the keyring holds all of ours. The keyring may
///   be missing, or closed until the person gives its password; then every
///   call fails. It has no biometrics, so nothing guarded is kept there.
///
/// The entries can be read only while the device is unlocked. Nothing of the
/// app runs while it is locked, so it never needs them earlier.
final class PluginKeyStore implements SystemKeyStore {
  const PluginKeyStore(this._prompt, {this.androidEntries});

  static const _storage = FlutterSecureStorage();
  static const _plain = PermanentIds.keychainGroup;
  static const _guarded = '${PermanentIds.keychainGroup}.guarded';

  // The accessibility levels "this device" never move to another device.
  static const _plainMac = MacOsOptions(
    accountName: _plain,
    accessibility: KeychainAccessibility.unlocked_this_device,
  );
  static const _plainIos = IOSOptions(
    accountName: _plain,
    accessibility: KeychainAccessibility.unlocked_this_device,
  );
  static const _guardedMac = MacOsOptions(
    accountName: _guarded,
    accessibility: KeychainAccessibility.passcode,
    accessControlFlags: [AccessControlFlag.biometryCurrentSet],
  );
  static const _guardedIos = IOSOptions(
    accountName: _guarded,
    accessibility: KeychainAccessibility.passcode,
    accessControlFlags: [AccessControlFlag.biometryCurrentSet],
  );

  // By default the plugin deletes all entries on any error.
  static const _plainAndroid = AndroidOptions(
    resetOnError: false,
    migrateOnAlgorithmChange: false,
    storageNamespace: _plain,
  );

  /// Lets the plugin replace a lost key. The other prefix gives these loose
  /// options an object of their own; the plugin would otherwise keep using
  /// them for our entries until the app ends.
  static const _replaceKeyAndroid = AndroidOptions(
    migrateOnAlgorithmChange: false,
    storageNamespace: _plain,
    preferencesKeyPrefix: 'replace-key',
  );

  final BiometricPromptText _prompt;

  /// The folder in which Android keeps the entries of the plugin.
  final Directory? androidEntries;

  /// One namespace per entry: Android ties its key to the namespace, and a
  /// key made before new biometrics were enrolled is lost.
  AndroidOptions _guardedAndroid(String name) => AndroidOptions.biometric(
    resetOnError: false,
    migrateOnAlgorithmChange: false,
    enforceBiometrics: true,
    requireBiometricsPerOperation: true,
    biometricType: AndroidBiometricType.strongBiometricOnly,
    storageNamespace: '$_guarded.$name',
    biometricPromptTitle: _prompt.title,
    biometricPromptSubtitle: _prompt.subtitle,
    biometricPromptNegativeButton: _prompt.cancel,
  );

  /// Lets the plugin discard an entry whose key is already lost. The strict
  /// options would refuse, on a device without biometrics for ever.
  static AndroidOptions _discardAndroid(String name) =>
      AndroidOptions.biometric(
        migrateOnAlgorithmChange: false,
        requireBiometricsPerOperation: true,
        storageNamespace: '$_guarded.$name',
      );

  @override
  Future<Set<String>> names() async => (await _storage.readAll(
    mOptions: _plainMac,
    iOptions: _plainIos,
    aOptions: _plainAndroid,
  )).keys.toSet();

  @override
  Future<String?> read(String name) => _storage.read(
    key: name,
    mOptions: _plainMac,
    iOptions: _plainIos,
    aOptions: _plainAndroid,
  );

  @override
  Future<void> write(String name, String value) => _storage.write(
    key: name,
    value: value,
    mOptions: _plainMac,
    iOptions: _plainIos,
    aOptions: _plainAndroid,
  );

  @override
  Future<void> delete(String name) => _storage.delete(
    key: name,
    mOptions: _plainMac,
    iOptions: _plainIos,
    aOptions: _plainAndroid,
  );

  /// On Android the plugin only says that it will change its file. Read in its
  /// source: it uses `apply()`, which writes the file later, and the change is
  /// lost if the process is killed before. So this looks into that file until
  /// it has the entries that there are now, no less and no more.
  /// The others answer when it is done.
  @override
  Future<void> settle() async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    final expected = await names();
    final file = File('${androidEntries?.path}/$_plain.xml');
    // While it is written the old one has this name, and counts after a kill.
    final old = File('${file.path}.bak');
    for (var i = 0; i < 100; i++) {
      final kept = await _entriesIn(file);
      // Only now: the writing may have begun while the file was read.
      if (setEquals(kept, expected) && !old.existsSync()) return;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw const KeyStoreUnavailable();
  }

  /// The names in the file, or null if it is not written to its end.
  static Future<Set<String>?> _entriesIn(File file) async {
    final String text;
    try {
      text = await file.readAsString();
    } on PathNotFoundException {
      return {};
    } on FileSystemException {
      return null; // Cut off within a character.
    }
    if (!text.trimRight().endsWith('</map>') && !text.contains('<map />')) {
      return null;
    }
    return {
      for (final match in _androidEntry.allMatches(text)) match.group(1)!,
    };
  }

  /// The plugin puts this before every name.
  static final _androidEntry = RegExp(
    'name="VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIHNlY3VyZSBzdG9yYWdlCg_([^"]*)"',
  );

  @override
  Future<void> deleteAll() async {
    Future<void> deleteAll(AndroidOptions android) => _storage.deleteAll(
      mOptions: _plainMac,
      iOptions: _plainIos,
      aOptions: android,
    );
    try {
      await deleteAll(_plainAndroid);
    } on PlatformException {
      if (defaultTargetPlatform != TargetPlatform.android) rethrow;
      await deleteAll(_replaceKeyAndroid);
      await deleteAll(_plainAndroid);
    }
  }

  @override
  Future<void> writeGuarded(String name, String value) async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      // The plugin takes a new namespace for one with another algorithm and
      // refuses once. Allowing it to migrate instead would keep the entry's
      // key in memory, readable without biometrics until the process ends.
      try {
        await _storage.containsKey(key: name, aOptions: _guardedAndroid(name));
      } on PlatformException {
        // Expected; the algorithm is noted now.
      }
    }
    await _storage.write(
      key: name,
      value: value,
      mOptions: _guardedMac,
      iOptions: _guardedIos,
      aOptions: _guardedAndroid(name),
    );
  }

  @override
  Future<String?> readGuarded(String name) async {
    try {
      return await _storage.read(
        key: name,
        mOptions: _guardedMac,
        iOptions: _guardedIos,
        aOptions: _guardedAndroid(name),
      );
    } on PlatformException {
      return null; // Cancelled, failed, or the biometrics changed.
    }
  }

  @override
  Future<void> deleteGuarded(String name) => _storage.delete(
    key: name,
    mOptions: _guardedMac,
    iOptions: _guardedIos,
    aOptions: _discardAndroid(name),
  );
}
