// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Brings a vault to a new version and kills itself at a given step. Started by
// copy_before_kill_test.dart as: forward_child.dart <directory> <step>
import 'dart:async';
import 'dart:io';

import 'package:app_core/stored.dart' show markOfCopy;
import 'package:app_vault/src/keys/slot.dart';
import 'package:app_vault/src/keys/slot_store.dart';
import 'package:app_vault/src/vault/copy_before.dart';
import 'package:app_vault/src/vault/newer_vault.dart';
import 'package:app_vault/src/vault/vault.dart';
import 'package:sodium/sodium_sumo.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'vault_child.dart' show confirmed, oldPassphrase, oldRecoveryKey;

/// Two families, as chats and mail are. Of the first one "chats" is not behind
/// itself, but it belongs to the others.
const families = [
  {'chats', 'trust', 'work'},
  {'mail', 'mail_1'},
];
const behind = {'trust', 'work', 'mail', 'mail_1'};

KnownSchema? _known(String name, int version) =>
    behind.contains(name) || name == 'chats'
    ? {schemaVersion: behind.contains(name) ? version : 1}
    : null;

/// The app of [version], which is 1 or 2.
Vault appOf(SodiumSumo sodium, Directory root, {int version = 2}) {
  final folder = Directory('${root.path}/vault');
  return Vault(
    sodium: sodium,
    directory: folder,
    slots: FileSlotStore(folder),
    cost: PassphraseCost.minimum,
    known: (name) => _known(name, version),
    marks: const {'trust', 'mail'},
    copied: (behind, all) => {
      for (final family in families)
        if (family.any(behind.contains)) ...family.intersection(all),
    },
  );
}

/// A vault of version 1, in which every file says [word].
Future<void> makeFormer(
  SodiumSumo sodium,
  Directory root, {
  String word = 'before',
}) async {
  final vault = appOf(sodium, root, version: 1);
  final session = await vault.create(
    recoveryKey: confirmed(oldRecoveryKey),
    passphrase: oldPassphrase,
  );
  for (final name in families.expand((names) => names)) {
    final db = await session.openDatabase(name);
    await db.transaction((t) async {
      await t.execute('CREATE TABLE said (word TEXT)');
      await t.insert('said', {'word': word});
      await t.execute('PRAGMA user_version = 1');
    });
  }
  await session.close();
  await vault.release();
}

/// As the steps of the app do it: a mark stays.
Future<void> setNumber(DatabaseExecutor db, int number) async {
  final [row] = await db.rawQuery(schemaVersion);
  final isMarked = (row.values.single! as int) >= markOfCopy;
  await db.execute('$schemaVersion = ${number + (isMarked ? markOfCopy : 0)}');
}

/// Every file says "after" then, also the one that is not behind: the app
/// writes into it while it takes the steps of the others.
Future<void> takeSteps(
  Set<String> behind,
  Future<Database> Function(String name) open, {
  void Function(String name)? before,
}) async {
  for (final name in [
    for (final family in families)
      if (family.any(behind.contains)) ...family,
  ]) {
    final db = await open(name);
    before?.call(name);
    await db.transaction((t) async {
      await t.update('said', {'word': 'after'});
      if (behind.contains(name)) await setNumber(t, 2);
      before?.call(name);
    });
    before?.call(name);
  }
}

Future<void> main(List<String> arguments) async {
  final [path, last] = arguments;
  var steps = int.parse(last);
  void step() {
    if (steps-- > 0) return;
    Process.killPid(pid, ProcessSignal.sigkill);
    sleep(const Duration(seconds: 10));
  }

  CopyBefore.onChange = step;
  final vault = appOf(await SodiumSumoInit.init(), Directory(path));
  final session = await vault.unlockWithPassphrase(oldPassphrase);
  await session.bringForward(
    (behind, open) => takeSteps(behind, open, before: (_) => step()),
    isAsked: true,
  );
  await session.close();
  exit(0);
}
