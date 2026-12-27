// SPDX-License-Identifier: AGPL-3.0-or-later
// Runs bin/hostile.dart for every expensive answer, each in a process of its own.
//   dart run bin/memory.dart <compiled hostile> [ours|raw|both]
import 'dart:convert';
import 'dart:io';

import 'package:mail_libraries_prototype/hostile.dart';
import 'package:mail_libraries_prototype/servers.dart';

Future<void> main(List<String> arguments) async {
  final who = arguments.length > 1 ? arguments[1] : 'ours';
  var failed = false;
  print('| Answer of the server | who | result | MB more | seconds | sent by the server, MB |\n|---|---|---|---|---|---|');
  for (final MapEntry(key: name, value: answer) in expensive.entries) {
    for (final one in who == 'both' ? ['raw', 'ours'] : [who]) {
      final fault = await Fault.open(imapPlan(answer));
      final run = await Process.run(arguments.first, [name, one, '${fault.port}']);
      final lines = LineSplitter.split(run.stdout as String).where((l) => l.startsWith('{"name"'));
      final sent = ((await fault.records()).last['sent'] as int) / 1e6;
      await fault.shut();
      if (lines.isEmpty) {
        print('| $name | $one | ended with ${run.exitCode} | | | ${sent.toStringAsFixed(1)} |');
        failed |= one == 'ours';
        continue;
      }
      final told = jsonDecode(lines.last) as Map<String, dynamic>;
      print('| $name | $one | ${told['result']} | ${told['megabytes']} | ${told['seconds']} | ${sent.toStringAsFixed(1)} |');
      if (one == 'ours') failed |= (told['megabytes'] as int) > 100 || (told['seconds'] as num) > 30;
    }
  }
  exit(failed ? 1 : 0);
}
