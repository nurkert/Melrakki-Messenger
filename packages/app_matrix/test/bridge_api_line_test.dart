// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:app_bridges/app_bridges.dart';
import 'package:app_matrix/app_matrix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';

/// Real connections to servers on this computer that behave badly.
void main() {
  late HttpServer server;
  late BridgeApiLine line;
  final requests =
      <({String method, String? token, String? type, String body})>[];
  Future<void> Function(HttpRequest request) answer = (_) async {};

  setUp(() async {
    // A client for the whole of flutter_test would answer everything with 400.
    HttpOverrides.global = null;
    requests.clear();
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      requests.add((
        method: request.method,
        token: request.headers.value('authorization'),
        type: request.headers.value('content-type'),
        body: await utf8.decodeStream(request),
      ));
      try {
        await answer(request);
      } on IOException {
        // The line has given up.
      }
    });
    line = BridgeApiLine(allowLoopback: true);
  });
  tearDown(() async {
    line.close();
    await server.close(force: true);
  });

  ApiRequest request({
    ApiMethod method = ApiMethod.get,
    String? address,
    Secret? body,
    Duration limit = const Duration(seconds: 5),
    int maxBytes = 1000,
    Future<void>? ended,
  }) => ApiRequest(
    method: method,
    address: Uri.parse(address ?? 'http://127.0.0.1:${server.port}/x'),
    token: const Secret('openid:invented'),
    body: body,
    limit: limit,
    maxBytes: maxBytes,
    ended: ended,
  );

  Matcher breaks({required bool isSent, bool isTimeout = false}) => throwsA(
    isA<ApiLineBroken>()
        .having((broken) => broken.isSent, 'isSent', isSent)
        .having((broken) => broken.isTimeout, 'isTimeout', isTimeout),
  );

  test('sends what it is given and returns every answer', () async {
    answer = (request) async {
      request.response
        ..statusCode = 404
        ..write('{"errcode":"M_NOT_FOUND"}');
      await request.response.close();
    };
    final reply = await line.send(
      request(method: ApiMethod.post, body: const Secret('{"a":"ä"}')),
    );
    expect(reply.status, 404);
    expect(reply.body, '{"errcode":"M_NOT_FOUND"}');
    await line.send(request(method: ApiMethod.post));
    await line.send(request());
    expect(requests.map((one) => one.method), ['POST', 'POST', 'GET']);
    expect(requests.map((one) => one.body), ['{"a":"ä"}', '{}', '']);
    expect(requests.map((one) => one.token).toSet(), {
      'Bearer openid:invented',
    });
    expect(requests.first.type, 'application/json');
  });

  test('never follows a redirect, wherever it leads', () async {
    final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => other.close(force: true));
    var visits = 0;
    other.listen((request) {
      visits++;
      unawaited(request.response.close());
    });
    for (final status in [301, 302, 303, 307, 308]) {
      answer = (request) async {
        request.response
          ..statusCode = status
          ..headers.set('location', 'http://127.0.0.1:${other.port}/x');
        await request.response.close();
      };
      for (final method in ApiMethod.values) {
        final reply = await line.send(request(method: method));
        expect(reply.status, status);
      }
    }
    expect(visits, 0);
  });

  test('sends nothing without encryption', () async {
    final strict = BridgeApiLine();
    addTearDown(strict.close);
    for (final address in [
      'http://127.0.0.1:${server.port}/x',
      'http://bridges.example.org/x',
    ]) {
      await expectLater(
        strict.send(request(address: address)),
        breaks(isSent: false),
      );
    }
    await expectLater(
      line.send(request(address: 'http://192.0.2.1/x')),
      breaks(isSent: false),
    );
    expect(requests, isEmpty);
  });

  test('a certificate that nobody has signed is no encryption', () async {
    final folder = Directory.systemTemp.createTempSync('certificate-');
    addTearDown(() => folder.deleteSync(recursive: true));
    final made = await Process.run('openssl', [
      ...'req -x509 -newkey rsa:2048 -nodes -days 1 -subj /CN=127.0.0.1'.split(
        ' ',
      ),
      ...['-keyout', '${folder.path}/key', '-out', '${folder.path}/crt'],
    ]);
    expect(made.exitCode, 0);
    final secure = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      SecurityContext()
        ..useCertificateChain('${folder.path}/crt')
        ..usePrivateKey('${folder.path}/key'),
    );
    addTearDown(() => secure.close(force: true));
    var visits = 0;
    secure.listen((_) => visits++, onError: (_) {});
    await expectLater(
      line.send(request(address: 'https://127.0.0.1:${secure.port}/x')),
      breaks(isSent: false),
    );
    expect(visits, 0);
  });

  test('a server that is not there has got nothing', () async {
    final port = server.port;
    await server.close(force: true);
    await expectLater(
      line.send(request(address: 'http://127.0.0.1:$port/x')),
      breaks(isSent: false),
    );
  });

  test('a connection that ends can have brought it there', () async {
    answer = (request) async {
      (await request.response.detachSocket(writeHeaders: false)).destroy();
    };
    await expectLater(
      line.send(request(method: ApiMethod.post)),
      breaks(isSent: true),
    );
  });

  test('a network that is lost on the way can have brought it there', () async {
    // The same number is said of a new connection and of an open one.
    for (final number in [51, 65, 101, 113, 10051, 10065]) {
      final broken = BridgeApiLine(
        inner: MockClient(
          (_) => throw SocketException(
            'No route to host',
            osError: OSError('No route to host', number),
          ),
        ),
        allowLoopback: true,
      );
      await expectLater(broken.send(request()), breaks(isSent: true));
      broken.close();
    }
  });

  test('silence, a trickle and a flood have an end', () async {
    answer = (_) => Completer<void>().future;
    const short = Duration(milliseconds: 300);
    await expectLater(
      line.send(request(limit: short)),
      breaks(isSent: true, isTimeout: true),
    );
    answer = (request) async {
      request.response.bufferOutput = false;
      for (var i = 0; i < 100; i++) {
        request.response.write(' ');
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    };
    await expectLater(
      line.send(request(limit: short)),
      breaks(isSent: true, isTimeout: true),
    );
    answer = (request) async {
      request.response.bufferOutput = false;
      for (var i = 0; i < 1000; i++) {
        request.response.write('x' * 1000);
        await request.response.flush();
      }
      await request.response.close();
    };
    await expectLater(line.send(request()), breaks(isSent: true));
    // Small on the way, and big once it is unpacked.
    answer = (request) async {
      request.response.headers.set('content-encoding', 'gzip');
      request.response.add(gzip.encode(List.filled(5000000, 32)));
      await request.response.close();
    };
    await expectLater(line.send(request()), breaks(isSent: true));
  });

  test('what nobody waits for any more is given up', () async {
    final arrived = Completer<void>();
    answer = (_) {
      arrived.complete();
      return Completer<void>().future;
    };
    final ended = Completer<void>();
    final sending = expectLater(
      line.send(request(ended: ended.future)),
      breaks(isSent: true),
    );
    await arrived.future;
    ended.complete();
    await sending;
  });

  test('closing gives up everything', () async {
    final arrived = Completer<void>();
    answer = (_) {
      arrived.complete();
      return Completer<void>().future;
    };
    final sending = expectLater(line.send(request()), breaks(isSent: true));
    await arrived.future;
    line.close();
    await sending;
    await expectLater(line.send(request()), breaks(isSent: false));
    line.close();
  });
}
