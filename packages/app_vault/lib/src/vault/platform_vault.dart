// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:sodium/sodium_sumo.dart';

import '../keys/keychain_access.dart';
import '../keys/keyring_state.dart';
import '../keys/open_keys.dart';
import '../keys/plugin_key_store.dart';
import '../keys/slot_store.dart';
import '../keys/system_key_store.dart';
import '../keys/windows_seal.dart';
import 'newer_vault.dart';
import 'vault.dart';

/// The vault in [directory] with the slots this system offers: on Apple and
/// Android a device slot, and the passphrase slot in the system's key store.
/// On Linux, on Windows and in a Mac build without access to the Keychain the
/// passphrase slot is a file and there is no device slot.
///
/// Without protection the key lies in the Keychain, in the Android Keystore,
/// in the keyring of Linux if there is one, or is sealed by Windows. Otherwise
/// it lies in a file.
Future<Vault> platformVault(
  Directory directory,
  BiometricPromptText prompt, {
  required KnownSchema? Function(String name) known,
  required CopiedBefore copied,
  required Set<String> marks,
  @visibleForTesting bool? hasKeyStore,
}) async {
  final sodium = await SodiumSumoInit.init();
  final files = FileSlotStore(directory);
  final keys = Directory('${directory.path}.keys');
  hasKeyStore ??= Platform.isAndroid || mayUseKeychain();
  final system = PluginKeyStore(
    prompt,
    androidEntries: _androidEntries(directory),
  );
  // Every app of the user reaches the keyring, so also a second one of ours
  // with a vault of its own. Elsewhere each has its own key store.
  final owner = Platform.isLinux ? directory.absolute.path : '';
  final systemKeys = SystemOpenKeys(sodium, system, owner: owner);
  final keyFiles = FileOpenKeys(sodium, keys);
  final note = File('${keys.path}/marked');
  if (!hasKeyStore) {
    return Vault(
      sodium: sodium,
      known: known,
      copied: copied,
      marks: marks,
      directory: directory,
      slots: files,
      openKeys: Platform.isWindows
          ? OpenKeys(
              system: FileOpenKeys(sodium, keys, seal: const WindowsSeal()),
            )
          : Platform.isLinux
          ? OpenKeys(
              system: systemKeys,
              file: keyFiles,
              marks: system,
              note: note,
              mayLackSystem: true,
              owner: owner,
              isReady: isKeyringOpen,
            )
          : OpenKeys(file: keyFiles),
    );
  }
  return Vault(
    sodium: sodium,
    known: known,
    copied: copied,
    marks: marks,
    directory: directory,
    slots: SplitSlotStore(files: files, system: SystemSlotStore(system)),
    deviceKeys: SystemDeviceKeys(sodium, system),
    openKeys: Platform.isMacOS
        // A build without access to the Keychain may have made the vault.
        ? OpenKeys(
            system: systemKeys,
            file: keyFiles,
            marks: system,
            note: note,
          )
        : OpenKeys(system: systemKeys, marks: system, note: note),
  );
}

/// The plugin writes its entries into the folder of the app, beside `files`,
/// in which the vault lies.
Directory? _androidEntries(Directory vault) {
  if (!Platform.isAndroid) return null;
  for (var folder = vault.absolute; ; folder = folder.parent) {
    if (folder.path == folder.parent.path) return null;
    final entries = Directory('${folder.parent.path}/shared_prefs');
    if (folder.uri.pathSegments.where((s) => s.isNotEmpty).last == 'files') {
      return entries;
    }
  }
}
