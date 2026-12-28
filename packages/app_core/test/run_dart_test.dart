// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:test/test.dart';

import 'support/run_dart.dart';

void main() {
  test('only dart itself is asked to run a program', () {
    expect(isDart('/sdk/bin/dart'), isTrue);
    expect(isDart(r'C:\sdk\bin\dart.exe'), isTrue);
    // What runs the tests under "flutter test".
    expect(isDart('/engine/darwin-x64/flutter_tester'), isFalse);
    expect(isDart(r'C:\engine\flutter_tester.exe'), isFalse);
  });
}
