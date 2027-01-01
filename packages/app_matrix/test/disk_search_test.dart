// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'support/disk_search.dart';

/// What looks for things that were left on a disk must not miss any.
void main() {
  const word = 'Xylophonkäfer-0123456789';

  /// [text] as each [Spelling] has it, with every place in a group of base64.
  List<List<int>> written(String text) {
    String two(int value) => value.toRadixString(16).padLeft(2, '0');
    String four(int value) => value.toRadixString(16).padLeft(4, '0');
    final bytes = utf8.encode(text);
    final units = text.codeUnits;
    return [
      bytes,
      utf8.encode(text.toLowerCase()),
      utf8.encode(text.toUpperCase()),
      [
        for (final unit in units) ...[unit & 0xFF, unit >> 8],
      ],
      [
        for (final unit in units) ...[unit >> 8, unit & 0xFF],
      ],
      for (var before = 0; before < 3; before++)
        for (final codec in [base64, base64Url])
          ascii.encode(codec.encode([...List.filled(before, 7), ...bytes, 9])),
      for (final sign in ['%', '%25'])
        ascii.encode(bytes.map((byte) => '$sign${two(byte)}').join()),
      for (final sign in [r'\u', r'\\u'])
        ascii.encode(units.map((unit) => '$sign${four(unit)}').join()),
      ascii.encode(Uri.encodeComponent(text)),
      ascii.encode(bytes.map(two).join()),
      ascii.encode(bytes.map(two).join().toUpperCase()),
    ];
  }

  test('the sieve lets everything through that is there', () {
    final mark = Mark('word', word);
    final sieve = Sieve([mark]);
    final random = Random(20270101);
    for (final (i, needle) in written(word).indexed) {
      for (final size in [0, 1, 7, 300, 5000]) {
        for (final at in {0, size ~/ 2, size}) {
          final around = [
            // Also text, in which more looks like it than in chance.
            for (var n = 0; n < size; n++)
              random.nextBool()
                  ? random.nextInt(256)
                  : word.codeUnitAt(random.nextInt(8)),
          ];
          final bytes = Uint8List.fromList([
            ...around.take(at),
            ...needle,
            ...around.skip(at),
          ]);
          expect(Haystack(bytes).has(mark), isTrue, reason: 'way $i');
          expect(sieve.mayHave(bytes), isTrue, reason: 'way $i at $at');
        }
      }
    }
  });

  test('whatever it holds back, nothing is in it', () {
    final random = Random(7);
    // Short ones, so that chance makes them too.
    final marks = [Mark('a', 'xabab'), Mark('b', 'xbaÄb')];
    final sieve = Sieve(marks);
    var held = 0;
    for (var round = 0; round < 20000; round++) {
      final bytes = Uint8List.fromList([
        for (var n = 0; n < random.nextInt(60); n++)
          const [0x61, 0x62, 0x41, 0x42, 0xC3, 0x84, 0xA4, 0][random.nextInt(
            8,
          )],
      ]);
      if (sieve.mayHave(bytes)) continue;
      held++;
      final hay = Haystack(bytes);
      expect(marks.any(hay.has), isFalse, reason: '$bytes');
    }
    expect(held, greaterThan(1000));
  });

  test('a key that is no text is found as well', () {
    final random = Random(3);
    final key = [for (var i = 0; i < 32; i++) random.nextInt(256)];
    final sieve = Sieve([Mark.bytes('key', key)]);
    final noise = [for (var i = 0; i < 999; i++) random.nextInt(256)];
    for (final needle in [key, ascii.encode(base64.encode(key))]) {
      expect(
        sieve.mayHave(Uint8List.fromList([...noise, ...needle, ...noise])),
        isTrue,
      );
    }
    expect(sieve.mayHave(Uint8List.fromList(noise)), isFalse);
  });
}
