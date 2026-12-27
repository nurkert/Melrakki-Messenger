// SPDX-License-Identifier: AGPL-3.0-or-later
// Meets one hostile server and tells what that cost: hostile <name> <raw|ours> <port>
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:enough_mail/enough_mail.dart';
// ignore: implementation_imports
import 'package:enough_mail/src/private/util/client_base.dart' show ConnectionInfo;
import 'package:mail_libraries_prototype/servers.dart';

Future<void> main(List<String> arguments) async {
  final [name, who, at] = arguments;
  final clock = Stopwatch()..start();
  // One round against an ordinary server first, so that only the hostile part is counted.
  final warm = await imap('warm@example.org');
  await warm.leave();
  final before = ProcessInfo.currentRss;
  var most = before;
  Never tell(String result) {
    if (ProcessInfo.currentRss > most) most = ProcessInfo.currentRss;
    stdout.writeln(jsonEncode({
      'name': name,
      'who': who,
      'result': result,
      'megabytes': ((most - before) / 1e6).round(),
      'seconds': clock.elapsedMilliseconds / 1000,
    }));
    exit(0);
  }

  Timer.periodic(const Duration(milliseconds: 5), (_) {
    if (ProcessInfo.currentRss > most) most = ProcessInfo.currentRss;
    if (most - before > 1500e6) tell('given up at 1500 MB');
    if (clock.elapsed > const Duration(seconds: 45)) tell('still running after 45 s');
  });
  clock.reset();
  try {
    if (who == 'raw') {
      final client = ImapClient(defaultResponseTimeout: const Duration(seconds: 30));
      client.connect(await SecureSocket.connect(host, int.parse(at), context: trusted),
          connectionInformation: ConnectionInfo(host, int.parse(at), isSecure: true));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      await client.login('anna@example.org', password);
      await client.uidFetchMessages(MessageSequence.fromAll(), '(UID ENVELOPE)', responseTimeout: const Duration(seconds: 30));
    } else {
      final session = await imap('anna@example.org', at: int.parse(at));
      await session.run((c) => c.uidFetchMessages(MessageSequence.fromAll(), '(UID ENVELOPE)'));
    }
    tell('done');
  } on Object catch (error) {
    final text = '$error';
    tell(text.length > 60 ? '${text.substring(0, 60)}...' : text);
  }
}
