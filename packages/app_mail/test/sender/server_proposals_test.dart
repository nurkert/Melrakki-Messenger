// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';

import 'package:app_mail/src/sender/server_proposals.dart';
import 'package:app_mail/src/store/mail_values.dart';
import 'package:test/test.dart';

void main() {
  /// [above] `Received` stand over the header of [server].
  String mail(int i, {String? server, int above = 0, String more = ''}) =>
      '${'Received: x\r\n' * above}'
      '${server == null ? '' : 'Authentication-Results: $server; dkim=none\r\n'}'
      'Received: y\r\n$more'
      'From: a@sender$i.example.net.shop$i.org\r\n\r\n';

  Future<ServerProposal?> of(
    List<String> mails, [
    String host = 'imap.example.com',
  ]) => proposeServer([for (final one in mails) latin1.encode(one)], host);

  test('the server that marks the mails is proposed', () async {
    final found = await of([
      for (var i = 0; i < 20; i++) mail(i, server: 'MX.example.com', above: 1),
    ]);
    expect(found!.server, TrustedServer('mx.example.com', receivedAbove: 1));
    expect((found.seen, found.mails, found.isOfProvider), (20, 20, true));
    final other = await of([
      for (var i = 0; i < 20; i++) mail(i, server: 'mx.example.com'),
    ], 'imap.example.net');
    expect(other!.isOfProvider, isFalse);
  });

  test('not on the word of a few mails or of one sender', () async {
    expect(await of([]), isNull);
    expect(
      await of([for (var i = 0; i < 9; i++) mail(i, server: 'mx')]),
      isNull,
    );
    expect(
      await of([for (var i = 0; i < 99; i++) mail(i % 4, server: 'mx')]),
      isNull,
    );
  });

  test('a server that leaves mails out, or a name in, is not', () async {
    final marked = [for (var i = 0; i < 20; i++) mail(i, server: 'mx')];
    expect(await of([...marked, mail(1), mail(2)]), isNotNull);
    expect(await of([...marked, mail(1), mail(2), mail(3)]), isNull);
    expect(
      await of([
        ...marked,
        mail(
          1,
          server: 'mx',
          more: 'Authentication-Results: mx; dkim=pass\r\n',
        ),
      ]),
      isNull,
    );
  });

  test('forged headers further down do not move the place', () async {
    final found = await of([
      for (var i = 0; i < 20; i++) mail(i, server: 'mx.example.com', above: 1),
      for (var i = 0; i < 100; i++) mail(i, server: 'mx.example.com', above: 3),
    ]);
    expect(found!.server.receivedAbove, 1);
  });

  test('what cannot be read is left out', () async {
    expect(
      await of(['', '\u0000', 'Authentication-Results: (\r\n\r\n']),
      isNull,
    );
  });
}
