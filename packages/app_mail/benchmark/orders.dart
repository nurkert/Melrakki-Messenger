// SPDX-License-Identifier: AGPL-3.0-or-later
//
// How long the isolate of the screen is held up by the cards of a conversation
// with 2,000 mails. Compiled as the app is, and not a part of the checks:
//
//     dart build cli -t benchmark/orders.dart -o build/orders
//     build/orders/bundle/bin/orders

// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:async';
import 'dart:io';

import 'package:app_core/app_core.dart';
import 'package:app_mail/app_mail.dart';

import '../test/orders/shops.dart';
import '../test/support/invented.dart';
import '../test/support/mail_storage.dart';

/// Runs [work], and says for how long nothing else had its turn meanwhile.
Future<T> _measure<T>(String name, Future<T> Function() work) async {
  final watch = Stopwatch()..start();
  final gaps = <int>[];
  var isOver = false;
  var last = watch.elapsedMicroseconds;
  void look() {
    final now = watch.elapsedMicroseconds;
    gaps.add(now - last);
    last = now;
    if (!isOver) Timer.run(look);
  }

  Timer.run(look);
  final result = await work();
  final all = watch.elapsedMilliseconds;
  isOver = true;
  await Future<void>.delayed(const Duration(milliseconds: 5));
  gaps.sort();
  String ms(int micros) => '${(micros / 1000).toStringAsFixed(1)} ms';
  stdout.writeln(
    '$name: longest ${ms(gaps.last)}, then ${ms(gaps[gaps.length - 2])} and '
    '${ms(gaps[gaps.length - 3])}, all of it $all ms',
  );
  return result;
}

Future<void> main() async {
  for (final each in [3, 2000]) {
    stdout.writeln('2,000 mails, $each for each order');
    final storage = await MailStorage.temporary();
    final store = await storage.openStore();
    await store.addAccount(inventedAccount());
    await store.close();
    await storage.closeAll();
    final desk = await VaultMailDesk.open(
      databases: storage,
      profile: const PersonalProfile(),
    );
    final account = desk.accounts.single.id;
    final box = desk.boxOf(account);
    final shop = await ShopBox.of(box);
    await fillShop(shop, 2000, each: each);
    await storage.opened['mail_1']!.execute(
      "UPDATE mails SET verdict = 'verified', verdict_reasons = '[]', "
      "verdict_covered = '[]', verdict_at = 0, verdict_asked_for = 0, "
      'check_due = NULL',
    );
    final talk = (await desk.talkWith(account, 'orders@lantern.example.com'))!;
    await _measure(
      'nothing at all',
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    for (var i = 0; i < 2; i++) {
      await _measure(
        'the suggestion',
        () => desk.orders.suggestionFor(talk.id),
      );
    }
    OrderRule rule(String word) => OrderRule(
      accountId: account,
      domain: 'lantern.example.com',
      words: [word],
      pattern: word == 'x' ? r'order (\d+)' : null,
    );
    await _measure('a preview', () => desk.orders.preview(rule('order')));
    await desk.orders.save(rule('order'));
    for (final name in ['the cards', 'the same once more']) {
      final cards = await _measure(name, () => desk.orders.cardsIn(talk.id));
      stdout.writeln('  ${cards.length} cards');
    }
    await shop.arrive(const ShopMail('Your order 10007 is here', minute: 9999));
    await _measure('one new mail', () => desk.orders.cardsIn(talk.id));
    await desk.orders.save(rule('x'));
    await _measure('another rule', () => desk.orders.cardsIn(talk.id));
    await desk.close();
    await storage.dispose();
  }
  exit(0);
}
