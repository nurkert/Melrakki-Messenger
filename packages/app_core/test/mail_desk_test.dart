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

  test('a conversation is kept at one place at most', () {
    final talk = MailTalk(
      id: 'mail:a:1',
      accountId: 'a',
      kind: ConversationKind.person,
      address: 'anna@example.org',
      count: 2,
      unread: 1,
      newest: MailItem(
        id: '1',
        laneId: '1',
        subject: 'Hut',
        time: DateTime(2026),
        size: 1,
        isOwn: false,
      ),
      pinOrder: 3,
    );
    expect(talk.kept, KeptPlace.top);
    final end = talk.keptAt(KeptPlace.end, 7);
    expect(end.kept, KeptPlace.end);
    expect(end.orderAt(KeptPlace.end), 7);
    expect(end.orderAt(KeptPlace.top), isNull);
    expect((end.id, end.address, end.unread), (talk.id, talk.address, 1));
    expect(end.keptAt(null, null).kept, isNull);
  });

  test('ways to unsubscribe are the same if all of them is', () {
    final address = Uri.https('example.org', '/out');
    UnsubscribeByMail mail(String subject) =>
        UnsubscribeByMail('out@example.org', subject: subject);
    expect({
      UnsubscribeByClick(address), UnsubscribeByClick(address), //
      UnsubscribeOnPage(address), UnsubscribeOnPage(address),
      mail('a'), mail('a'), mail('b'),
    }, hasLength(4));
    MailSubscription ended(int year) =>
        MailSubscription('1', ended: DateTime(year));
    expect({ended(2026), ended(2026), ended(2027)}, hasLength(2));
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
