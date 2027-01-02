// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

import '../support/invented.dart';
import '../support/mail_storage.dart';
import 'shops.dart';

/// Three mails about one order of a shop that speaks to programs.
List<ShopMail> lanternOrder(String number, {int at = 0, String? from}) {
  ShopMail mail(String subject, Object data, int minute) => ShopMail(
    subject,
    from: from ?? 'Lantern Shop <orders@lantern.example.com>',
    html: page('<p>$subject</p>', head: jsonLd(data)),
    minute: at + minute,
  );
  return [
    mail(
      'Thank you for your order $number',
      order(
        number,
        status: 'http://schema.org/OrderProcessing',
        price: '59.80',
        offers: [
          offer('Lantern', count: 2, image: 'https://img.example.net/l.png'),
          offer('Candle'),
        ],
      ),
      1,
    ),
    mail('A parcel for you', {
      '@context': 'http://schema.org',
      '@type': 'ParcelDelivery',
      'itemShipped': {'@type': 'Product', 'name': 'Candle'},
      'partOfOrder': {
        '@type': 'Order',
        'orderNumber': '#$number',
        'orderStatus': 'http://schema.org/OrderInTransit',
      },
    }, 2),
    mail('Your bill', {
      '@context': 'http://schema.org',
      '@type': 'Invoice',
      'totalPaymentDue': {'price': 19.9, 'priceCurrency': 'EUR'},
      'referencesOrder': {'@type': 'Order', 'orderNumber': number},
    }, 3),
  ];
}

void main() {
  late MailStorage storage;
  late VaultMailDesk desk;
  late ShopBox shop;
  late String account;

  Future<void> openDesk() async {
    desk = await VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
    );
    account = desk.accounts.first.id;
    shop = await ShopBox.of(desk.boxOf(account));
  }

  setUp(() async {
    storage = await MailStorage.temporary(isPlain: true);
    final store = await storage.openStore();
    await store.addAccount(inventedAccount());
    await store.close();
    await storage.closeAll();
    await openDesk();
  });
  tearDown(() async {
    await desk.close();
    await storage.dispose();
  });

  Future<List<int>> arrive(Iterable<ShopMail> mails) async => [
    for (final mail in mails) await shop.arrive(mail),
  ];

  /// The conversation with [address].
  Future<String> talk([String address = 'orders@lantern.example.com']) async =>
      (await desk.talkWith(account, address))!.id;

  Future<List<String>> cards([String? address]) async => [
    for (final card in await desk.orders.cardsIn(
      await (address == null ? talk() : talk(address)),
    ))
      cardText(card),
  ];

  Future<OrderSuggestion?> suggestion([String? address]) async => desk.orders
      .suggestionFor(await (address == null ? talk() : talk(address)));

  OrderRule rule({
    String domain = 'lantern.example.com',
    bool readsData = true,
    List<String> words = const [],
    String? pattern,
    bool isOn = true,
  }) => OrderRule(
    accountId: account,
    domain: domain,
    readsData: readsData,
    words: words,
    pattern: pattern,
    isOn: isOn,
  );

  /// All tables about orders, without what was read from mails.
  Future<Map<String, List<String>>> stored() async => {
    for (final MapEntry(:key, :value) in (await dumpOf(
      storage.opened['mail_1']!,
    )).entries)
      if (key.startsWith('order_')) key: value,
  };

  Matcher fails(MailFailure failure) => throwsA(
    isA<MailException>().having((e) => e.failure, 'failure', failure),
  );

  const lantern =
      'lantern.example.com 1001 | inTransit | 59.80 EUR | 2 x Lantern + 1 x Candle '
      '| Your bill | A parcel for you | Thank you for your order 1001';

  test(
    'three mails alike: a suggestion, a preview, and nothing else',
    () async {
      final mails = lanternOrder('1001');
      await arrive(mails.take(2));
      expect(await suggestion(), isNull);
      final last = await shop.arrive(mails.last);
      final before = await stored();
      final found = (await suggestion())!;
      expect(found.rule, rule());
      expect(found.mailCount, 3);
      expect(found.newestMailId, '$last');
      final preview = await desk.orders.preview(found.rule);
      expect(preview.cards.map(cardText), [lantern]);
      expect((preview.cardCount, preview.mailCount), (1, 3));
      expect(await cards(), isEmpty);
      expect(await stored(), before);
    },
  );

  test('a yes makes the card, and undoing takes all of it back', () async {
    await arrive(lanternOrder('1001'));
    final before = await stored();
    final undo = await desk.orders.save((await suggestion())!.rule);
    expect(await cards(), [lantern]);
    expect(await suggestion(), isNull);
    // The picture is an address and no more.
    final card = (await desk.orders.cardsIn(await talk())).single;
    expect('${card.items.first.picture}', 'https://img.example.net/l.png');
    expect(card.newest.subject, 'Your bill');
    await undo();
    expect(await cards(), isEmpty);
    expect(await stored(), before);
    expect((await suggestion())!.rule, rule());
  });

  test('every order of arrival gives the same cards', () async {
    await desk.orders.save(rule(words: ['order']));
    final all = [
      ...lanternOrder('1001'),
      ...lanternOrder('1002', at: 1),
      // At the same moment as others, so that only the mails themselves decide.
      for (final status in ['OrderDelivered', 'OrderReturned', 'OrderProblem'])
        ShopMail(
          'About $status',
          html: page('', head: jsonLd(order('1002', status: status, price: 7))),
          minute: 4,
        ),
      const ShopMail('Your order 1003 is packed', minute: 9),
    ];
    String? expected;
    for (var seed = 0; seed < 12; seed++) {
      final random = Random(seed);
      final mails = [...all]..shuffle(random);
      final ids = <int>[];
      for (final mail in mails) {
        ids.add(await shop.arrive(mail));
        if (random.nextBool()) await cards();
      }
      final now = (await cards()).join('\n');
      expected ??= now;
      expect(now, expected, reason: 'seed $seed');
      await _drop(shop, ids);
      expect(await stored(), containsPair('order_facts', isEmpty));
    }
    expect('\n$expected'.split('\n'), hasLength(4));
    expect(expected, contains('1003 | null | null |  | Your order 1003'));
  });

  group('a mail that nobody may trust changes nothing:', () {
    final forged = page(
      '',
      head: jsonLd(
        order(
          '1001',
          status: 'OrderProblem',
          price: 999,
          offers: [offer('Pay here')],
        ),
      ),
    );
    for (final (name, mail) in [
      (
        'forged, not confirmed',
        ShopMail(
          'Pay',
          html: forged,
          minute: 50,
          verdict: VerdictResult.unverified,
        ),
      ),
      (
        'nobody has looked',
        ShopMail('Pay', html: forged, minute: 50, verdict: null),
      ),
      (
        'found to be false',
        ShopMail(
          'Pay',
          html: forged,
          minute: 50,
          verdict: VerdictResult.failed,
        ),
      ),
      (
        'a domain below',
        ShopMail(
          'Pay',
          from: 'Lantern Shop <orders@pages.lantern.example.com>',
          html: forged,
          minute: 50,
        ),
      ),
      (
        'the same name at another owner',
        ShopMail(
          'Pay',
          from: 'Lantern Shop <orders@lantern.example.net>',
          html: forged,
          minute: 50,
        ),
      ),
    ]) {
      test(name, () async {
        await arrive(lanternOrder('1001'));
        await desk.orders.save(rule());
        await shop.arrive(mail);
        expect(await cards(), [lantern]);
      });
    }

    test('also three of them make no suggestion', () async {
      await arrive([
        for (var i = 0; i < 4; i++)
          ShopMail(
            'Order 100$i',
            html: forged,
            minute: i,
            verdict: i.isEven ? null : VerdictResult.unverified,
          ),
      ]);
      expect(await suggestion(), isNull);
    });
  });

  test(
    'a mail counts once its sender is confirmed, and no longer after',
    () async {
      await desk.orders.save(rule());
      final [first, ...] = lanternOrder('1001');
      final id = await shop.arrive(
        ShopMail(first.subject, html: first.html, verdict: null),
      );
      expect(await cards(), isEmpty);
      await shop.check(id, VerdictResult.verified);
      expect(await cards(), hasLength(1));
      await shop.check(id, VerdictResult.unverified);
      expect(await cards(), isEmpty);
    },
  );

  test('two shops of one platform with the same number stay two', () async {
    await arrive([
      ...lanternOrder('1001', from: 'Hut <hut@platform.example.net>'),
      ...lanternOrder('1001', from: 'Tea <tea@platform.example.net>', at: 20),
    ]);
    await desk.orders.save(rule(domain: 'platform.example.net'));
    for (final address in [
      'hut@platform.example.net',
      'tea@platform.example.net',
    ]) {
      expect(await cards(address), hasLength(1));
      final [card] = await desk.orders.cardsIn(await talk(address));
      expect(card.mails, hasLength(3));
    }
  });

  test('similar subjects: number and mails, and nothing is made up', () async {
    await arrive(const [
      ShopMail('Ihre Bestellung Nr. 55001 ist da', minute: 1),
      ShopMail('Ihre Bestellung Nr. 55001 wurde versandt', minute: 2),
      ShopMail('Kerzen im Winter', minute: 3),
      ShopMail('Ihre Bestellung Nr. 55002 ist da', minute: 4),
    ]);
    final found = (await suggestion())!;
    expect(found.rule, rule(readsData: false, words: ['bestellung']));
    await desk.orders.save(found.rule);
    expect(await cards(), [
      'lantern.example.com 55002 | null | null |  | Ihre Bestellung Nr. 55002 ist da',
      'lantern.example.com 55001 | null | null |  | Ihre Bestellung Nr. 55001 wurde '
          'versandt | Ihre Bestellung Nr. 55001 ist da',
    ]);
  });

  test(
    'a rule is changed, switched off and removed, each with a way back',
    () async {
      await arrive([
        ...lanternOrder('1001'),
        const ShopMail('Ref. K77 is packed', minute: 9),
      ]);
      await desk.orders.save(rule());
      final states = [await stored()];
      final undos = <OrderUndo>[];
      Future<void> change(Future<OrderUndo> Function() work, int count) async {
        undos.add(await work());
        expect(await cards(), hasLength(count));
        states.add(await stored());
      }

      await change(() => desk.orders.save(rule(pattern: r'Ref\. (\w+)')), 2);
      await change(
        () => desk.orders.save(rule(pattern: r'Ref\. (\w+)', isOn: false)),
        0,
      );
      await change(() => desk.orders.remove(rule()), 0);
      expect(await desk.orders.rules(), isEmpty);
      while (undos.isNotEmpty) {
        states.removeLast();
        await undos.removeLast()();
        expect(await stored(), states.last);
      }
      expect(await cards(), [lantern]);
    },
  );

  test('a rule that can find nothing, or must not be, is refused', () async {
    for (final bad in [
      rule(readsData: false),
      rule(readsData: false, words: ['  ', '\u200B']),
      rule(pattern: '('),
      rule(pattern: 'order'),
      // Anybody can have an address there.
      rule(domain: 'gmail.com'),
      // Colleagues write from there.
      rule(domain: 'example.org'),
      rule(domain: 'mail.example.org'),
      rule(domain: 'co.uk'),
      rule(domain: 'Lantern.example.com'),
      rule(domain: ''),
    ]) {
      await expectLater(desk.orders.save(bad), fails(MailFailure.refused));
      await expectLater(desk.orders.preview(bad), fails(MailFailure.refused));
    }
    expect((await stored())['order_rules'], isEmpty);
  });

  test('nobody is proposed a rule for a provider of personal mail', () async {
    await arrive([
      for (var i = 0; i < 5; i++)
        ShopMail('Order 4711$i', from: 'Lea <lea@gmail.com>', minute: i),
    ]);
    expect(await suggestion('lea@gmail.com'), isNull);
  });

  test(
    'a suggestion is declined for good, unless that is taken back',
    () async {
      await arrive(lanternOrder('1001'));
      final undo = await desk.orders.decline((await suggestion())!);
      await arrive(lanternOrder('1002', at: 10));
      expect(await suggestion(), isNull);
      await undo();
      expect((await suggestion())!.mailCount, 6);
    },
  );

  test(
    'a mail put in by hand is there with its mark and says nothing',
    () async {
      await arrive(lanternOrder('1001'));
      final strange = await shop.arrive(
        ShopMail(
          'Customs for 1001',
          html: page(
            '',
            head: jsonLd(order('1001', status: 'OrderProblem', price: 9)),
          ),
          minute: 60,
          verdict: VerdictResult.unverified,
        ),
      );
      await desk.orders.save(rule());
      final before = await stored();
      final [card] = await desk.orders.cardsIn(await talk());
      final undo = await desk.orders.put('$strange', card);
      final [now] = await desk.orders.cardsIn(await talk());
      expect(
        cardText(now),
        lantern.replaceFirst(
          '| Your bill',
          '| Customs for 1001 (by hand) | Your bill',
        ),
      );
      expect(now.mails.first.mark, SenderMark.notConfirmed);
      // The card does not move to it.
      expect(now.newest.subject, 'Your bill');
      await undo();
      expect(await stored(), before);
      // Of another conversation it cannot come.
      final other = await shop.arrive(
        const ShopMail('Hello', from: 'Lea <lea@example.net>', minute: 70),
      );
      await expectLater(
        desk.orders.put('$other', card),
        fails(MailFailure.gone),
      );
    },
  );

  test('a mail is taken out with all that it said', () async {
    final [_, parcel, _] = await arrive(lanternOrder('1001'));
    await desk.orders.save(rule());
    final before = await stored();
    final [card] = await desk.orders.cardsIn(await talk());
    final undo = await desk.orders.takeOut('$parcel', card);
    expect(await cards(), [
      'lantern.example.com 1001 | processing | 59.80 EUR | 2 x Lantern + 1 x Candle '
          '| Your bill | Thank you for your order 1001',
    ]);
    await undo();
    expect(await stored(), before);
    expect(await cards(), [lantern]);
  });

  test('a card that was taken apart can be had back later', () async {
    final [first, parcel, bill] = lanternOrder('1001');
    await arrive([first, parcel]);
    await desk.orders.save(rule());
    final [card] = await desk.orders.cardsIn(await talk());
    await desk.orders.takeApart(card);
    // The word with the way back is gone after some seconds, and with a lock.
    await desk.close();
    await storage.closeAll();
    await openDesk();
    await shop.arrive(bill);
    expect(await cards(), isEmpty);
    final [apart] = await desk.orders.apartIn(await talk());
    // As it is now, with what has come since.
    expect((apart.number, apart.mails.length), ('1001', 3));
    final undo = await desk.orders.putTogether(apart);
    expect(await cards(), [lantern]);
    expect(await desk.orders.apartIn(await talk()), isEmpty);
    await undo();
    expect(await cards(), isEmpty);
    expect(await desk.orders.apartIn(await talk()), hasLength(1));
    await desk.orders.putTogether(apart);
    expect((await stored()).toString(), isNot(contains('apart')));
  });

  test('what was put or taken out by hand stays when a card is back', () async {
    final [_, parcel, _] = await arrive(lanternOrder('1001'));
    await desk.orders.save(rule());
    await desk.orders.takeOut(
      '$parcel',
      (await desk.orders.cardsIn(await talk())).single,
    );
    final other = await shop.arrive(const ShopMail('A question', minute: 60));
    await desk.orders.put(
      '$other',
      (await desk.orders.cardsIn(await talk())).single,
    );
    final before = await cards();
    expect(before.single, contains('(by hand)'));
    await desk.orders.takeApart(
      (await desk.orders.cardsIn(await talk())).single,
    );
    await desk.orders.putTogether(
      (await desk.orders.apartIn(await talk())).single,
    );
    expect(await cards(), before);
  });

  test('after "not here" cards can be proposed again', () async {
    await arrive(lanternOrder('1001'));
    final proposed = (await suggestion())!;
    await desk.orders.decline(proposed);
    expect(await suggestion(), isNull);
    await desk.close();
    await storage.closeAll();
    await openDesk();
    final [declined] = await desk.orders.declined();
    expect(declined.domain, proposed.rule.domain);
    final undo = await desk.orders.allow(declined);
    expect((await suggestion())!.rule, proposed.rule);
    expect(await desk.orders.declined(), isEmpty);
    await undo();
    expect(await suggestion(), isNull);
    // Whoever makes a rule for it meanwhile has said more.
    await desk.orders.save(proposed.rule);
    expect(await desk.orders.declined(), isEmpty);
  });

  test('a card taken apart stays so when more mails come', () async {
    final [first, parcel, bill] = lanternOrder('1001');
    await arrive([first, parcel]);
    await desk.orders.save(rule());
    final [card] = await desk.orders.cardsIn(await talk());
    final undo = await desk.orders.takeApart(card);
    expect(await cards(), isEmpty);
    await shop.arrive(bill);
    expect(await cards(), isEmpty);
    await undo();
    expect(await cards(), [lantern]);
  });

  test(
    'a mail that goes takes what it said, and all of it from the vault',
    () async {
      final [first, ...rest] = await arrive(lanternOrder('1001'));
      await desk.orders.save(rule());
      final [card] = await desk.orders.cardsIn(await talk());
      await desk.orders.takeOut('${rest.last}', card);
      await _drop(shop, [first]);
      expect(await cards(), [
        'lantern.example.com 1001 | inTransit | null | 1 x Candle | A parcel for you',
      ]);
      await _drop(shop, rest);
      expect(await stored(), {
        'order_facts': isEmpty,
        'order_hands': isEmpty,
        'order_declined': isEmpty,
        'order_rules': hasLength(1),
      });
    },
  );

  test('a mail in the trash is not in the card until it comes back', () async {
    final ids = await arrive(lanternOrder('1001'));
    final box = desk.boxOf(account);
    final trash = await box.folder('Trash', role: FolderRole.trash);
    await desk.orders.save(rule());
    final open = await desk.openTalk(await talk());
    final step = await open.putAway(MailShelf.trash, mailId: '${ids[1]}');
    expect(trash, isPositive);
    expect(
      (await cards()).single,
      startsWith('lantern.example.com 1001 | processing'),
    );
    await step.takeBack();
    expect(await cards(), [lantern]);
    await open.close();
  });

  test(
    'mails that were read before are looked at once somebody opens them',
    () async {
      await arrive(lanternOrder('1001'));
      await desk.orders.save(rule());
      await storage.opened['mail_1']!.execute('DELETE FROM order_facts');
      final hasNews = desk.orders.updates.first;
      expect(await cards(), isEmpty);
      await hasNews.timeout(const Duration(seconds: 30));
      expect(await cards(), [lantern]);
    },
  );

  test('one new mail, or one rule, costs only what it touches', () async {
    await fillShop(shop, 400);
    await storage.opened['mail_1']!.execute(
      "UPDATE mails SET verdict = 'verified', verdict_reasons = '[]', "
      "verdict_covered = '[]', verdict_at = 0, verdict_asked_for = 0, "
      'check_due = NULL',
    );
    await arrive([
      for (var i = 0; i < 5; i++)
        ShopMail(
          'Bestellung 7700$i',
          from: 'Lantern Shop <orders@other.example.com>',
          minute: 900 + i,
        ),
    ]);
    await desk.orders.save(rule(words: ['order']));
    final work = desk.orders.work;
    var before = (0, 0, 0);

    /// Mails read, mails judged and cards made since the last time.
    (int, int, int) done() {
      final (read, judged, made) = before;
      before = (work.read, work.judged, work.made);
      return (work.read - read, work.judged - judged, work.made - made);
    }

    expect(await cards(), hasLength(134));
    expect(done(), (405, 400, 134));
    expect(await cards(), hasLength(134));
    expect(done(), (0, 0, 0), reason: 'nothing has changed');

    final id = await shop.arrive(
      const ShopMail('Your order 10007 is on its way', minute: 999),
    );
    expect((await cards()).first, contains('10007'));
    expect(done(), (1, 1, 1), reason: 'one new mail');

    final other = rule(domain: 'other.example.com', words: ['bestellung']);
    final undo = await desk.orders.save(other);
    expect(await cards(), hasLength(139));
    expect(done(), (0, 5, 5), reason: 'a rule for five of them');
    await undo();
    expect(await cards(), hasLength(134));
    expect(done(), (0, 0, 0), reason: 'the rule goes');

    final card = (await desk.orders.cardsIn(await talk()))
        .firstWhere((card) => card.number == '10007');
    await desk.orders.takeOut('$id', card);
    await cards();
    expect(done(), (1, 1, 1), reason: 'taken out');
    await _drop(shop, [id]);
    expect(await cards(), hasLength(134));
    expect(done(), (0, 0, 0), reason: 'gone, and in no card');
  });

  group('marks in the text of a mail', () {
    ShopMail marked(String subject, String status, int minute) => ShopMail(
      subject,
      html: page(
        '<div itemscope itemtype="http://schema.org/Order">'
        '<meta itemprop="orderNumber" content="1001">'
        '<meta itemprop="price" content="1"><meta itemprop="priceCurrency" '
        'content="EUR"><link itemprop="orderStatus" '
        'href="http://schema.org/$status"></div>',
      ),
      minute: minute,
    );
    final marks = [
      marked('Before', 'OrderCancelled', 0),
      marked('Between', 'OrderReturned', 2),
      marked('After', 'OrderProblem', 50),
    ];

    test('change nothing once a script speaks of the order, whatever comes '
        'first', () async {
      await desk.orders.save(rule());
      for (var seed = 0; seed < 12; seed++) {
        final random = Random(seed);
        final ids = <int>[];
        for (final mail in [
          ...lanternOrder('1001'),
          ...marks,
        ]..shuffle(random)) {
          ids.add(await shop.arrive(mail));
          if (random.nextBool()) await cards();
        }
        expect(await cards(), [lantern], reason: 'seed $seed');
        await _drop(shop, ids);
      }
    });

    test(
      'count alone, until the first script comes and after it goes',
      () async {
        await desk.orders.save(rule());
        await arrive(marks);
        const alone =
            'lantern.example.com 1001 | problem | 1 EUR |  | After | Between | '
            'Before';
        expect(await cards(), [alone]);
        final [card] = await desk.orders.cardsIn(await talk());
        expect(card.mails.first.says, {OrderValue.status, OrderValue.price});
        final ids = await arrive(lanternOrder('1001'));
        expect(await cards(), [lantern]);
        await _drop(shop, ids);
        expect(await cards(), [alone]);
      },
    );

    test('a mail with them can still be put to the card by hand', () async {
      await desk.orders.save(rule());
      await arrive(lanternOrder('1001'));
      final id = await shop.arrive(marks.last);
      final before = await stored();
      final [card] = await desk.orders.cardsIn(await talk());
      final undo = await desk.orders.put('$id', card);
      expect(await cards(), [
        lantern.replaceFirst('| Your bill', '| After (by hand) | Your bill'),
      ]);
      await undo();
      expect(await cards(), [lantern]);
      expect(await stored(), before);
    });
  });

  test('conversations that are joined have their cards together', () async {
    const hut = 'hut@platform.example.net', tea = 'tea@platform.example.net';
    final platform = rule(domain: 'platform.example.net');
    await arrive([
      ...lanternOrder('1001', from: 'Hut <$hut>').take(1),
      ...lanternOrder('1001', from: 'Tea <$tea>').skip(1),
    ]);
    await desk.orders.save(platform);
    Future<int> previewed() async =>
        (await desk.orders.preview(platform)).cardCount;
    final apart = [...await cards(hut), ...await cards(tea)];
    expect(apart, hasLength(2));
    expect(await previewed(), 2);
    final undo = await desk.joinTalks([await talk(hut), await talk(tea)]);
    for (final address in [hut, tea]) {
      final [card] = await desk.orders.cardsIn(await talk(address));
      expect(card.mails, hasLength(3));
    }
    expect(await previewed(), 1);
    await undo();
    expect([...await cards(hut), ...await cards(tea)], apart);
    expect(await previewed(), 2);
  });

  test('each value of a card says from which mail it is', () async {
    await arrive(lanternOrder('1001'));
    await desk.orders.save(rule());
    final [card] = await desk.orders.cardsIn(await talk());
    expect(
      {for (final mail in card.mails) mail.subject: mail.says},
      {
        'Your bill': isEmpty,
        'A parcel for you': {OrderValue.status},
        'Thank you for your order 1001': {OrderValue.items, OrderValue.price},
      },
    );
  });

  test(
    'it is all there after a restart, and fails once it is closed',
    () async {
      await arrive(lanternOrder('1001'));
      await desk.orders.save(rule());
      await desk.close();
      await expectLater(desk.orders.rules(), fails(MailFailure.closed));
      await storage.closeAll();
      await openDesk();
      expect(await desk.orders.rules(), [rule()]);
      expect(await cards(), [lantern]);
    },
  );
}

/// The mails leave the server, and then the vault.
Future<void> _drop(ShopBox shop, List<int> ids) async {
  for (final id in ids) {
    for (final place in await shop.box.placesOf(id)) {
      await shop.box.applyNews(
        FolderNews(
          folderId: place.folderId,
          uidValidity: place.uidValidity,
          gone: [(place.uid, place.uid)],
        ),
      );
    }
  }
  await shop.box.forgetLost(DateTime.now().add(const Duration(days: 1)));
}
