// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Writes a file anew until somebody kills it, see rewritten_test.dart. Started
// as: killed_rewrite <file> <key>
import 'dart:convert';
import 'dart:io';

import 'package:app_core/stored.dart';
import 'package:app_vault/testing.dart';

Future<void> main(List<String> arguments) async {
  final [file, key] = arguments;
  final db = await EncryptedDatabase.open(
    file,
    await testKey(base64Decode(key)),
  );
  stdout.writeln('begins');
  await stdout.flush();
  await deleteForGood(db, () async {});
  stdout.writeln('done');
  await stdout.flush();
  exit(0);
}
