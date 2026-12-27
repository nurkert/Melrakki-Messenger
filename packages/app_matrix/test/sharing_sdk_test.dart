// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:typed_data';

import 'package:app_core/app_core.dart';
import 'package:app_matrix/src/shared_key.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/encryption.dart';

import 'support/shared_devices.dart' show specialText;
import 'support/storage.dart';

const _text = specialText;

/// What the secret storage of the SDK does with our content.
void main() {
  setUpAll(loadLibrary);
  final key = Uint8List.fromList(List.generate(32, (i) => i));

  Future<String> through(String text) async =>
      SSSS.decryptAes(await SSSS.encryptAes(text, key, 'a'), key, 'a');

  test('the SDK breaks everything but ASCII', () async {
    // If this fails after an update of the SDK, the fault is repaired there.
    final broken = await through(_text);
    expect(broken, isNot(_text));
    expect(broken, latin1.decode(utf8.encode(_text)));
  });

  test('a state survives it, filled up to 4 KiB', () async {
    const state = SharedState(
      records: {
        '!ä:example.org': SharedRecord('!ä:example.org', Stamp(5, 'A'), {
          'text': _text,
        }),
      },
    );
    final packed = packShared(state);
    expect(utf8.encode(packed), hasLength(4096));
    for (final given in [
      await through(packed),
      packed, // from an SDK without the fault
    ]) {
      final opened = unpackShared(given);
      expect(opened.records.keys, ['!ä:example.org']);
      expect(opened.records.values.single.value, {'text': _text});
      expect(opened.unknown, isEmpty);
    }
    // The size tells nothing but the number of steps.
    for (final (length, size) in [(3900, 4096), (4100, 8192), (12000, 12288)]) {
      final longer = SharedState(
        records: {
          'a': SharedRecord('a', const Stamp(5, 'A'), {'text': 'x' * length}),
        },
      );
      expect(utf8.encode(packShared(longer)), hasLength(size));
    }
  });

  test('an entry opens only under its own type and unchanged', () async {
    final sealed = await SSSS.encryptAes('text', key, 'a');
    await expectLater(SSSS.decryptAes(sealed, key, 'b'), throwsException);
    final bytes = base64.decode(sealed.ciphertext)..first ^= 1;
    final changed = EncryptedContent(
      iv: sealed.iv,
      ciphertext: base64.encode(bytes),
      mac: sealed.mac,
    );
    await expectLater(SSSS.decryptAes(changed, key, 'a'), throwsException);
  });

  test('only our reader refuses an entry with a changed IV', () async {
    const state = SharedState(
      records: {
        '!a:example.org': SharedRecord('!a:example.org', Stamp(5, 'A'), {
          'text': _text,
        }),
      },
    );
    final text = packShared(state);
    final sealed = await SSSS.encryptAes(text, key, 'a');
    for (var bit = 0; bit < 128; bit++) {
      final iv = base64.decode(sealed.iv)..[bit ~/ 8] ^= 1 << bit % 8;
      // The check value of the SDK covers the ciphertext alone. If this fails
      // after an update, it covers the IV too.
      final opened = await SSSS.decryptAes(
        EncryptedContent(
          iv: base64.encode(iv),
          ciphertext: sealed.ciphertext,
          mac: sealed.mac,
        ),
        key,
        'a',
      );
      expect(opened, isNot(text), reason: 'bit $bit');
      expect(
        () => unpackShared(opened),
        throwsFormatException,
        reason: 'bit $bit',
      );
    }
  });

  test('a damaged note about the key counts as none', () {
    final note = SharingNote(
      key: SharedKey(
        id: 'id',
        bytes: key,
        check: (iv: 'iv', mac: 'mac'),
        entry: const {
          'encrypted': {
            'r': {'iv': 'a', 'ciphertext': 'b', 'mac': 'c'},
          },
        },
        isStored: false,
        replaces: '',
      ),
      identity: 'identity',
      former: const [(check: (iv: 'x', mac: 'y'), mark: 'mark')],
    );
    final read = SharingNote.fromJson(note.toJson());
    final SharedKey(check: key0, :mark) = note.key!;
    expect(read.toJson(), note.toJson());
    expect(read.key!.bytes, key);
    expect((read.key!.isStored, read.key!.replaces), (false, ''));
    expect(read.identity, 'identity');
    expect(read.isFormerEntry('mark'), isTrue);
    expect(read.replaced(null).former, contains((check: key0, mark: mark)));
    expect(read.turnedOff().former, read.former, reason: 'it can return');
    for (final odd in [null, '', '[]', '{"key":{"id":7}}', '{"former":3}']) {
      final none = SharingNote.fromJson(odd);
      expect(none.toJson(), const SharingNote().toJson(), reason: '$odd');
    }
  });
}
