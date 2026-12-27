// SPDX-License-Identifier: AGPL-3.0-or-later
/// Mails at random. Each can be made again:
///
/// ```sh
/// SEED=17 ROUNDS=1 dart test test/content/random_test.dart
/// ROUNDS=200000 dart test test/content/random_test.dart
/// ```
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/body_reader.dart';
import 'package:test/test.dart';

import '../support/random_mails.dart';

int _number(String name, int otherwise) =>
    int.tryParse(Platform.environment[name] ?? '') ?? otherwise;

void main() {
  test('every mail gets an answer that holds together', () {
    final first = _number('SEED', 0);
    final rounds = _number('ROUNDS', 5000);
    var read = 0;
    var slowest = Duration.zero;
    final watch = Stopwatch();
    for (var seed = first; seed < first + rounds; seed++) {
      final raw = randomMail(seed);
      watch
        ..reset()
        ..start();
      final ReadMail mail;
      try {
        mail = readContent(raw);
      } on Object catch (e) {
        fail('seed $seed: $e');
      }
      if (watch.elapsed > slowest) slowest = watch.elapsed;
      if (mail is SourceOnly) {
        expect(mail.reason, isNot(SourceReason.failed), reason: 'seed $seed');
        continue;
      }
      read++;
      _check(raw, mail as MailContent, 'seed $seed');
    }
    // ignore: avoid_print
    print('$read of $rounds mails read, slowest ${slowest.inMilliseconds} ms');
    if (rounds > 100) expect(read, greaterThan(rounds ~/ 2));
    expect(slowest, lessThan(const Duration(seconds: 20)));
  }, timeout: const Timeout(Duration(hours: 2)));
}

void _check(Uint8List raw, MailContent mail, String reason) {
  for (final header in mail.head.headers) {
    expect(header.bytesIn(raw), isNotEmpty, reason: reason);
  }
  final sender = mail.head.sender;
  if (sender != null) {
    expect(sender.isValid, isTrue, reason: reason);
    expect(mail.head.from, hasLength(1), reason: reason);
  }
  final paths = <String>{};
  for (final file in mail.files) {
    expect(file.start, lessThanOrEqualTo(file.end), reason: reason);
    expect(file.end, lessThanOrEqualTo(raw.length), reason: reason);
    expect(paths.add(file.path), isTrue, reason: reason);
    expect(file.name, isNot(matches(r'[/\\\u0000-\u001F]')), reason: reason);
    expect(file.name, isNot(startsWith('.')), reason: reason);
  }
  for (final part in mail.body) {
    if (part is! TextPart) continue;
    expect(part.text, isNot(matches('[\u0000\r]')), reason: reason);
    var last = 0;
    for (final mark in part.marks) {
      expect(mark.start, greaterThanOrEqualTo(last), reason: '$reason, $mark');
      expect(mark.end, greaterThan(mark.start), reason: '$reason, $mark');
      last = mark.end;
    }
    expect(last, lessThanOrEqualTo(part.text.length), reason: reason);
  }
  if (mail.body.isEmpty && mail.files.isEmpty) {
    // Then the sender wrote nothing: no word is anywhere in the texts.
    expect(mail.seal, isNull, reason: reason);
    expect(mail.plain?.trim() ?? '', isEmpty, reason: reason);
  }
}
