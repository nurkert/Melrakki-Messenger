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

  test('to compare it, a number within a country gets that one', () {
    String? at(String number, String? region) =>
        numberToCompare(number, region: region);
    expect(at('01555 0100 200', 'DE'), '+4915550100200');
    expect(at('+49 1555 0100200', 'DE'), '+4915550100200');
    expect(at('0049 1555 0100200', 'US'), '+4915550100200');
    expect(at('(212) 555-0100', 'US'), '+12125550100');
    expect(at('1 212 555 0100', 'CA'), '+12125550100');
  });

  test('a number that could be several ones is none', () {
    for (final (number, region) in [
      ('01555 0100200', null),
      ('01555 0100200', ''),
      // Without the code of the town, or a short one of a service.
      ('5550100', 'DE'),
      ('5550100', 'US'),
      ('110', 'DE'),
      ('0110', 'DE'),
      // There the zero belongs to the number, or there is none.
      ('06 5550 0100', 'IT'),
      ('01555 0100200', 'XX'),
      ('*100#', 'DE'),
      ('01555 0100200 ext. 5', 'DE'),
    ]) {
      expect(
        numberToCompare(number, region: region),
        isNull,
        reason: '$number in $region',
      );
    }
  });
}
