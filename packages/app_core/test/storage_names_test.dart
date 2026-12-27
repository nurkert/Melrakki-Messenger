// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  test('the app has the permanent names', () {
    expect(StorageNames.areForCheck, isFalse);
    expect(StorageNames.directory, PermanentIds.dataDirectory);
    expect(StorageNames.keyStore, PermanentIds.keychainGroup);
  });

  test('a program that checks a device has others', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      '-DCHECKS_DEVICE=true',
      'test/support/print_names.dart',
    ]);
    final names = '${result.stdout}'.trim().split('\n');
    expect(names, hasLength(2), reason: '${result.stderr}');
    expect(names, isNot(contains(PermanentIds.dataDirectory)));
    expect(names, isNot(contains(PermanentIds.keychainGroup)));
  });
}
