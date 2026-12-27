// SPDX-License-Identifier: AGPL-3.0-or-later
/// What large and costly mails cost, and how long the isolate that asks stands
/// still meanwhile. Alone on the computer:
///
/// ```sh
/// dart test benchmark/content_test.dart
/// ```
///
/// For the memory each mail needs a process of its own: `ONLY=3`.
// ignore_for_file: avoid_print
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:test/test.dart';

const _size = 25 * 1000 * 1000;

Uint8List _filled(String start, String Function(int) again, [String end = '']) {
  final bytes = BytesBuilder(copy: false)..add(utf8.encode(start));
  for (var i = 0; bytes.length < _size; i++) {
    bytes.add(utf8.encode(again(i)));
  }
  bytes.add(utf8.encode(end));
  return bytes.takeBytes();
}

String _file(int size) =>
    '${base64.encode(List.generate(57, (i) => i * 7 % 256))}\r\n' *
    (size ~/ 78);

final _mails = <(String, Uint8List Function())>[
  (
    'a text and three files',
    () => utf8.encode(
      'From: a@example.org\r\nContent-Type: multipart/mixed; boundary=b\r\n\r\n'
      '--b\r\nContent-Type: text/html\r\n\r\n<p>Hi</p>\r\n'
      '${[for (var i = 0; i < 3; i++) '--b\r\nContent-Type: a/b; name=$i.bin\r\nContent-Transfer-Encoding: base64\r\n\r\n${_file(_size ~/ 3)}'].join()}'
      '--b--\r\n',
    ),
  ),
  ('one text', () => _filled('A: b\r\n\r\n', (i) => 'Line $i of a text\r\n')),
  ('quotes', () => _filled('A: b\r\n\r\n', (i) => '${'>' * (i % 9)} a:\r\n')),
  (
    'flowed',
    () => _filled(
      'Content-Type: text/plain; format=flowed\r\n\r\n',
      (i) => '${'>' * (i % 9)}a \r\n',
    ),
  ),
  (
    'dashes that look like a mail passed on',
    () => _filled('A: b\r\n\r\n', (i) => '---${' ' * 90}\r\na: \r\n'),
  ),
  (
    'HTML that names pictures',
    () => _filled('Content-Type: text/html\r\n\r\n', (i) => 'cid:$i '),
  ),
  (
    'HTML with half a character set',
    () => _filled('Content-Type: text/html\r\n\r\n', (i) => '<meta charset  '),
  ),
  ('headers', () => _filled('', (i) => 'X-$i: ${'y' * 60}\r\n', '\r\n')),
  (
    'people',
    () => _filled('From: ', (i) => 'P <p$i@example.org>,\r\n ', '\r\n\r\n'),
  ),
  ('quotes in a name', () => _filled('From: ', (i) => '"', '\r\n\r\n')),
  ('references', () => _filled('References: ', (i) => '<$i@b> ', '\r\n\r\n')),
  (
    'parts',
    () => _filled(
      'Content-Type: multipart/mixed; boundary=b\r\n\r\n',
      (i) => '--b\r\nContent-Type: text/html\r\n\r\n${'cid:x ' * 2300}\r\n',
      '--b--',
    ),
  ),
  (
    'lines of dashes',
    () => _filled('A: b\r\n\r\n', (i) => '${'-' * 999}x\r\n'),
  ),
  ('spaces', () => _filled('A: b\r\n\r\n', (i) => ' ' * 1000)),
  ('many From', () => _filled('', (i) => 'From: "a" <a@b>, <c@d>\r\n', '\r\n')),
  (
    'many small From, 100 KB only',
    () => utf8.encode(
      '${[for (var i = 0; i < 1990; i++) 'From: a$i@example.org, b$i@example.org\r\n'].join()}\r\n',
    ),
  ),
  (
    'HTML with broken names of a picture',
    () => _filled(
      'Content-Type: multipart/related; boundary=b\r\n\r\n'
      '--b\r\nContent-Type: image/png\r\nContent-ID: <x@y>\r\n\r\nx\r\n'
      '--b\r\nContent-Type: text/html\r\n\r\n',
      (i) => 'cid:% ',
    ),
  ),
  (
    'one From again and again',
    () => _filled('From: ', (i) => 'a@b,', '\r\n\r\n'),
  ),
  (
    'names of files',
    () => _filled(
      'Content-Type: multipart/mixed; boundary=b\r\n\r\n',
      (i) =>
          '--b\r\nContent-Type: a/b; name="${'.pdf . ' * 550}"\r\n\r\n${'x' * 10000}\r\n',
      '--b--',
    ),
  ),
  ('NUL', () => _filled('A: b\r\n\r\n', (i) => '\u0000' * 1000)),
];

void main() {
  final only = int.tryParse(Platform.environment['ONLY'] ?? '');
  test('mails of 25 MB, most of them', () async {
    for (final (index, (name, make)) in _mails.indexed) {
      if (only != null && only != index) continue;
      final raw = make();
      // The first one loads the library.
      await readMail(utf8.encode('A: b\r\n\r\nx'));
      final before = ProcessInfo.currentRss;
      var most = before;
      var longest = Duration.zero;
      var last = Duration.zero;
      final watch = Stopwatch()..start();
      var isDone = false;
      // Messages to itself: the longest time between two is a pause.
      unawaited(() async {
        while (!isDone) {
          await Future<void>.delayed(Duration.zero);
          final now = watch.elapsed;
          if (now - last > longest) longest = now - last;
          last = now;
          most = max(most, ProcessInfo.currentRss);
        }
      }());
      final read = await readMail(raw);
      final taken = watch.elapsed;
      isDone = true;
      print(
        '${'$index'.padLeft(2)} ${name.padRight(40)} ${taken.inMilliseconds} ms, '
        'pause ${longest.inMilliseconds} ms, '
        '${(most - before) ~/ 1000000} MB more, '
        '${read is SourceOnly ? 'source: ${read.reason.name}' : 'read'}',
      );
      expect(taken, lessThan(const Duration(seconds: 1)), reason: name);
    }
  }, timeout: const Timeout(Duration(minutes: 5)));
}
