// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_mail/src/unsubscribe/one_click.dart';
import 'package:app_mail/src/web/open_web.dart';
import 'package:test/test.dart';

const _host = 'news.lantern.example';

void main() {
  late Directory folder;
  late HttpServer server;
  late SecurityContext trust;
  late OneClick click;
  final asked = <({HttpRequest request, String body})>[];
  final names = <String>[];
  late FutureOr<void> Function(HttpResponse answer) answers;

  setUpAll(() async {
    folder = Directory.systemTemp.createTempSync('one-click-');
    final made = await Process.run('openssl', [
      'req', '-x509', '-newkey', 'ec', '-pkeyopt', //
      'ec_paramgen_curve:prime256v1', '-nodes', '-days', '2',
      '-keyout', '${folder.path}/key.pem', '-out', '${folder.path}/cert.pem',
      '-subj', '/CN=$_host', '-addext', 'subjectAltName=DNS:$_host', //
      // The check of macOS wants it.
      '-addext', 'extendedKeyUsage=serverAuth',
    ]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    trust = SecurityContext()
      ..setTrustedCertificates('${folder.path}/cert.pem');
    server = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      SecurityContext()
        ..useCertificateChain('${folder.path}/cert.pem')
        ..usePrivateKey('${folder.path}/key.pem'),
    );
    server.listen((request) async {
      try {
        asked.add((request: request, body: await utf8.decodeStream(request)));
        await answers(request.response);
        await request.response.close();
      } on Object {
        // Whoever asked has gone.
      }
    });
  });
  tearDownAll(() async {
    await server.close(force: true);
    folder.deleteSync(recursive: true);
  });

  OneClick clickTo({
    bool mayAsk = true,
    bool isTrusted = true,
    int? port,
    Duration time = const Duration(seconds: 20),
  }) => OneClick(
    time: time,
    web: mayAsk
        ? OpenWeb(
            trust: isTrusted ? trust : null,
            lookup: (name) async {
              names.add(name);
              return [InternetAddress.loopbackIPv4];
            },
            mayAsk: (_) => true,
            port: port ?? server.port,
          )
        : OpenWeb(
            trust: trust,
            lookup: (_) async => [InternetAddress.loopbackIPv4],
            port: server.port,
          ),
  );

  setUp(() {
    asked.clear();
    names.clear();
    answers = (_) {};
    click = clickTo();
  });

  Uri at(String path, {String host = _host}) =>
      Uri.parse('https://$host:${server.port}$path');

  test('sends what the standard says, and nothing about the user', () async {
    answers = (answer) => answer.headers.set('set-cookie', 'id=1');
    final address = at('/u?id=7#part').replace(userInfo: 'ada:secret');
    expect(await click.send(address), OneClickEnd.done);
    final (:request, :body) = asked.single;
    expect(
      (request.method, '${request.uri}', body),
      ('POST', '/u?id=7', 'List-Unsubscribe=One-Click'),
    );
    final headers = <String, String>{};
    request.headers.forEach((name, values) => headers[name] = values.join());
    expect(headers, {
      'host': '$_host:${server.port}',
      'content-type': 'application/x-www-form-urlencoded',
      'content-length': '26',
      'connection': 'close',
    });
    // The cookie of the first answer is not sent back.
    await click.send(address);
    expect(asked.last.request.cookies, isEmpty);
  });

  test('only a yes counts, and nobody is sent elsewhere', () async {
    for (final (code, end) in [
      (200, OneClickEnd.done),
      (202, OneClickEnd.done),
      (204, OneClickEnd.done),
      (301, OneClickEnd.refused),
      (302, OneClickEnd.refused),
      (303, OneClickEnd.refused),
      (307, OneClickEnd.refused),
      (308, OneClickEnd.refused),
      (401, OneClickEnd.refused),
      (404, OneClickEnd.refused),
      (500, OneClickEnd.refused),
    ]) {
      asked.clear();
      answers = (answer) {
        answer.statusCode = code;
        if (code ~/ 100 == 3) answer.headers.set('location', '/other');
      };
      expect(await click.send(at('/u')), end, reason: '$code');
      expect(asked, hasLength(1), reason: '$code');
    }
  });

  test('nobody within the network, and nothing without encryption', () async {
    expect(await clickTo(mayAsk: false).send(at('/u')), OneClickEnd.noAnswer);
    expect(await click.send(Uri.parse('http://$_host/u')), OneClickEnd.refused);
    for (final host in ['router.local', 'printer', 'other.lantern.example']) {
      expect(await click.send(at('/u', host: host)), OneClickEnd.noAnswer);
    }
    expect(names, ['other.lantern.example']);
    expect(
      await clickTo(isTrusted: false).send(at('/u')),
      OneClickEnd.noAnswer,
    );
    // Another door than the one that is open to the web.
    expect(await clickTo(port: 443).send(at('/u')), OneClickEnd.noAnswer);
    expect(asked, isEmpty);
  });

  test('a server that never answers is not waited for', () async {
    final gate = Completer<void>();
    answers = (_) => gate.future;
    expect(
      await clickTo(time: const Duration(milliseconds: 400)).send(at('/u')),
      OneClickEnd.noAnswer,
    );
    gate.complete();
  });

  test('a page without an end is not read', () async {
    answers = (answer) async {
      for (var i = 0; i < 2000; i++) {
        answer.add(List.filled(100000, 32));
        await answer.flush();
      }
    };
    expect(await click.send(at('/u')), OneClickEnd.done);
  });
}
