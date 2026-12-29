// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_bridges/app_bridges.dart';
import 'package:test/test.dart';

void main() {
  test('a number goes out with its country, however it was written', () {
    for (final typed in [
      '+4915550100100',
      '+49 1555 0100100',
      '0049 1555/0100-100',
      '+49 (0)1555 0100100',
      '\u202a+49\u00a01555\u20110100100\u202c',
    ]) {
      expect(numberToSend(typed), '+4915550100100', reason: typed);
    }
  });

  test('where a number begins with a zero of its own, it stays', () {
    expect(numberToSend('+39 06 5550 0100'), '+390655500100');
    expect(numberToSend('+225 05 5501 0010'), '+2250555010010');
  });

  test('a country is never guessed', () {
    for (final typed in [
      '',
      '01555 0100100',
      '15550100100',
      '+0155501001',
      '+49',
      '+49 1555 0100100 12345',
      '+49 1555 help',
      'anna@example.org',
      '+49\n1555x0100100',
      // The zero that is only dialled within the country.
      '+49 01555 0100100',
      '0044 020 7946 0100',
    ]) {
      expect(numberToSend(typed), isNull, reason: typed);
    }
  });
}
