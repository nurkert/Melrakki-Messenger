// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';

import 'package:app_mail/src/orders/order_pattern.dart';
import 'package:app_mail/src/orders/order_subjects.dart';
import 'package:test/test.dart';

void main() {
  test('a word for an order with a number behind it, in several languages', () {
    for (final (subject, word, number) in const [
      ('Your order 4711-22 has shipped', 'order', '4711-22'),
      ('Order #1001 confirmed', 'order', '1001'),
      ('Order#1001 confirmed', 'order', '1001'),
      ('We got your order (no. 815)', 'order', '815'),
      ('Re: Your order: A-90817!', 'order', 'A-90817'),
      ('Ihre Bestellung Nr. 12345 wurde versandt', 'bestellung', '12345'),
      ('Bestellnummer 77-1234', 'bestellnummer', '77-1234'),
      ('Auftragsbestätigung 2026-55012', 'auftragsbestätigung', '2026-55012'),
      ('Votre commande n° 5541 est partie', 'commande', '5541'),
      ('Pedido nº 9921: enviado', 'pedido', '9921'),
      ('Ordine numero 1234 spedito', 'ordine', '1234'),
      ('Je bestelling 88123 is onderweg', 'bestelling', '88123'),
      ('Zamówienie 55123 zostało wysłane', 'zamówienie', '55123'),
      ('Ваш заказ 120034 отправлен', 'заказ', '120034'),
      ('ご注文番号4711の発送', 'ご注文番号', '4711'),
    ]) {
      final found = orderInSubject(subject);
      expect(found, (word: word, number: number), reason: subject);
      expect(numberBehind(subject, [word]), number, reason: subject);
    }
  });

  test('nothing where there is no order, or no number', () {
    for (final subject in const [
      '', 'Hello', 'Invoice 4711', 'Ticket #4711', 'Order now and save 50%',
      'Order until 24.12.2026', 'Order before 18:00', 'Order for 29,99 only',
      'New in 2026: order today', 'Order 2026', 'Order 1.299 lanterns',
      'In order to go on, sign in', 'Ordering 47110 things',
      'Order from all of our many shops 47110', //
    ]) {
      expect(orderInSubject(subject), isNull, reason: subject);
    }
  });

  test('a word of a rule is a whole one, and can be several', () {
    expect(numberBehind('Sendung zu Kauf 4711', ['kauf']), '4711');
    expect(numberBehind('Verkauf 4711', ['kauf']), isNull);
    expect(numberBehind('Your parcel for basket 4711', ['for basket']), '4711');
    expect(numberBehind('Your parcel of basket 4711', ['for basket']), isNull);
    expect(numberBehind('4711', ['', ' ']), isNull);
  });

  test('a subject that was made to take time takes none', () {
    final watch = Stopwatch()..start();
    for (final subject in [
      'order ' * 200,
      'order-' * 170,
      'order${'#' * 990}',
      'order ${'1-' * 490}',
      '${'"(' * 480}order', 'order ${'1,' * 490}', //
    ]) {
      for (var i = 0; i < 100; i++) {
        orderInSubject(subject);
        numberBehind(subject, ['order', 'order order x']);
      }
    }
    expect(watch.elapsed, lessThan(const Duration(seconds: 10)));
  });

  test('a pattern needs a number to take out, and is checked', () {
    for (final bad in [
      '', '(', 'order', r'(a)\1', '(?=x)(y)', '(${'a' * 400})', //
      '((((((a{1000}){1000}){1000})))',
    ]) {
      expect(OrderPattern.of(bad), isNull, reason: bad);
    }
    final pattern = OrderPattern.of(r'(?i)ref\. ([a-z]\d+)')!;
    addTearDown(pattern.dispose);
    expect(pattern.numberIn('Your REF. K99 is packed'), 'K99');
    expect(pattern.numberIn('Your ref. 99'), isNull);
    final odd = OrderPattern.of('(.*)')!;
    addTearDown(odd.dispose);
    expect(odd.numberIn('<b>1</b>'), isNull);
  });

  test(
    'the classifier says by what, and never that something is spam',
    () async {
      const classifier = PatternClassifier();
      final bySubject = await classifier.classify(
        const MailToClassify(subject: 'Order 4711'),
      );
      expect(bySubject!.topic, MailTopic.order);
      expect((bySubject.reason as SubjectReason).word, 'order');
      expect(bySubject.orders.single.number, '4711');
      expect(bySubject.spam, isNull);
      final byData = await classifier.classify(
        const MailToClassify(subject: 'Order 4711', orders: [OrderFacts('12')]),
      );
      expect(byData!.reason, isA<DataReason>());
      expect(byData.orders.single.number, '12');
      expect(
        await classifier.classify(const MailToClassify(subject: 'Hello')),
        isNull,
      );
    },
  );
}
