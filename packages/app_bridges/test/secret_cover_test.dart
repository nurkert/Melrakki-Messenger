// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:app_bridges/src/secret_cover.dart';
import 'package:test/test.dart';

import 'scene.dart';

void main() {
  test('only the name of an account may repeat what it is called by', () {
    final cover = SecretCover()
      ..remember(const Secret('+15550100'), isName: true)
      ..remember(const Secret('right horse'));
    expect(cover.clean('+1 555 0100'), '+•••');
    expect(cover.cleanName('+1 555 0100'), '+1 555 0100');
    expect(cover.cleanName('right horse'), '•••');
    expect(cover.isIn('to +15550100'), isTrue);
  });

  test('a password stays one, whatever else it was entered for', () {
    for (final isFirst in [true, false]) {
      final cover = SecretCover()
        ..remember(const Secret('1555010077'), isName: isFirst)
        ..remember(const Secret('1555010077'), isName: !isFirst);
      expect(cover.cleanName('1555010077'), '•••');
    }
  });

  scene('through the chat an account is called by its number too', (s) {
    s
      ..start('phone')
      ..answer('+15550100')
      ..answer('12345')
      ..answer('right horse')
      ..pass(const Duration(seconds: 30));
    expect((s.step as SignInDone).login.name.value, contains('15550100'));
  });
}
