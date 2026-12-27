// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sodium/sodium_sumo.dart';

import '../vault/backup_exclusion.dart';
import '../vault/file_system.dart';
import 'device_key_holder.dart';
import 'system_key_store.dart';

/// Where the key of a vault without protection lies. The first one is better.
enum KeyPlace {
  /// In the key store of the system. A copy of the files does not open the
  /// vault. The unlocked device does, and on a computer every program of the
  /// user can ask for the key.
  system,

  /// In a file that only this user may read, because there is no key store. It
  /// protects little: whoever has the files has the messages.
  file,
}

/// The key store of the system does not answer, so it cannot be said what it
/// holds. Nothing was changed.
final class KeyStoreUnavailable implements Exception {
  const KeyStoreUnavailable();

  @override
  String toString() => 'KeyStoreUnavailable';
}

/// The places for the key of a vault without protection, and the mark that a
/// vault is protected.
///
/// The mark lies in the key store. It keeps somebody who can write files, but
/// cannot use the key store, from putting an open vault of his own, with its
/// key in a file, where a protected one was.
final class OpenKeys {
  const OpenKeys({
    this.system,
    this.file,
    this.marks,
    this.note,
    this.mayLackSystem = false,
    this.owner = '',
    this.isReady,
  }) : assert(system != null || file != null),
       assert((marks == null) == (note == null), 'both or none');

  static const _mark = 'protected';
  static const _probe = 'probe';

  /// Null where a program never has a key store.
  final DeviceKeyHolder? system;

  /// Null where the system always has a key store, so that a key in a file can
  /// only be a forgery.
  final DeviceKeyHolder? file;

  /// The key store that holds the mark. Null where there is none.
  final SystemKeyStore? marks;

  /// Exists from before the mark is set until after it is gone. While the key
  /// store does not answer it says that there may be a mark, with which a key
  /// in a file would never be accepted again.
  final File? note;

  /// Whether the key store can be missing or closed, as on Linux.
  final bool mayLackSystem;

  /// The path of the vault where several vaults can share one key store, as on
  /// Linux: one from a package and one from a Flatpak. Otherwise empty.
  final String owner;

  /// Whether the key store answers without asking the person for a password.
  /// Null if it never asks.
  final Future<bool> Function()? isReady;

  String get _markName => owner.isEmpty ? _mark : '$_mark@$owner';

  DeviceKeyHolder? holder(KeyPlace? place) => switch (place) {
    KeyPlace.system => system,
    KeyPlace.file => file,
    null => null,
  };

  /// Where a new key goes. Asks the key store, which may ask the person for the
  /// password of the keyring.
  Future<KeyPlace> newPlace() async {
    if (system == null) return KeyPlace.file;
    if (!mayLackSystem || await _works()) return KeyPlace.system;
    if (note?.existsSync() ?? false) throw const KeyStoreUnavailable();
    return KeyPlace.file;
  }

  Future<bool> _works() async {
    final store = marks;
    if (store == null) return false;
    try {
      await store.write(_probe, _probe);
      final kept = await store.read(_probe) == _probe;
      await store.delete(_probe);
      return kept;
    } on Exception {
      return false;
    }
  }

  /// Whether the key store says that the vault here is protected. Null if it
  /// does not answer.
  Future<bool?> saysProtected() async {
    final store = marks;
    if (store == null) return false;
    try {
      return (await store.names()).any(
        (name) =>
            name == _markName ||
            // From before there was a mark.
            name.startsWith('passphrase.') ||
            name.startsWith('device.'),
      );
    } on Exception {
      return null;
    }
  }

  /// Never asks the person for anything: a vault with a passphrase does not
  /// need the key store. What fails is tried again with the next opening.
  Future<void> mark() async {
    final store = marks;
    if (store == null) return;
    try {
      if (!await _answersAtOnce()) return;
      if (note case final note? when !note.existsSync()) {
        createPrivateFolder(note.parent);
        await note.writeAsString('', flush: true);
        flushFolder(note.parent);
      }
      if ((await store.names()).contains(_markName)) return;
      await store.write(_markName, _mark);
    } on Exception {
      return;
    }
  }

  /// Completes when what the key store was told outlasts the end of the process.
  Future<void> settle() async => marks?.settle();

  Future<void> unmark() async {
    if (note case final note? when note.existsSync()) {
      await marks?.delete(_markName);
      await note.delete();
    }
  }

  Future<bool> _answersAtOnce() async => await isReady?.call() ?? true;

  /// Deletes every key and the mark. A keyring that may be missing cannot stop
  /// this: its entries open nothing without the files, and the next vault
  /// tries again. It is asked for its password only if it [holds] something.
  Future<void> clear({required bool holds}) async {
    await file?.keepOnly(null);
    if (!holds && !(note?.existsSync() ?? false) && !await _answersAtOnce()) {
      return;
    }
    try {
      await system?.keepOnly(null);
      await unmark();
    } on Exception {
      if (!mayLackSystem) rethrow;
    }
  }
}

/// Keeps keys in the key store of the system, which releases them without a
/// question as long as the device is unlocked.
final class SystemOpenKeys implements DeviceKeyHolder {
  const SystemOpenKeys(this._sodium, this._store, {this.owner = ''});

  static const _prefix = 'open.';

  final SodiumSumo _sodium;
  final SystemKeyStore _store;

  /// See [OpenKeys.owner]. Only entries with it are deleted here, because
  /// another vault may have no other copy of its key.
  final String owner;

  String get _end => owner.isEmpty ? '' : '@$owner';

  @override
  Future<void> store(String id, SecureKey key) async {
    await _store.write('$_prefix$id$_end', keyToText(key));
    // It opens the vault alone, so it must not be lost with this process.
    await _store.settle();
  }

  @override
  Future<SecureKey?> release(String id) async {
    try {
      final own = '$_prefix$id$_end';
      final text = await _store.read(own) ?? await _adopt(id, own);
      return text == null ? null : keyFromText(_sodium, text);
    } on Exception {
      return null; // Locked, or it does not answer.
    }
  }

  /// The folder of the vault has moved, for example with the user's name.
  Future<String?> _adopt(String id, String own) async {
    if (owner.isEmpty) return null;
    for (final name in await _store.names()) {
      if (!name.startsWith('$_prefix$id@')) continue;
      final text = await _store.read(name);
      if (text == null) continue;
      await _store.write(own, text);
      await _store.delete(name);
      return text;
    }
    return null;
  }

  @override
  Future<void> keepOnly(String? id) async {
    for (final name in await _store.names()) {
      if (name.startsWith(_prefix) &&
          name.endsWith(_end) &&
          name != '$_prefix$id$_end') {
        await _store.delete(name);
      }
    }
  }
}

/// How the content of a key file is changed before it is written.
abstract interface class KeySeal {
  Uint8List seal(Uint8List key);

  /// Null if it does not open here.
  Uint8List? open(Uint8List sealed);
}

/// Keeps keys in files that only this user may read, in a folder of their own
/// beside the vault: a copy of the vault alone does not have them.
///
/// Without a [seal] that is all their protection. On Windows the system seals
/// them for this user.
final class FileOpenKeys implements DeviceKeyHolder {
  const FileOpenKeys(this._sodium, this.directory, {this._seal});

  static const _prefix = 'open.';

  final SodiumSumo _sodium;
  final Directory directory;
  final KeySeal? _seal;

  File _file(String id) => File(p.join(directory.path, '$_prefix$id'));

  @override
  Future<void> store(String id, SecureKey key) async {
    createPrivateFolder(directory);
    excludeFromBackup(directory);
    final bytes = key.extractBytes();
    try {
      final content = _seal?.seal(bytes) ?? bytes;
      final temporary = File('${_file(id).path}.new');
      createPrivateFile(temporary);
      await temporary.writeAsBytes(content, flush: true);
      await temporary.rename(_file(id).path);
      flushFolder(directory);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  @override
  Future<SecureKey?> release(String id) async {
    final Uint8List content;
    try {
      content = await _file(id).readAsBytes();
    } on FileSystemException {
      return null;
    }
    final seal = _seal;
    final bytes = seal == null ? content : seal.open(content);
    if (bytes == null) return null;
    final key = _sodium.secureCopy(bytes);
    bytes.fillRange(0, bytes.length, 0);
    return key;
  }

  @override
  Future<void> keepOnly(String? id) async {
    if (!await directory.exists()) return;
    await for (final entry in directory.list()) {
      final name = p.basename(entry.path);
      if (name.startsWith(_prefix) && name != '$_prefix$id') {
        await entry.delete();
      }
    }
  }
}
