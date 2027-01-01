// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:math';

import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  test('what is used most comes first', () {
    expect(orderByUse(['a', 'b', 'c'], {'a': 1, 'b': 50, 'c': 10}), [
      'b', 'c', 'a', //
    ]);
    expect(orderByUse(['a', 'b'], {}), ['a', 'b']);
    expect(orderByUse(['a', 'b'], {'b': 1}), ['b', 'a']);
  });

  test('another one is first only if it is ahead by more than a third', () {
    expect(orderByUse(['a', 'b'], {'a': 30, 'b': 39}), ['a', 'b']);
    expect(orderByUse(['a', 'b'], {'a': 30, 'b': 40}), ['a', 'b']);
    expect(orderByUse(['a', 'b'], {'a': 30, 'b': 41}), ['b', 'a']);
    // And back again only the same way.
    expect(orderByUse(['b', 'a'], {'a': 50, 'b': 41}), ['b', 'a']);
  });

  test('it always ends, and has each of them once', () {
    final random = Random(20270101);
    for (var round = 0; round < 2000; round++) {
      final all = [for (var i = 0; i < random.nextInt(7); i++) '$i'];
      final use = {for (final one in all) one: random.nextInt(60)};
      final order = orderByUse([...all]..shuffle(random), use);
      expect({...order}, {...all});
      for (var i = 1; i < order.length; i++) {
        expect(use[order[i]]! * 3, lessThanOrEqualTo(use[order[i - 1]]! * 4));
      }
      expect(orderByUse(order, use), order);
    }
  });
}
