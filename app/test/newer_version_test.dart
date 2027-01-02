// SPDX-License-Identifier: AGPL-3.0-or-later
//
// What GitHub is asked, and what is taken from its answer. A server of our own
// stands for it.
import 'dart:convert';
import 'dart:io';

import 'package:app/src/about/newer_version.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> release(
  String tag, {
  bool isDraft = false,
  bool hasFiles = true,
}) => {
  'tag_name': tag,
  'draft': isDraft,
  'assets': [if (hasFiles) <String, Object?>{}],
};

void main() {
  late HttpServer server;
  late List<HttpRequest> asked;

  /// What the server does with a request.
  late void Function(HttpRequest request) answer;

  setUp(() async {
    // The one of the tests refuses every request.
    HttpOverrides.global = null;
    asked = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      asked.add(request);
      answer(request);
      await request.response.close();
    });
  });
  tearDown(() => server.close(force: true));

  late Uri releases;
  setUp(() => releases = Uri.http('127.0.0.1:${server.port}', '/releases'));
  Future<String?> look() => NewerVersion(api: releases).newest();

  test('the question names nobody and no version', () async {
    answer = (r) => r.response.write(jsonEncode([release('v0.2.0')]));
    expect(await look(), '0.2.0');
    final request = asked.single;
    expect(request.method, 'GET');
    expect(request.contentLength, lessThanOrEqualTo(0));
    final sent = <String, String>{};
    request.headers.forEach((name, values) => sent[name] = values.join());
    expect(sent.keys, {'accept', 'accept-encoding', 'host', 'user-agent'});
    expect(sent['user-agent'], 'look-for-newer-version');
  });

  test('a way on is taken only at the same place', () async {
    answer = (r) => r.uri.path == '/releases'
        ? (r.response
            ..statusCode = 301
            ..headers.set('location', '/repositories/1/releases'))
        : r.response.write(jsonEncode([release('v0.2.0')]));
    expect(await look(), '0.2.0');
    expect(asked, hasLength(2));

    asked.clear();
    answer = (r) => r.response
      ..statusCode = 302
      ..headers.set('location', 'http://localhost:${server.port}/other');
    await expectLater(look(), throwsA(isA<NotLooked>()));
    expect(asked, hasLength(1));

    asked.clear();
    answer = (r) => r.response
      ..statusCode = 302
      ..headers.set('location', '/releases');
    await expectLater(look(), throwsA(isA<NotLooked>()));
    expect(asked, hasLength(3));
  });

  test('whatever else comes is no answer', () async {
    for (final said in <void Function(HttpResponse)>[
      (r) => r.statusCode = 403,
      (r) => r.statusCode = 404,
      (r) => r.write('no list'),
      (r) => r.write('{}'),
      (r) => r.write('[{"tag_name": 1}]'),
      (r) => r.add([0xff, 0xfe]),
      (r) => r.write(' ' * (5 * 1000 * 1000)),
    ]) {
      answer = (r) => said(r.response);
      await expectLater(look(), throwsA(isA<NotLooked>()));
    }
    await server.close(force: true);
    await expectLater(look(), throwsA(isA<NotLooked>()));
  });

  test('the highest version counts, whatever the order', () {
    String? newest(List<Object?> all) => NewerVersion.newestIn(all);
    expect(newest([]), isNull);
    expect(
      newest([release('v0.9.1'), release('v0.10.0'), release('v0.0.12')]),
      '0.10.0',
    );
    // What is not one of our tags, and what nobody has published.
    expect(
      newest([
        release('v0.1.0'),
        release('v9.0.0', isDraft: true),
        release('v9.0.0-beta'),
        release('v09.0.0'),
        release('9.0.0'),
        release('v9.0.0/../../evil'),
        release('v9.0.0\nx'),
      ]),
      '0.1.0',
    );
    // An early preview is another app. Each hears of its own kind only.
    final both = [release('preview-v0.3.0'), release('v0.0.1')];
    expect(newest(both), '0.0.1');
    expect(NewerVersion.newestIn(both, line: 'preview-v'), '0.3.0');
    expect(NewerVersion.newestIn([both.last], line: 'preview-v'), isNull);
    // Taken back: no older one stands in for it.
    expect(
      newest([release('v0.1.0'), release('v0.2.0', hasFiles: false)]),
      isNull,
    );
  });

  test('compares numbers, not letters', () {
    expect(NewerVersion.isNewer('0.10.0', than: '0.9.9'), isTrue);
    expect(NewerVersion.isNewer('1.0.0', than: '0.99.99'), isTrue);
    expect(NewerVersion.isNewer('0.1.0', than: '0.1.0'), isFalse);
    expect(NewerVersion.isNewer('0.0.9', than: '0.1.0'), isFalse);
  });

  test('only a repository at GitHub can be asked', () {
    expect(
      '${NewerVersion.questionFor('https://github.com/someone/something')}',
      'https://api.github.com/repos/someone/something/releases?per_page=20',
    );
    for (final other in [
      'http://github.com/someone/something',
      'https://example.org/someone/something',
      'https://github.com/someone',
      'https://github.com/someone/something/tree',
    ]) {
      expect(NewerVersion.questionFor(other), isNull, reason: other);
    }
  });
}
