// SPDX-License-Identifier: AGPL-3.0-or-later
// What enough_mail 3.0.0 does by itself, and why there is something around it. When one of
// these fails after an update, that part of the layer may no longer be needed.
@Timeout(Duration(seconds: 60))
library;

import 'dart:async';
import 'dart:io';

import 'package:enough_mail/enough_mail.dart' hide MailException;
// ignore: implementation_imports
import 'package:enough_mail/src/private/util/client_base.dart' show ConnectionInfo;
import 'package:mail_libraries_prototype/hostile.dart';
import 'package:mail_libraries_prototype/servers.dart';
import 'package:test/test.dart';

/// There is no other sign of the greeting than that a field can be read.
Future<void> greeted(ImapClient client) async {
  while (true) {
    try {
      client.serverInfo;
      return;
    } on Error {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }
}

void main() {
  Future<int> server(Map<String, Object?> plan) async {
    final made = await Fault.open(plan);
    addTearDown(made.shut);
    return made.port;
  }

  Future<ImapClient> connect(int port, {bool encrypted = true}) async {
    final client = ImapClient(securityContext: trusted);
    final socket = encrypted ? await SecureSocket.connect(host, port, context: trusted) : await Socket.connect(host, port);
    client.connect(socket, connectionInformation: ConnectionInfo(host, port, isSecure: encrypted));
    addTearDown(() => runZonedGuarded(client.disconnect, (_, _) {}));
    await greeted(client);
    if (encrypted) await client.login('anna@example.org', password);
    return client;
  }

  Future<FetchImapResult> fetch(ImapClient client, int uid, [Duration? limit]) =>
      client.uidFetchMessage(uid, '(UID FLAGS)', responseTimeout: limit);

  test('a good token for OAUTHBEARER is refused, and the refusal never told', () async {
    final token = (await control('token', {'user': 'anna@example.org'}) as Map)['token'] as String;
    final client = ImapClient();
    client.connect(await SecureSocket.connect(host, port('IMAPS'), context: trusted),
        connectionInformation: ConnectionInfo(host, port('IMAPS'), isSecure: true));
    await greeted(client);
    var told = false;
    unawaited(client.authenticateWithOAuthBearer('anna@example.org', token).then((_) => told = true, onError: (_) => told = true));
    await Future<void>.delayed(const Duration(seconds: 3));
    expect((client.isLoggedIn, told), (false, false));
    await runZonedGuarded(client.disconnect, (_, _) {});
  });

  test('without a time limit a silent server is waited for without end', () async {
    final client = await connect(await server(imapPlan(<Object>[])));
    var ended = false;
    unawaited(fetch(client, 1).then((_) => ended = true, onError: (_) => ended = true));
    await Future<void>.delayed(const Duration(seconds: 5));
    expect(ended, isFalse);
  });

  test('after a time limit the late answer is taken for that of the next command', () async {
    final port = await server({
      'greeting': '* OK hello\r\n',
      'script': [
        ...imapStart,
        [r'UID FETCH 1 ', [{'sleep': 1.5}, '* 1 FETCH (UID 1 FLAGS (\\Deleted))\r\n{tag} OK done\r\n']],
        [r'UID FETCH 2 ', [{'sleep': .5}, '* 2 FETCH (UID 2 FLAGS ())\r\n{tag} OK done\r\n']],
      ],
    });
    final client = await connect(port);
    await expectLater(fetch(client, 1, const Duration(seconds: 1)), throwsA(anything));
    final second = await fetch(client, 2);
    expect([for (final m in second.messages) m.uid], [1, 2]);
  });

  test('lines of the server are printed although the log is off', () async {
    final printed = <String>[];
    await runZoned(() async {
      final client = await connect(await server(imapPlan('* 1 FETCH (UID 1 SECRET (x)\r\n{tag} OK done\r\n')));
      await fetch(client, 1);
    }, zoneSpecification: ZoneSpecification(print: (_, _, _, line) => printed.add(line)));
    expect(printed.join(), contains('SECRET'));
  });

  test('the text of the server is in the exception', () async {
    final client = await connect(await server(imapPlan('{tag} NO about SECRET\r\n')));
    await expectLater(fetch(client, 1), throwsA(predicate((e) => '$e'.contains('SECRET'))));
  });

  test('what cannot be read is left out in silence', () async {
    final client = await connect(await server(imapPlan('* 1 FETCH (UID x MODSEQ (y) FLAGS \\Seen)\r\n{tag} OK done\r\n')));
    final mail = (await fetch(client, 1)).messages.single;
    expect([mail.uid, mail.modSequence, mail.flags], [null, null, isEmpty]);
  });

  test('a removal during a FETCH is not told, with QRESYNC', () async {
    final client = await connect(await server(imapPlan('* VANISHED 7\r\n{tag} OK done\r\n')));
    final heard = <ImapEvent>[];
    final listening = client.eventStream.listen(heard.add);
    expect((await fetch(client, 1)).vanishedMessagesUidSequence, isNull);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(heard, isEmpty);
    await listening.cancel();
  });

  test('words put in before the encryption are forgotten: no fault', () async {
    final port = await server({
      'tls': null,
      'greeting': '* OK [CAPABILITY IMAP4rev1 STARTTLS] hello\r\n',
      'script': [
        ['STARTTLS', [{'tls': true, 'start': '{tag} OK begin\r\n', 'also': '* CAPABILITY IMAP4rev1 INJECTED\r\n'}]],
        ['CAPABILITY', '{tag} OK done\r\n'],
      ],
    });
    final client = await connect(port, encrypted: false);
    await client.startTls().timeout(const Duration(seconds: 5));
    expect('${client.serverInfo.capabilities}', isNot(contains('INJECTED')));
  });
}
