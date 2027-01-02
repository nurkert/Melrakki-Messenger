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

  test('one that takes too long to find is none', () async {
    final mails = [
      // Long enough that it cannot be done in no time.
      for (var i = 0; i < 200; i++)
        latin1.encode(mail(i, server: 'mx.example.com', above: 100)),
    ];
    expect(await proposeServer(mails, 'imap.example.com'), isNotNull);
    expect(
      await proposeServer(mails, 'imap.example.com', limit: Duration.zero),
      isNull,
    );
  });

  test(
    'an error while it is sought is no answer, and not that of the caller',
    () async {
      // Further down than any name may stand.
      expect(
        await of([
          for (var i = 0; i < 20; i++) mail(i, server: 'mx', above: 101),
        ]),
        isNull,
      );
    },
  );

  group('as large providers write it', () {
    /// Everything above the words of the sender, for the mail [i].
    Future<ServerProposal?> headed(
      String Function(int i) top,
      String host, {
      String forged = '',
    }) => of([
      for (var i = 0; i < 20; i++)
        '${top(i)}${i == 3 ? forged : ''}'
            'From: a@shop$i.org\r\nSubject: $i\r\n\r\n',
    ], host);

    // Its own lines first, and a seal with a copy of what it has found.
    String sealed(int i) =>
        'Delivered-To: bert@example.com\r\n'
        'Received: by 2002:a05:1 with SMTP id a$i;\r\n'
        '        Tue, 1 Dec 2026 03:00:01 -0800 (PST)\r\n'
        'X-Received: by 2002:a17:2 with SMTP id b$i;\r\n'
        '        Tue, 1 Dec 2026 03:00:01 -0800 (PST)\r\n'
        'ARC-Seal: i=1; a=rsa-sha256; d=google.com; b=YQ==\r\n'
        'ARC-Authentication-Results: i=1; mx.google.com;\r\n'
        '       dkim=pass header.i=@shop$i.org\r\n'
        'Return-Path: <a@shop$i.org>\r\n'
        'Received: from out.shop$i.org by mx.google.com with ESMTPS id c$i\r\n'
        'Received-SPF: pass (google.com: sender is permitted)\r\n'
        'Authentication-Results: mx.google.com;\r\n'
        '       dkim=pass header.i=@shop$i.org header.s=a header.b="ab/c+d==";\r\n'
        '       spf=pass (google.com: ok) smtp.mailfrom=a@shop$i.org;\r\n'
        '       dmarc=pass (p=REJECT sp=REJECT dis=NONE) header.from=shop$i.org'
        '\r\n';

    test('behind its own lines, under another name of the provider', () async {
      final found = await headed(sealed, 'imap.gmail.com');
      expect(found!.server, TrustedServer('mx.google.com', receivedAbove: 2));
      expect(found.isOfProvider, isTrue);
      // The same name elsewhere is a stranger's.
      final other = await headed(sealed, 'imap.example.com');
      expect(other!.isOfProvider, isFalse);
    });

    test('with forged ones among them', () async {
      const says = 'dmarc=pass header.from=shop3.org\r\n';
      Future<ServerProposal?> forged(String name) => headed(
        sealed,
        'imap.gmail.com',
        forged: 'Received: x\r\nAuthentication-Results: $name; $says',
      );
      // A server that leaves its name in confirms what anybody has written.
      expect(await forged('mx.google.com'), isNull);
      expect(await forged('MX.Google.Com'), isNull);
      // Another name does no harm: only the topmost counts.
      expect((await forged('mx.example.net'))!.server.name, 'mx.google.com');
    });

    test('directly on top, with a small name', () async {
      final found = await headed(
        (i) =>
            'Return-Path: <a@shop$i.org>\r\n'
            'Authentication-Results: example.net; dkim=pass header.i=@shop$i.org\r\n'
            'Received: from out.shop$i.org ([192.0.2.1]) by mx.example.net\r\n',
        'imap.example.net',
      );
      expect(found!.server, TrustedServer('example.net'));
      expect(found.isOfProvider, isTrue);
    });

    test('in one header for each check: the topmost alone proves nothing, so '
        'nobody is asked', () async {
      expect(
        await headed(
          (i) =>
              'Received: from a by b\r\n'
              'Authentication-Results: bimi.example.net; bimi=skipped\r\n'
              'Authentication-Results: dmarc.example.net; '
              'dmarc=pass header.from=shop$i.org\r\n'
              'Authentication-Results: dkim.example.net; '
              'dkim=pass header.d=shop$i.org\r\n',
          'imap.example.net',
        ),
        isNull,
      );
    });

    test('without a name, or with one for each of its machines: nobody is '
        'asked', () async {
      expect(
        await headed(
          (i) =>
              'Received: from a by b\r\n'
              'Authentication-Results: spf=pass (sender IP is 192.0.2.1)\r\n'
              ' smtp.mailfrom=shop$i.org; dkim=pass header.d=shop$i.org;'
              'dmarc=pass action=none header.from=shop$i.org\r\n',
          'imap.example.net',
        ),
        isNull,
      );
      expect(
        await headed(
          (i) =>
              'Received: from a by b\r\n'
              'Authentication-Results: mta$i.example.net; '
              'dkim=pass header.d=shop$i.org\r\n',
          'imap.example.net',
        ),
        isNull,
      );
    });

    test('a name with words in it is none', () async {
      for (final name in ['"press yes now"', '"${'a' * 300}"', '-mx-']) {
        expect(
          await headed(
            (i) =>
                'Authentication-Results: $name; dkim=pass header.d=a.org\r\n',
            'imap.example.net',
          ),
          isNull,
          reason: name,
        );
      }
    });
  });

  test('whose name it is', () {
    for (final (name, host, isSo) in [
      ('mx.example.com', 'imap.example.com', true),
      ('example.com', 'imap.example.com', true),
      ('mx.example.com.example.net', 'imap.example.com', false),
      ('mx.examp1e.com', 'imap.example.com', false),
      ('mx.google.com', 'imap.gmail.com', true),
      ('mx.google.com', 'imap.gmx.net', false),
      ('mx.google.com.example.net', 'imap.gmail.com', false),
      ('localhost', 'localhost', false),
    ]) {
      expect(isOfProvider(name, host), isSo, reason: '$name at $host');
    }
  });
}
