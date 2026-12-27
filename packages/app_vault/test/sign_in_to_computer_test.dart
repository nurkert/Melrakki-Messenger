// SPDX-License-Identifier: AGPL-3.0-or-later
//
// CI runs it on Windows as well.
import 'dart:io';

import 'package:app_vault/app_vault.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a sign-in to the computer has one name', () async {
    final name = signInToComputer();
    expect(signInToComputer(), name);
    if (Platform.isMacOS) expect(name, isNull);
    if (!Platform.isWindows) return;
    expect(name, matches(r'^\d+-\d+$'));
    expect(name, isNot('0-0'));
    // Not that of one program: Windows lists the sign-ins under these numbers.
    final [high, low] = [for (final n in name!.split('-')) int.parse(n)];
    final listed = await Process.run('klist', ['sessions']);
    expect(
      '${listed.stdout}'.toLowerCase(),
      contains('$high:0x${low.toRadixString(16)}'),
    );
  });
}
