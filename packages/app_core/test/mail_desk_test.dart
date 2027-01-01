// SPDX-License-Identifier: AGPL-3.0-or-later
import 'package:app_core/app_core.dart';
import 'package:test/test.dart';

void main() {
  test('no conversation by mail can have the ID of a chat', () {
    expect(MailTalk.isIdOf('mail:a:1'), isTrue);
    expect(MailTalk.isIdOf('!a:example.org'), isFalse);
  });

  test('a failure says nothing but its kind', () {
    expect(
      '${const MailException(MailFailure.wrongPassword)}',
      'MailException(wrongPassword)',
    );
  });

  test('there are settings only with both servers', () {
    final server = MailServer(
      host: 'imap.example.org',
      port: 993,
      security: TransportSecurity.tls,
    );
    MailServersFound found({MailServer? outgoing}) => MailServersFound(
      incoming: MailServerFinding(host: 'imap.example.org', server: server),
      outgoing: MailServerFinding(host: 'smtp.example.org', server: outgoing),
      source: MailSettingsSource.guess,
      userName: 'anna',
    );
    expect(found().settings, isNull);
    final settings = found(outgoing: server).settings!;
    expect(settings.userName, 'anna');
    expect(settings.outgoing, server);
  });

  test('people and servers are the same if all of them is', () {
    const anna = MailContact('anna@example.org', 'Anna');
    const same = MailContact('anna@example.org', 'Anna');
    expect(anna, same);
    expect(anna.hashCode, same.hashCode);
    expect(anna, isNot(const MailContact('anna@example.org')));
    MailServer server(int port) => MailServer(
      host: 'imap.example.org',
      port: port,
      security: TransportSecurity.tls,
    );
    expect({server(993), server(993), server(143)}, hasLength(2));
    for (final (host, port) in [('', 993), ('a b', 993), ('a.test', 0)]) {
      expect(
        () => MailServer(
          host: host,
          port: port,
          security: TransportSecurity.startTls,
        ),
        throwsA(isA<AccountException>()),
      );
    }
  });
}
