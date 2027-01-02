// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_mail/src/sync/account_line.dart';
import 'package:test/test.dart';

void main() {
  test('no error of any kind keeps the next step from its turn', () async {
    var done = 0;
    var isWanted = true;
    await inAnyCase([
      () => throw StateError('at once'),
      () async => throw Exception('later'),
      () async => throw ArgumentError('an error, not an exception'),
      () async => done++,
      () async => isWanted = false,
      () async => done++,
    ], isWanted: () => isWanted);
    expect(done, 1);
  });
}
