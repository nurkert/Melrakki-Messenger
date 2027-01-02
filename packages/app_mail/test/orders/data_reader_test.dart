// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/orders/data_reader.dart';
import 'package:app_mail/src/orders/order_cards.dart';
import 'package:test/test.dart';

import '../corpus/corpus.dart' show mime;
import 'shops.dart';

String said(List<OrderFacts> all) => [
  for (final one in combined(all))
    '${one.number}/${one.status?.name}/${one.price}/${one.items.join('+')}'
        '${one.moreItems > 0 ? '+${one.moreItems}' : ''}',
].join('; ');

String inData(Object? data) => said(ordersInHtml(page('', head: jsonLd(data))));

void main() {
  test('an order in JSON-LD', () {
    final [facts] = ordersInHtml(
      page(
        'Danke!',
        head: jsonLd(
          order(
            'A-1001',
            status: 'http://schema.org/OrderProcessing',
            price: '1.299,00 €',
            offers: [
              offer(
                'Laterne',
                count: 2,
                image: 'https://img.example.net/1.jpg',
              ),
              offer('Kerze'),
            ],
          ),
        ),
      ),
    );
    expect(facts.number, 'A-1001');
    expect(facts.status, OrderStatus.processing);
    expect(facts.price, const OrderPrice('1299.00', 'EUR'));
    expect(facts.items, [
      OrderItem(
        'Laterne',
        count: 2,
        picture: Uri.parse('https://img.example.net/1.jpg'),
      ),
      const OrderItem('Kerze'),
    ]);
  });

  test('a parcel and a bill belong to their order', () {
    expect(
      inData({
        '@context': 'https://schema.org',
        '@graph': [
          {
            '@type': ['ParcelDelivery'],
            'itemShipped': {'@type': 'Product', 'name': 'Lantern'},
            'partOfOrder': {
              '@type': 'Order',
              'orderNumber': 4711,
              'orderStatus': 'OrderInTransit',
            },
          },
          {
            '@type': 'Invoice',
            'totalPaymentDue': {
              '@type': 'PriceSpecification',
              'price': 20,
              'priceCurrency': 'GBP',
            },
            'referencesOrder': [
              {'@type': 'Order', 'orderNumber': '4712'},
            ],
          },
        ],
      }),
      '4711/inTransit/null/1 x Lantern; 4712/null/20 GBP/',
    );
  });

  test('microdata says the same as JSON-LD', () {
    const html = '''
<div itemscope itemtype="http://schema.org/Order">
 <div itemprop="merchant" itemscope itemtype="http://schema.org/Organization"><b itemprop="name">Shop</b></div>
 <link itemprop="orderStatus" href="http://schema.org/OrderDelivered">
 No. <span itemprop="orderNumber">B 77</span>
 <meta itemprop="priceCurrency" content="CHF"><span itemprop="price">12.50</span>
 <div itemprop="acceptedOffer" itemscope itemtype="http://schema.org/Offer">
  <div itemprop="itemOffered" itemscope itemtype="http://schema.org/Product">
   <span itemprop="name">Tea   pot</span><img itemprop="image" src="http://img.example.net/p.png"></div>
  <div itemprop="eligibleQuantity" itemscope itemtype="http://schema.org/QuantitativeValue"><meta itemprop="value" content="3"></div>
 </div></div>''';
    final facts = ordersInHtml(page(html));
    expect(said(facts), 'B 77/delivered/12.50 CHF/3 x Tea pot');
    expect(
      facts.single.items.single.picture,
      Uri.parse('https://img.example.net/p.png'),
    );
  });

  group('microdata that somebody else has written into the mail:', () {
    String item(String number, {String status = 'OrderProblem'}) =>
        '<div itemscope itemtype="http://schema.org/Order">'
        '<meta itemprop="orderNumber" content="$number">'
        '<link itemprop="orderStatus" href="http://schema.org/$status"></div>';
    final own = jsonLd(order('1', status: 'OrderProcessing', price: 5));
    test('does not count beside JSON-LD, whatever order it names', () {
      for (final number in ['1', '2']) {
        expect(
          said(ordersInHtml(page('<p>${item(number)}</p>', head: own))),
          '1/processing/5 EUR/',
        );
      }
    });
    test('does not count beside JSON-LD in another part of the mail', () {
      final script = ordersInHtml(page('', head: own));
      final marks = ordersInHtml(page(item('2')));
      expect(script.single.voice, OrderVoice.script);
      expect(marks.single.voice, OrderVoice.marks);
      expect(said([...marks, ...script]), '1/processing/5 EUR/');
    });
    test('does not count beside JSON-LD that nobody can read', () {
      final broken = jsonLd('{"@context":"schema.org","@type":"Order",');
      expect(ordersInHtml(page(item('1'), head: broken)), isEmpty);
    });
    test('does not count in what is quoted', () {
      for (final (before, after) in [
        ('<blockquote>', '</blockquote>'),
        ('<blockquote type="cite"><div><p>', '</p></div></blockquote>'),
        ('<div class="x gmail_quote">', '</div>'),
        ('<div id="divRplyFwdMsg">From</div><div>', '</div>'),
        ('<q>', '</q>'),
      ]) {
        final html = page('${item('7')}$before${item('1')}$own$after');
        expect(said(ordersInHtml(html)), '7/problem/null/', reason: before);
      }
    });
    test('cannot change an item around it', () {
      for (final (before, after, expected) in [
        ('<blockquote>', '</blockquote>', '1/delivered/null/'),
        // Said twice, and nobody knows which is right.
        ('<p>', '</p>', '1/null/null/'),
      ]) {
        final html = page(
          '<div itemscope itemtype="http://schema.org/Order">'
          '<meta itemprop="orderNumber" content="1">'
          '<link itemprop="orderStatus" href="http://schema.org/OrderDelivered">'
          '$before<link itemprop="orderStatus" '
          'href="http://schema.org/OrderProblem">$after</div>',
        );
        expect(said(ordersInHtml(html)), expected);
      }
    });
    test('two items that say different things of one order say nothing', () {
      expect(
        said(
          ordersInHtml(
            page('${item('1')}${item('1', status: 'OrderDelivered')}'),
          ),
        ),
        '1/null/null/',
      );
    });
  });

  test('several orders in one mail stay apart, and not more than ten', () {
    expect(
      inData([
        order('1', price: 5),
        order('2', price: 6),
        order('1', price: 7, status: 'OrderCancelled'),
      ]),
      '1/cancelled/null/; 2/null/6 EUR/',
    );
    final many = ordersInHtml(
      page('', head: jsonLd([for (var i = 1; i < 90; i++) order('$i')])),
    );
    expect(combined(many), hasLength(10));
  });

  group('wrong in some way:', () {
    for (final (name, data, expected) in <(String, Object?, String)>[
      ('two numbers for one order', order([1, 2]), ''),
      ('the same number twice', order([1, 1]), '1/null/null/'),
      ('a number that is a map', order({'a': 1}), ''),
      ('no number', order(null), ''),
      ('a placeholder', order('{{order.number}}'), ''),
      ('a word', order('null'), ''),
      ('a zero', order('0000'), ''),
      ('letters that only look alike', order('А1001'), ''),
      ('letters that nobody sees', order('10\u200B01'), ''),
      ('a number without end', order('9' * 5000), ''),
      (
        'a huge number',
        '{"@context":"schema.org","@type":"Order","orderNumber":1e400}',
        '',
      ),
      ('a price in words', order('1', price: 'free'), '1/null/null/'),
      ('a price that can be two', order('1', price: '1.299'), '1/null/null/'),
      ('a negative price', order('1', price: -5), '1/null/null/'),
      ('a price as a map', order('1', price: {'x': 'y'}), '1/null/null/'),
      (
        'two currencies',
        order('1', price: '5 €', currency: 'USD'),
        '1/null/null/',
      ),
      ('no currency', order('1', price: 5, currency: null), '1/null/null/'),
      ('a status of our own', order('1', status: 'Paid'), '1/null/null/'),
      ('a status as a map', order('1', status: {'x': 1}), '1/null/null/'),
      ('offers as a text', order('1', offers: 'Lantern'), '1/null/null/'),
      (
        'a name as a map',
        order(
          '1',
          offers: [
            offer({'a': 1}),
          ],
        ),
        '1/null/null/',
      ),
      (
        'an absurd count',
        order('1', offers: [offer('X', count: 1e300)]),
        '1/null/null/1 x X',
      ),
      (
        'a negative count',
        order('1', offers: [offer('X', count: -2)]),
        '1/null/null/1 x X',
      ),
      ('another type', {...order('1'), '@type': 'EmailMessage'}, ''),
      ('a type as a number', {...order('1'), '@type': 7}, ''),
      ('broken JSON', '{"@context":"schema.org","@type":"Order",', ''),
      ('a text only', '"schema.org"', ''),
    ]) {
      test(name, () => expect(inData(data), expected));
    }
  });

  test('a picture is only taken from an address that may be asked', () {
    Uri? of(Object? image) => ordersInHtml(
      page(
        '',
        head: jsonLd(order('1', offers: [offer('X', image: image)])),
      ),
    ).single.items.single.picture;
    expect(of('https://img.example.net/a.png'), isNotNull);
    expect(
      of({'@type': 'ImageObject', 'url': 'https://a.example/b'}),
      isNotNull,
    );
    for (final bad in [
      'javascript:alert(1)', 'data:image/png;base64,AAAA', 'file:///etc/passwd',
      '/local.png',
      'https://user:secret@a.example/b',
      'http://a.example:8080/b',
      'https://${'a' * 3000}.example/', 7, ['x'], '', //
    ]) {
      expect(of(bad), isNull, reason: '$bad');
    }
  });

  test('only the first picture of an order is kept', () {
    final facts = ordersInHtml(
      page(
        '',
        head: jsonLd(
          order(
            '1',
            offers: [
              offer('A'),
              for (final name in ['B', 'C'])
                offer(name, image: 'https://img.example.net/$name'),
            ],
          ),
        ),
      ),
    ).single;
    expect(
      [for (final item in facts.items) '${item.picture}'],
      ['null', 'https://img.example.net/B', 'null'],
    );
  });

  test('a name is cleaned and cut', () {
    final facts = ordersInHtml(
      page(
        '',
        head: jsonLd(
          order('1', offers: [offer('La\u202Enter\nn${'x' * 9000}')]),
        ),
      ),
    );
    final name = facts.single.items.single.name;
    expect(name, startsWith('Lanter n'));
    expect(name.length, lessThanOrEqualTo(OrderLimits.name + 1));
  });

  test('many things are counted, and not all named', () {
    final facts = ordersInHtml(
      page(
        '',
        head: jsonLd(
          order('1', offers: [for (var i = 0; i < 70; i++) offer('Nr $i')]),
        ),
      ),
    ).single;
    expect(facts.items, hasLength(OrderLimits.items));
    expect(facts.moreItems, 50);
  });

  test('too much of anything gives nothing, and takes no time', () {
    final watch = Stopwatch()..start();
    final deep = '${'[' * 90000}${']' * 90000}';
    final inside = StringBuffer();
    for (var i = 0; i < 100; i++) {
      inside.write(
        '<div itemscope itemprop="a" itemtype="http://schema.org/Order">',
      );
    }
    Object? within = order('1');
    for (var i = 0; i < 2 * OrderLimits.depth; i++) {
      within = [within];
    }
    for (final html in [
      page('schema.org', head: jsonLd(deep)),
      page('', head: jsonLd(within)),
      page(
        '',
        head: jsonLd([
          order('1'),
          for (var i = 0; i < 9000; i++) {'a': i},
        ]),
      ),
      page('', head: jsonLd('{"@context":"schema.org","a":"${'x' * 300000}"}')),
      page('<div itemscope>$inside schema.org'),
      page('<b>' * 9000, head: jsonLd(order('1'))),
      '${page('', head: jsonLd(order('1')))}${' ' * OrderLimits.html}',
    ]) {
      expect(ordersInHtml(html), isEmpty);
    }
    // Words within each other, each read by all around it.
    ordersInHtml(
      page(
        '<div itemscope itemtype="http://schema.org/Order">'
        '${'<div itemprop="name">' * 200}${'word ' * 200000}',
      ),
    );
    // Generous: it is there to notice what grows with the square.
    expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
  });

  test(
    'a mail is read on its own isolate, and a slow one gives nothing',
    () async {
      final raw = mime(page('', head: jsonLd(order('7', price: 5))));
      expect(said(await readOrders(raw)), '7/null/5 EUR/');
      expect(
        await readOrders(
          raw,
          limit: const Duration(milliseconds: 50),
          read: (_) {
            while (true) {}
          },
        ),
        isEmpty,
      );
      expect(
        await readOrders(raw, read: (_) => throw StateError('x')),
        isEmpty,
      );
      expect((await viewMail(raw)).mayHaveData, isTrue);
      expect((await viewMail(mime(page('Hello')))).mayHaveData, isFalse);
    },
  );

  test('whatever is found is the same after it was stored', () {
    final random = Random(7);
    Object? junk(int depth) => switch (random.nextInt(depth > 4 ? 6 : 9)) {
      0 => null,
      1 => random.nextInt(99999),
      2 => random.nextDouble() * 1e6,
      3 => '${random.nextInt(9999)} €',
      4 => 'https://schema.org/Order',
      5 => 'A${random.nextInt(99)}',
      6 => [for (var i = 0; i < random.nextInt(4); i++) junk(depth + 1)],
      _ => {
        '@type': const [
          'Order',
          'Invoice',
          'ParcelDelivery',
          'Offer',
        ][random.nextInt(4)],
        for (final name in const [
          'orderNumber', 'price', 'priceCurrency', 'orderStatus', 'name', //
          'acceptedOffer', 'partOfOrder', 'referencesOrder', 'itemShipped',
          'image', 'eligibleQuantity', 'orderedItem',
        ])
          if (random.nextInt(3) > 0) name: junk(depth + 1),
      },
    };
    var hits = 0;
    for (var i = 0; i < 3000; i++) {
      final found = combined(
        ordersInHtml(page('schema.org', head: jsonLd([junk(0), junk(0)]))),
      );
      hits += found.length;
      final back = factsIn(jsonEncode(factsJson(found)));
      expect(jsonEncode(factsJson(back)), jsonEncode(factsJson(found)));
      expect(said(back), said(found));
    }
    expect(hits, greaterThan(50));
  });
}
