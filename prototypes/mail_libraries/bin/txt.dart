// SPDX-License-Identifier: AGPL-3.0-or-later
// Looks up TXT records: dart run bin/txt.dart <name>...
import 'package:mail_libraries_prototype/dns.dart';

Future<void> main(List<String> names) async {
  for (final name in names) {
    final clock = Stopwatch()..start();
    print('$name: ${await lookUpTxt(name)} in ${clock.elapsedMilliseconds} ms');
  }
}
