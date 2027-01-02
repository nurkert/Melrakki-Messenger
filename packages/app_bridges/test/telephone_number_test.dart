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
    String? at(String number, String? country) =>
        numberToCompare(number, country: country);
    expect(at('01555 0100 200', '49'), '+4915550100200');
    expect(at('+49 1555 0100200', '49'), '+4915550100200');
    expect(at('0049 1555 0100200', '1'), '+4915550100200');
    expect(at('(212) 555-0100', '1'), '+12125550100');
    expect(at('1 212 555 0100', '1'), '+12125550100');
  });

  test('a number that could be several ones is none', () {
    for (final (number, country) in [
      ('01555 0100200', null),
      ('01555 0100200', ''),
      // Without the code of the town, or a short one of a service.
      ('5550100', '49'),
      ('5550100', '1'),
      ('110', '49'),
      ('0110', '49'),
      // There the zero belongs to the number, or there is none.
      ('06 5550 0100', '39'),
      ('01555 0100200', '34'),
      ('*100#', '49'),
      ('01555 0100200 ext. 5', '49'),
    ]) {
      expect(
        numberToCompare(number, country: country),
        isNull,
        reason: '$number in $country',
      );
    }
  });

  test('the country is that of the user, or clearly the usual one', () {
    final german = [for (var i = 0; i < 4; i++) '+49 1555 010020$i'];
    const british = '+44 7700 900123';
    const american = '+1 212 555 0100';
    expect(countryAmong(german), '49');
    expect(countryAmong([...german, british, american]), '49');
    expect(countryAmong([...german, british], own: ['+447700900124']), '44');
    // Too few, too mixed, or only numbers without any country.
    expect(countryAmong(german.take(2)), isNull);
    expect(
      countryAmong([
        ...german,
        british,
        british.replaceAll('3', '4'),
        american,
      ]),
      isNull,
    );
    expect(
      countryAmong(['01555 0100200', '01555 0100201', '0171 3920012']),
      isNull,
    );
    expect(countryAmong(const []), isNull);
    // The same number in many entries is one.
    expect(countryAmong(List.filled(9, german.first)), isNull);
    // Two accounts in two countries say nothing.
    expect(
      countryAmong(const [], own: ['+447700900124', '+4915550100200']),
      isNull,
    );
  });

  test('the code of a country', () {
    expect(countryOf('+4915550100200'), '49');
    expect(countryOf('+12125550100'), '1');
    expect(countryOf('+358401234567'), '358');
    expect(countryOf('015550100200'), isNull);
  });
}
