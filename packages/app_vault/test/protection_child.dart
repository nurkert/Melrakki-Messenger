// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Changes the protection of a vault. protection_kill_test.dart starts it with
// kill_at_write.c, as: protection_child <directory> <kind> <task>
// and the passphrase to set or to give
import 'dart:io';

import 'package:sodium/sodium_sumo.dart';

import 'protection_support.dart';
import 'vault_child.dart' show newPassphrase, oldPassphrase;

Future<void> main(List<String> arguments) async {
  final [path, kindName, task, ...rest] = arguments;
  final kind = Kind.values.byName(kindName);
  final vault = vaultOf(await SodiumSumoInit.init(), Directory(path), kind);
  // From here on kill_at_write.c counts.
  void count() => File('$path/count-from-here').createSync();
  switch (task) {
    case 'make-open':
      await (await createOpen(vault, kind)).close();
    case 'make-protected':
      await (await createProtected(vault, kind)).close();
    case 'create':
      count();
      await vault.createWithoutProtection(
        shown: kind.place,
        fill: fillPersonal,
      );
    case 'add':
      await vault.openWithoutProtection();
      count();
      await protect(vault, kind, passphrase: rest.firstOrNull ?? newPassphrase);
    case 'remove':
      final passphrase = rest.firstOrNull ?? oldPassphrase;
      await vault.unlockWithPassphrase(passphrase);
      count();
      await vault.removeProtection(shown: kind.place, passphrase: passphrase);
    case 'settle':
      count();
      await vault.isCreated();
    case 'erase':
      count();
      await vault.erase();
  }
  // As if the power button ended it: nothing is closed.
  exit(0);
}
