// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:typed_data';

import 'package:app_matrix/src/own_keys.dart';
import 'package:app_vault/src/keys/recovery_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption/ssss.dart';

void main() {
  final bytes = Uint8List.fromList([for (var i = 0; i < 32; i++) i * 7 % 251]);

  test('the keys of the account and of the app are recognised', () {
    final ofMatrix = SSSS.encodeRecoveryKey(bytes);
    final ofApp = RecoveryKeyText.encode(bytes);
    for (final key in [
      ofMatrix,
      ofMatrix.replaceAll(' ', ''),
      ' $ofMatrix\n',
      ofApp,
      ofApp.toLowerCase(),
      ofApp.replaceAll('-', ' '),
    ]) {
      expect(looksLikeOwnKey(key), isTrue, reason: key);
    }
    // One letter wrong is still nearly all of it.
    expect(looksLikeOwnKey(ofApp.replaceFirst(ofApp[0], 'Z')), isTrue);
  });

  test('what services give and ask for is not', () {
    for (final entry in [
      '123456',
      'ABCD-EFGH',
      'right horse battery staple',
      '17%3AabcdefGHIJ%3A12%3AAYeXample',
      '0123456789abcdef0123456789ABCDEF',
      'Essen gehen',
      'A' * 52,
    ]) {
      expect(looksLikeOwnKey(entry), isFalse, reason: entry);
    }
  });
}
