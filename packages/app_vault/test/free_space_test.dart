// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:io';

import 'package:app_vault/app_vault.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('says as much as the system does', () async {
    final folder = Directory.systemTemp.path;
    final free = freeSpaceAt(folder)!;
    final said = await Process.run('df', ['-kP', folder]);
    final kilobytes = int.parse(
      '${said.stdout}'.trim().split('\n').last.split(RegExp(r'\s+'))[3],
    );
    // Others write at the same time.
    expect(free / (kilobytes * 1024), closeTo(1, 0.2));
  }, skip: Platform.isWindows);

  test('knows nothing of a folder that is not there', () {
    expect(freeSpaceAt('/nowhere/at/all'), isNull);
  });
}
