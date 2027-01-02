// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app/src/address_book/system_contacts.dart';
import 'package:flutter_test/flutter_test.dart';

/// Files with contacts that somebody else has made. Every entry is invented.
void main() {
  String card(Iterable<String> lines, {String name = 'Lena'}) =>
      'BEGIN:VCARD\r\nVERSION:3.0\r\nFN:$name\r\n'
      '${lines.join('\r\n')}\r\nEND:VCARD\r\n';

  test('one that was made to take time is given up', () async {
    final file = utf8.encode(card(['TEL${';TYPE=a' * 300000}:1']));
    // It would take many times as long on every computer.
    final found = await SystemContacts.inFile(
      file,
      limit: const Duration(seconds: 1),
    );
    expect(found, isNull);
  });

  test('an entry has no more than a person can have', () async {
    final found = await SystemContacts.inFile(
      utf8.encode(
        card([
              for (var i = 0; i < 3000; i++) ...[
                'TEL:+49155${1000000 + i}',
                'EMAIL:p$i@example.org',
              ],
              'TEL:${'1' * 5000}',
            ], name: 'L' * 5000) +
            card(['TEL:${'1' * 5000}', 'TEL:+4915550100200'], name: 'Ben'),
      ),
    );
    final [lena, ben] = found!;
    expect(lena.numbers.length, lessThanOrEqualTo(100));
    expect(lena.addresses.length, lessThanOrEqualTo(100));
    expect(lena.numbers.first, '+491551000000');
    expect(ben.numbers, ['+4915550100200']);
    expect(
      utf8.encode(jsonEncode([lena.id, lena.name])).length,
      lessThan(9000),
    );
  });

  test('an ordinary one is read whole', () async {
    final found = await SystemContacts.inFile(
      utf8.encode(
        [
          for (var i = 0; i < 2000; i++)
            card(['TEL:+49155${1000000 + i}'], name: 'Nr $i'),
        ].join(),
      ),
    );
    expect(found, hasLength(2000));
    expect(found!.last.name, 'Nr 1999');
  });
}
