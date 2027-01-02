// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

/// No price is better than a wrong one.
void main() {
  String? read(Object? said, [Object? currency]) =>
      OrderPrice.parse(said, currency)?.toString();

  test('prices as people and shops write them', () {
    for (final (said, currency, wanted) in <(Object, Object?, String)>[
      ('12,50 €', null, '12.50 EUR'),
      ('€12.5', null, '12.50 EUR'),
      ('1.299,00 €', null, '1299.00 EUR'),
      ('£1,299.00', null, '1299.00 GBP'),
      ('1 299,00 zł', null, '1299.00 PLN'),
      ("1'299 CHF", null, '1299 CHF'),
      ('007 eur', null, '7 EUR'),
      (1299, 'EUR', '1299 EUR'),
      (12.5, ' usd ', '12.50 USD'),
      (r'$12.50', 'USD', '12.50 USD'),
    ]) {
      expect(read(said, currency), wanted, reason: '$said $currency');
    }
  });

  test('none where it could be read in two ways', () {
    for (final (said, currency) in <(Object?, Object?)>[
      ('12.50', null),
      (r'$12.50', null),
      ('12 €', 'USD'),
      ('1,2,3 €', null),
      ('-5 €', null),
      ('12 € 13', null),
      ('a lot', 'EUR'),
      ('1' * 41, 'EUR'),
      (double.nan, 'EUR'),
      (double.infinity, 'EUR'),
      (null, 'EUR'),
      (12, 7),
    ]) {
      expect(read(said, currency), isNull, reason: '$said $currency');
    }
  });

  test('two are the same with the same amount and currency', () {
    const price = OrderPrice('12.50', 'EUR');
    expect(OrderPrice.parse('12,50 €'), price);
    expect(OrderPrice.parse('12,50 €').hashCode, price.hashCode);
    expect(price, isNot(const OrderPrice('12.50', 'USD')));
    expect(price, isNot(const OrderPrice('12.5', 'EUR')));
  });
}
