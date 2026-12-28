// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/web/public_address.dart';
import 'package:test/test.dart';

import '../corpus/corpus.dart' show png;

bool _isPublic(String address) =>
    isPublicAddress(InternetAddress(address).rawAddress);

void main() {
  test('only addresses of the open internet', () {
    for (final address in [
      '1.1.1.1', '93.184.215.14', '172.15.0.1', '172.32.0.1', //
      '100.63.0.1', '100.128.0.1', '169.253.0.1', '223.255.255.255',
      // Where a network has only IPv6, everybody else is reached like this.
      '64:ff9b::101:101',
      '2606:4700::1111', '2a00:1450:4001::1', '2001:4860:4860::8888',
    ]) {
      expect(_isPublic(address), isTrue, reason: address);
    }
    for (final address in [
      '0.0.0.0', '10.1.2.3', '100.64.0.1', '127.0.0.1', '127.9.9.9', //
      '169.254.169.254', '172.16.0.1', '172.31.255.255', '192.168.1.1',
      '192.0.0.8', '192.0.2.1', '198.18.0.1', '198.19.0.1', '198.51.100.1',
      '203.0.113.1', '224.0.0.1', '239.1.1.1', '240.0.0.1', '255.255.255.255',
      '::', '::1', 'fe80::1', 'fc00::1', 'fd12::1', 'ff02::1',
      '::ffff:127.0.0.1', '::ffff:192.168.1.1', '::ffff:8.8.8.8',
      '64:ff9b::7f00:1', '64:ff9b::a00:1', '64:ff9b::a9fe:a9fe',
      '64:ff9b:1::808:808', '64:ff9b::1:808:808', '::7f00:1', 'fec0::1',
      '100:0:0:1::1',
      '5f00::1',
      '4000::1',
      '2001:db8::1',
      '2002:7f00:1::1',
      '2001::1',
      '3fff::1', '100::1',
    ]) {
      expect(_isPublic(address), isFalse, reason: address);
    }
    expect(isPublicAddress(Uint8List(0)), isFalse);
    expect(isPublicAddress(Uint8List(8)), isFalse);
  });

  group('a server', () {
    late Directory folder;
    late HttpServer server;
    late WebPictures pictures;
    late SecurityContext trust;
    final asked = <HttpRequest>[];
    final lines = <int>{};
    final names = <String>[];
    late Future<void> Function(HttpRequest) answer;

    setUpAll(() async {
      folder = Directory.systemTemp.createTempSync('pictures-');
      final made = await Process.run('openssl', [
        'req', '-x509', '-newkey', 'ec', '-pkeyopt', //
        'ec_paramgen_curve:prime256v1', '-nodes', '-days', '2',
        '-keyout', '${folder.path}/key.pem', '-out', '${folder.path}/cert.pem',
        '-subj', '/CN=img.lantern.example',
        '-addext', 'subjectAltName=DNS:img.lantern.example', //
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
        asked.add(request);
        lines.add(request.connectionInfo!.remotePort);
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
      lines.clear();
      names.clear();
      answer = (request) async {
        request.response.headers.contentType = ContentType('image', 'png');
        request.response.add(png);
      };
      pictures = WebPictures(
        trust: trust,
        lookup: (name) async {
          names.add(name);
          return [InternetAddress.loopbackIPv4];
        },
        mayAsk: (_) => true,
        port: server.port,
      );
    });

    Uri at(String path, {String host = 'img.lantern.example'}) =>
        Uri.parse('https://$host:${server.port}$path');
    final fails = throwsA(isA<WebPictureFailure>());

    test('gets the picture, and learns nothing about who asks', () async {
      final address = at('/a.png?id=7#part').replace(userInfo: 'ada:secret');
      expect(await pictures.load(address), png);
      final request = asked.single;
      expect('${request.uri}', '/a.png?id=7');
      final headers = <String>{};
      request.headers.forEach((name, _) => headers.add(name));
      expect(
        headers,
        {
          'host',
          'accept',
          'connection',
          'content-length',
        }.intersection(headers),
      );
      expect(headers, {'host', 'accept', 'connection'});
      expect(request.cookies, isEmpty);
      expect(request.headers.value('user-agent'), isNull);
      expect(request.headers.value('accept'), 'image/*');
      // A second one comes over a line of its own, without a cookie.
      answer = (request) async {
        request.response.headers
          ..contentType = ContentType('image', 'png')
          ..set('set-cookie', 'id=1');
        request.response.add(png);
      };
      await pictures.load(at('/b.png'));
      await pictures.load(at('/c.png'));
      expect(asked.last.cookies, isEmpty);
      expect(lines, hasLength(3));
    });

    test('nothing without encryption, and nobody within the network', () async {
      await expectLater(
        pictures.load(Uri.parse('http://img.lantern.example/a.png')),
        fails,
      );
      expect(names, isEmpty);
      // Nothing but the check stands between these and the server of the test.
      final careful = WebPictures(
        trust: trust,
        lookup: (_) async => [InternetAddress.loopbackIPv4],
        port: server.port,
      );
      await expectLater(careful.load(at('/a.png')), fails);
      // One of two is enough to refuse, also if it is not the one to be asked.
      final mixed = WebPictures(
        trust: trust,
        lookup: (_) async => [
          InternetAddress.loopbackIPv4,
          InternetAddress('127.0.0.2'),
        ],
        mayAsk: (address) => address.last == 1,
        port: server.port,
      );
      await expectLater(mixed.load(at('/a.png')), fails);
      expect(asked, isEmpty);
    });

    test('no other door, and no name of the network around', () async {
      final usual = WebPictures(
        trust: trust,
        lookup: (name) async {
          names.add(name);
          return [InternetAddress.loopbackIPv4];
        },
        mayAsk: (_) => true,
      );
      await expectLater(usual.load(at('/a.png')), fails);
      for (final name in [
        'printer', 'router.local', 'a.LOCALHOST', 'nas.home.arpa', //
        'box.lan', 'x.internal', 'abc.onion', 'router.local.',
      ]) {
        await expectLater(
          pictures.load(at('/a.png', host: name)),
          fails,
          reason: name,
        );
      }
      expect(names, isEmpty);
      expect(asked, isEmpty);
    });

    test('an address that leads nowhere is not the end', () async {
      // Nobody listens at another address of this computer, nor at that of IPv6.
      final closed = WebPictures(
        trust: trust,
        lookup: (_) async => [
          InternetAddress('127.0.0.3'),
          InternetAddress.loopbackIPv4,
        ],
        mayAsk: (_) => true,
        port: server.port,
      );
      expect(await closed.load(at('/a.png')), png);
      final nobody = WebPictures(
        trust: trust,
        lookup: (_) async => [InternetAddress.loopbackIPv6],
        mayAsk: (_) => true,
        port: server.port,
      );
      await expectLater(nobody.load(at('/a.png')), fails);
    }, timeout: const Timeout(Duration(minutes: 1)));

    test('servers that say nothing do not use up all connections', () async {
      final silent = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      var taken = 0;
      final open = <Socket>[];
      silent.listen((socket) {
        taken++;
        open.add(socket);
        socket.listen((_) {}, onError: (_) {});
      });
      final patient = WebPictures(
        trust: trust,
        lookup: (_) async => [InternetAddress.loopbackIPv4],
        mayAsk: (_) => true,
        port: silent.port,
        time: const Duration(milliseconds: 150),
      );
      final address = Uri.parse(
        'https://img.lantern.example:${silent.port}/a.png',
      );
      await Future.wait([
        for (var i = 0; i < 40; i++) expectLater(patient.load(address), fails),
      ]);
      // The others were let go before a word was said.
      expect(taken, greaterThan(WebPictureLimits.silent));
      expect(patient.beginning, WebPictureLimits.silent);
      for (final socket in open) {
        socket.destroy();
      }
      while (patient.beginning > 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await silent.close();
    });

    test('a certificate for another name counts as none', () async {
      await expectLater(
        pictures.load(at('/a.png', host: 'other.lantern.example')),
        fails,
      );
      final strict = WebPictures(
        lookup: (_) async => [InternetAddress.loopbackIPv4],
        mayAsk: (_) => true,
        port: server.port,
      );
      await expectLater(strict.load(at('/a.png')), fails);
      expect(asked, isEmpty);
    });

    test('redirects are looked at one by one, and end', () async {
      answer = (request) async {
        final step = int.parse(request.uri.queryParameters['n']!);
        if (step == 0) {
          request.response.headers.contentType = ContentType('image', 'png');
          request.response.add(png);
          return;
        }
        request.response
          ..statusCode = 302
          ..headers.set('location', '/?n=${step - 1}');
      };
      expect(await pictures.load(at('/?n=3')), png);
      expect(asked, hasLength(4));
      await expectLater(pictures.load(at('/?n=4')), fails);

      asked.clear();
      for (final to in [
        'http://img.lantern.example:${server.port}/',
        'file:///etc/passwd',
        'https://other.lantern.example:${server.port}/',
      ]) {
        answer = (request) async {
          request.response
            ..statusCode = 302
            ..headers.set('location', to);
        };
        await expectLater(pictures.load(at('/')), fails, reason: to);
      }
      expect(asked, hasLength(3));
    });

    test('no page, no drawing and nothing that is packed', () async {
      for (final (type, coding) in [
        ('text/html', null),
        ('image/svg+xml', null),
        ('image/png', 'gzip'),
      ]) {
        answer = (request) async {
          request.response.headers.set('content-type', type);
          if (coding != null) {
            request.response.headers.set('content-encoding', coding);
          }
          request.response.add(png);
        };
        await expectLater(pictures.load(at('/')), fails, reason: type);
      }
      answer = (request) async {
        request.response.statusCode = 404;
      };
      await expectLater(pictures.load(at('/')), fails);
    });

    test('too much, said before or not', () async {
      answer = (request) async {
        request.response
          ..headers.contentType = ContentType('image', 'png')
          ..contentLength = WebPictureLimits.bytes + 1;
        await request.response.flush();
      };
      await expectLater(pictures.load(at('/')), fails);
      var sent = 0;
      answer = (request) async {
        request.response.headers.contentType = ContentType('image', 'png');
        final part = Uint8List(1000 * 1000);
        for (var i = 0; i < 40; i++) {
          request.response.add(part);
          await request.response.flush();
          sent++;
        }
      };
      await expectLater(pictures.load(at('/')), fails);
      expect(sent, lessThan(40));
    });

    test('not more than a few at once', () async {
      final gate = Completer<void>();
      var together = 0;
      var most = 0;
      answer = (request) async {
        together++;
        if (together > most) most = together;
        await gate.future;
        together--;
        request.response.headers.contentType = ContentType('image', 'png');
        request.response.add(png);
      };
      final all = [for (var i = 0; i < 12; i++) pictures.load(at('/$i'))];
      while (asked.length < WebPictureLimits.together) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      gate.complete();
      expect(await Future.wait(all), hasLength(12));
      expect(most, lessThanOrEqualTo(WebPictureLimits.together));
    });
  });
}
