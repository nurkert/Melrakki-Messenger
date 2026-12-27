// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Free of Flutter, so that a separate Dart process can use it.
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_vault/src/keys/open_keys.dart';
import 'package:app_vault/src/keys/slot.dart';
import 'package:app_vault/src/keys/slot_store.dart';
import 'package:app_vault/src/keys/system_key_store.dart';
import 'package:app_vault/src/vault/profile_store.dart';
import 'package:app_vault/src/vault/vault.dart';
import 'package:app_vault/src/vault/vault_session.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' show Database;

import 'file_key_store.dart';
import 'vault_child.dart';

/// The kinds of system, with files instead of their key store.
enum Kind {
  /// Apple with a signature, and Android.
  keyStore,

  /// A Mac build without a signature.
  files,

  /// Linux with a keyring: slots are files, the open key and the mark are not.
  keyring;

  KeyPlace get place => this == files ? KeyPlace.file : KeyPlace.system;
}

/// A keyring that can be missing.
class Keyring extends FileKeyStore {
  Keyring(super.directory);

  bool answers = true;

  /// False while it would first ask the person for its password.
  bool isReady = true;

  /// How often that would have happened.
  int asked = 0;

  void _ask() {
    if (!isReady) asked++;
    if (!answers) throw const FileSystemException('invented');
  }

  @override
  Future<Set<String>> names() async {
    _ask();
    return super.names();
  }

  @override
  Future<String?> read(String name) async {
    _ask();
    return super.read(name);
  }

  @override
  Future<void> write(String name, String value) async {
    _ask();
    return super.write(name, value);
  }

  @override
  Future<void> delete(String name) async {
    _ask();
    return super.delete(name);
  }
}

Vault vaultOf(
  SodiumSumo sodium,
  Directory root,
  Kind kind, {
  FileKeyStore? keyStore,
  DateTime Function()? now,
}) {
  final directory = Directory('${root.path}/vault');
  final keys = Directory('${root.path}/vault.keys');
  final system = keyStore ?? keyStoreIn(root);
  final files = FileSlotStore(directory);
  final inFiles = FileOpenKeys(sodium, keys);
  // As on Linux: a path is no name of a file, and entries are files here.
  final owner = kind == Kind.keyring
      ? directory.path.replaceAll(RegExp('[^A-Za-z0-9]'), '-')
      : '';
  final inSystem = SystemOpenKeys(sodium, system, owner: owner);
  final isKeyStore = kind == Kind.keyStore;
  return Vault(
    sodium: sodium,
    directory: directory,
    slots: isKeyStore
        ? SplitSlotStore(files: files, system: SystemSlotStore(system))
        : files,
    deviceKeys: isKeyStore ? SystemDeviceKeys(sodium, system) : null,
    openKeys: kind == Kind.files
        ? OpenKeys(file: inFiles)
        : OpenKeys(
            system: inSystem,
            file: inFiles,
            marks: system,
            note: File('${keys.path}/marked'),
            mayLackSystem: kind == Kind.keyring,
            owner: owner,
            isReady: system is Keyring ? () async => system.isReady : null,
          ),
    cost: PassphraseCost.minimum,
    now: now,
  );
}

/// Some files of accounts.
const databases = ['matrix', 'matrix_files', 'mail_1'];
const rows = 40;

Future<void> fillPersonal(Database main) async {
  await ProfileStore.write(main, const PersonalProfile());
  await main.execute('CREATE TABLE filled (kind TEXT NOT NULL)');
  await main.insert('filled', {'kind': 'invented'});
}

Future<void> fillOthers(VaultSession session) async {
  for (final name in databases) {
    final db = await session.openDatabase(name);
    await db.execute('CREATE TABLE notes (text TEXT)');
    for (var i = 0; i < rows; i++) {
      await db.insert('notes', {'text': '$marker $name $i ${'text ' * 30}'});
    }
  }
  await (await session.openDatabase('matrix'))
      .execute('PRAGMA user_version = 7');
}

/// Throws if anything is missing.
Future<void> requireWhole(VaultSession session) async {
  final main = await session.openDatabase(VaultSession.mainDatabase);
  if ((await main.query('filled')).single['kind'] != 'invented') {
    throw StateError('the main database is not whole');
  }
  for (final name in databases) {
    final db = await session.openDatabase(name);
    final texts = [
      for (final r in await db.query('notes')) r['text']! as String,
    ];
    for (var i = 0; i < rows; i++) {
      if (!texts[i].startsWith('$marker $name $i ')) {
        throw StateError('$name is not whole');
      }
    }
    if (texts.length != rows) throw StateError('$name has other rows');
    if ((await db.rawQuery('PRAGMA integrity_check')).single.values.single !=
        'ok') {
      throw StateError('$name is damaged');
    }
  }
}

Future<VaultSession> createOpen(Vault vault, Kind kind) async {
  final session = await vault.createWithoutProtection(
    shown: kind.place,
    fill: fillPersonal,
  );
  await fillOthers(session);
  return session;
}

Future<VaultSession> createProtected(Vault vault, Kind kind) async {
  final session = await vault.create(
    recoveryKey: confirmed(oldRecoveryKey),
    passphrase: oldPassphrase,
    deviceSlot: kind == Kind.keyStore,
    fill: fillPersonal,
  );
  await fillOthers(session);
  return session;
}

Future<VaultSession> protect(
  Vault vault,
  Kind kind, {
  String passphrase = newPassphrase,
  String? recovery,
  Future<void>? stop,
}) => vault.addProtection(
  recoveryKey: confirmed(recovery ?? newRecoveryKey),
  passphrase: passphrase,
  deviceSlot: kind == Kind.keyStore,
  stop: stop,
);
