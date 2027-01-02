// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app/src/start/quiet_time.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a minute after the last thing, and only in front', () {
    var uptime = const Duration(hours: 1);
    void pass(int seconds) => uptime += Duration(seconds: seconds);
    final quiet = QuietTime(() => uptime);
    expect(quiet.isNow, isFalse);
    pass(59);
    expect(quiet.isNow, isFalse);
    pass(1);
    expect(quiet.isNow, isTrue);
    quiet.interrupt();
    expect(quiet.isNow, isFalse);
    pass(60);
    quiet.showed(isInFront: false);
    expect(quiet.isNow, isFalse);
    pass(3600);
    expect(quiet.isNow, isFalse);
    // Whoever comes back uses it.
    quiet.showed(isInFront: true);
    pass(3600);
    expect(quiet.isNow, isFalse);
    pass(60);
    expect(quiet.isNow, isTrue);
  });
}
