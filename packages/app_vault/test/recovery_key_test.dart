// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';
import 'dart:typed_data';

import 'package:app_vault/src/keys/new_recovery_key.dart';
import 'package:app_vault/src/keys/recovery_key.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('has 13 groups of four characters without I, L, O and U', () {
    final text = RecoveryKeyText.encode(Uint8List(32)..fillRange(0, 32, 0xA7));
    expect(
      text,
      matches(RegExp(r'^([0-9A-HJKMNP-TV-Z]{4}-){12}[0-9A-HJKMNP-TV-Z]{4}$')),
    );
  });

  test('known values', () {
    expect(
      RecoveryKeyText.encode(Uint8List(32)),
      List.filled(13, '0000').join('-'),
    );
    expect(
      RecoveryKeyText.encode(Uint8List(32)..fillRange(0, 32, 0xFF)),
      '${List.filled(12, 'ZZZZ').join('-')}-ZZZG',
    );
  });

  test('every key comes back', () {
    final random = Random(1);
    for (var i = 0; i < 500; i++) {
      final key = Uint8List.fromList(
        List.generate(32, (_) => random.nextInt(256)),
      );
      expect(RecoveryKeyText.tryDecode(RecoveryKeyText.encode(key)), key);
    }
  });

  test('reading forgives case, spaces, dashes and look-alikes', () {
    final key = Uint8List.fromList(List.generate(32, (i) => i * 8 & 0xFF));
    final text = RecoveryKeyText.encode(key);
    final typed = text
        .toLowerCase()
        .replaceAll('-', ' – ')
        .replaceAll('0', 'o')
        .replaceAll('1', 'l');
    expect(typed, isNot(text));
    expect(RecoveryKeyText.tryDecode(' $typed\n'), key);
  });

  test(
    'some groups are a proof only if there are enough and all are right',
    () {
      final text = RecoveryKeyText.encode(
        Uint8List.fromList(List.generate(32, (i) => i * 8 & 0xFF)),
      );
      final groups = text.split('-');
      final key = NewRecoveryKey(text);
      Map<int, String> typed(List<int> places) => {
        for (final place in places) place: groups[place].toLowerCase(),
      };
      expect(key.confirmGroups(typed([3, 8, 12]))!.text, text);
      expect(
        key.confirmGroups(typed([for (var i = 0; i < 13; i++) i])),
        isNotNull,
      );
      expect(key.confirmGroups(const {}), isNull);
      expect(key.confirmGroups(typed([3, 8])), isNull);
      for (final wrong in [
        {3: groups[3], 8: groups[8], 12: ''},
        {3: groups[3], 8: groups[8], 12: groups[12].substring(1)},
        {3: groups[3], 8: groups[8], 11: groups[12]},
        {3: groups[3], 8: groups[8], 12: groups[12], 1: 'ZZZZ'},
        {3: groups[3], 8: groups[8], 13: groups[12]},
        {3: groups[3], 8: groups[8], -1: groups[12]},
      ]) {
        expect(key.confirmGroups(wrong), isNull, reason: '$wrong');
      }
    },
  );

  test('rejects what cannot be a key', () {
    final text = RecoveryKeyText.encode(Uint8List(32));
    expect(RecoveryKeyText.tryDecode(''), isNull);
    expect(RecoveryKeyText.tryDecode(text.substring(1)), isNull);
    expect(RecoveryKeyText.tryDecode('${text}0'), isNull);
    expect(RecoveryKeyText.tryDecode(text.replaceFirst('0', 'U')), isNull);
    expect(
      RecoveryKeyText.tryDecode('${text.substring(0, text.length - 1)}1'),
      isNull,
      reason: 'unused bits',
    );
    expect(() => RecoveryKeyText.encode(Uint8List(31)), throwsArgumentError);
  });
}
