// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/web/logo_finder.dart' show iconsOf;
import 'package:test/test.dart';

import '../corpus/corpus.dart' show png;

const _shop = 'example.net';

void main() {
  test('the icons of a page, the best first', () {
    expect(
      iconsOf('''
<html><head>
<link rel="stylesheet" href="/a.css">
<link rel="icon" href="/16.png" sizes="16x16">
<link rel="shortcut icon" href="/old.ico">
<link rel="icon" type="image/svg+xml" href="/drawing">
<link rel="icon" href="/drawing.svg?v=2">
<link rel="icon" href="data:image/png;base64,AAAA">
<link rel="icon" href="/any.png">
<link rel="ICON" href="/192.png" sizes="96x96 192x192">
<link rel="apple-touch-icon" href="/touch-120.png" sizes="120x120">
<link rel="apple-touch-icon" href="/touch-180.png" sizes="180x180">
<link rel="mask-icon" href="/mask.png">
</head><body><link rel="apple-touch-icon" href="/later.png"></body></html>'''),
      ['/touch-180.png', '/touch-120.png', '/192.png', '/any.png'],
    );
    expect(iconsOf('<base href="/static/"><link rel="icon" href="a.png">'), [
      '/static/a.png',
    ]);
    expect(iconsOf(''), isEmpty);
    expect(iconsOf('no page at all \u0000 <<<'), isEmpty);
  });

  group('a website', () {
    late Directory folder;
    late HttpServer server;
    late SecurityContext trust;
    late Future<void> Function(HttpRequest request) answer;
    final asked = <String>[];
    final headers = <String>{};
    final drawn = <List<int>>[];

    setUpAll(() async {
      folder = Directory.systemTemp.createTempSync('logos-');
      final made = await Process.run('openssl', [
        'req', '-x509', '-newkey', 'ec', '-pkeyopt', //
        'ec_paramgen_curve:prime256v1', '-nodes', '-days', '2',
        '-keyout', '${folder.path}/key.pem', '-out', '${folder.path}/cert.pem',
        '-subj', '/CN=$_shop',
        '-addext',
        'subjectAltName=DNS:$_shop,DNS:*.$_shop,DNS:example.com',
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
        asked.add('${request.headers.host}${request.uri}');
        request.headers.forEach((name, _) => headers.add(name));
        try {
          await answer(request);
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
    setUp(() {
      asked.clear();
      headers.clear();
      drawn.clear();
    });

    LogoFinder finder({
      bool Function(Uint8List)? mayAsk,
      bool draws = true,
      Duration time = const Duration(seconds: 20),
    }) => LogoFinder(
      WebPictures(
        trust: trust,
        lookup: (_) async => [InternetAddress.loopbackIPv4],
        mayAsk: mayAsk ?? (_) => true,
        port: server.port,
        time: time,
      ),
      (file) async {
        drawn.add(file);
        return draws ? file : null;
      },
      port: server.port,
    );

    void html(HttpRequest request, String text) {
      request.response.headers.contentType = ContentType.html;
      request.response.add(utf8.encode(text));
    }

    void picture(HttpRequest request, [List<int>? bytes]) {
      request.response.headers.contentType = ContentType('image', 'png');
      request.response.add(bytes ?? png);
    }

    void none(HttpRequest request) =>
        request.response.statusCode = HttpStatus.notFound;

    /// The front page, and a picture everywhere else.
    void page(String text) =>
        answer = (request) async =>
            request.uri.path == '/' ? html(request, text) : picture(request);

    test('gives its icon, and learns nothing about who asks', () async {
      page('<link rel="apple-touch-icon" href="/touch.png">');
      expect(await finder().find(_shop), png);
      expect(asked, ['$_shop/', '$_shop/touch.png']);
      expect(headers, {'host', 'accept', 'connection'});
    });

    test('is asked with www if the domain itself has nothing', () async {
      answer = (request) async =>
          switch ((request.headers.host, request.uri.path)) {
            ('www.$_shop', '/') => html(request, '<link rel=icon href=/a.png>'),
            ('www.$_shop', '/a.png') => picture(request),
            _ => none(request),
          };
      expect(await finder().find(_shop), png);
      expect(asked, ['$_shop/', 'www.$_shop/', 'www.$_shop/a.png']);
    });

    test('that names no icon is asked at the usual place', () async {
      page('<title>Lantern</title>');
      expect(await finder().find(_shop), png);
      expect(asked.last, '$_shop/apple-touch-icon.png');
    });

    test('lends no icon from another house', () async {
      final port = server.port;
      answer = (request) async => switch (request.uri.path) {
        '/' => html(
          request,
          '<link rel="apple-touch-icon" href="https://example.com:$port/a">'
          '<link rel="icon" href="https://$_shop.example.com:$port/b">'
          '<link rel="icon" href="http://$_shop/c">'
          '<link rel="icon" href="https://img.$_shop:$port/d">',
        ),
        _ => picture(request),
      };
      expect(await finder().find(_shop), png);
      expect(asked, ['$_shop/', 'img.$_shop/d']);

      // Nor by passing on, at the page or at the icon.
      asked.clear();
      answer = (request) async => request.response
        ..statusCode = 302
        ..headers.set('location', 'https://example.com:$port/');
      expect(await finder().find(_shop), isNull);
      expect(asked.where((one) => one.startsWith('other')), isEmpty);
    });

    test('that passes on without end is left', () async {
      answer = (request) async => request.response
        ..statusCode = 302
        ..headers.set('location', '${request.uri.path}x');
      expect(await finder().find(_shop), isNull);
      expect(
        asked.length,
        lessThanOrEqualTo(4 * (WebPictureLimits.redirects + 1)),
      );
    });

    test('of any size is read at its beginning only', () async {
      answer = (request) async {
        if (request.uri.path != '/') return picture(request);
        html(request, '<link rel="icon" href="/a.png">');
        final more = List.filled(64 * 1024, 0x20);
        for (var i = 0; i < 64; i++) {
          request.response.add(more);
          await request.response.flush();
        }
      };
      expect(await finder().find(_shop), png);
      expect(asked.last, '$_shop/a.png');

      // A page that only costs time has no icon.
      page('${'<b>' * 50000}<link rel="icon" href="/a.png">');
      await finder().find(_shop);
      expect(asked.last, '$_shop/apple-touch-icon.png');
    });

    test('sends no picture that is too large or none at all', () async {
      answer = (request) async => switch (request.uri.path) {
        '/' => html(
          request,
          '<link rel="icon" href="/large"><link rel="icon" href="/svg">'
          '<link rel="icon" href="/page"><link rel="icon" href="/gone">'
          '<link rel="icon" href="/fifth">',
        ),
        '/large' => picture(request, Uint8List(LogoLimits.picture + 1)),
        '/svg' =>
          request.response
            ..headers.contentType = ContentType('image', 'svg+xml')
            ..write('<svg/>'),
        '/page' => html(request, 'no'),
        _ => none(request),
      };
      expect(await finder().find(_shop), isNull);
      expect(drawn, isEmpty);
      expect(asked, isNot(contains('$_shop/fifth')));
    });

    test('goes on with the next icon if one cannot be drawn', () async {
      page('<link rel=icon href=/a.png><link rel=icon href=/b.png>');
      expect(await finder(draws: false).find(_shop), isNull);
      // The two named ones, that for phones and the old one of browsers.
      expect(drawn, hasLength(4));
    });

    test('within the network is never asked', () async {
      page('<link rel="icon" href="/a.png">');
      await expectLater(
        finder(mayAsk: (_) => false).find(_shop),
        throwsA(
          isA<WebPictureFailure>().having((f) => f.isSilent, 'silent', isTrue),
        ),
      );
      // Only what belongs to somebody is a domain with a logo.
      expect(await finder().find('www.$_shop'), isNull);
      expect(await finder().find('co.uk'), isNull);
      expect(asked, isEmpty);
    });

    test('that says nothing is silent, and closing ends it', () async {
      answer = (_) => Future<void>.delayed(const Duration(seconds: 3));
      await expectLater(
        finder(time: const Duration(milliseconds: 200)).find(_shop),
        throwsA(isA<WebPictureFailure>()),
      );
      final closed = finder()..close();
      asked.clear();
      await expectLater(closed.find(_shop), throwsA(isA<WebPictureFailure>()));
      expect(asked, isEmpty);
    });
  });
}
