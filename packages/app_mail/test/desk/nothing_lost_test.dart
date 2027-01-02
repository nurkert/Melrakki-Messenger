// SPDX-License-Identifier: AGPL-3.0-or-later
//
// Whatever the user joins, separates, keeps at a place or throws away: every
// mail stays in exactly one line of the list.
//     DESKS=200 dart test test/desk/nothing_lost_test.dart
//     SEED=7 dart test test/desk/nothing_lost_test.dart
@Timeout(Duration(minutes: 30))
library;

import 'dart:io';

import 'package:test/test.dart';

import '../support/desk_world.dart';

void main() {
  final seed = int.tryParse(Platform.environment['SEED'] ?? '');
  final count = int.parse(Platform.environment['DESKS'] ?? '12');
  test('no mail is lost in ${seed ?? count} desks', () async {
    for (final one in [
      if (seed == null)
        for (var i = 0; i < count; i++) i
      else
        seed,
    ]) {
      final world = DeskWorld(one);
      await world.begin();
      try {
        await world.look();
        for (var i = 0; i < 40; i++) {
          await world.step();
          await world.look();
        }
      } on Object {
        stdout.writeln('SEED=$one\n${world.log.join('\n')}');
        rethrow;
      } finally {
        await world.end();
      }
    }
  });
}
