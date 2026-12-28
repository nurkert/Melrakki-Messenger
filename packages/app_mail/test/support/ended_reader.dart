// SPDX-License-Identifier: AGPL-3.0-or-later
/// Started by reader_test.dart. Ends isolates in the middle of their work, prints
/// by how much the memory has grown, and comes to its last line only if Dart
/// itself has survived that.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/mail_reader.dart' show readApart;
import 'package:app_mail/src/content/run_apart.dart';
import 'package:app_mail/src/sender/examine.dart';
import 'package:app_mail_native/app_mail_native.dart'
    show NativeMail, NativeRoom;

import 'signed.dart';

const _size = 8000000;

/// Always holds the mail, and most of the time an answer of the same size.
ReadMail _readAgain(Uint8List raw) {
  final bytes = NativeMail(raw);
  while (true) {
    bytes.text(0, _size, encoding: 0, charset: '', longest: _size);
  }
}

/// An answer comes before its isolate is gone, and on a busy computer long before.
Future<void> _allGone() async {
  while (NativeRoom.open > 0) {
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
}

Future<int> _after(int times) async {
  final raw = Uint8List(_size)..fillRange(0, _size, 0x41);
  for (var i = 0; i < times; i++) {
    await readApart(raw, _readAgain, Duration(milliseconds: 10 + i % 23));
    await _allGone();
  }
  return ProcessInfo.currentRss;
}

Future<void> main() async {
  // Ended while they begin: with a finalizer on them, Dart 3.14.2 crashed within
  // the first 1000, in 9 of 10 runs.
  final small = utf8.encode('Subject: Hi\n\nText\n');
  for (var i = 0; i < 5000; i++) {
    await readMail(small, limit: Duration.zero);
  }
  // And at any other place.
  await Future.wait([
    for (var i = 0; i < 2000; i++)
      readMail(small, limit: Duration(microseconds: i * 10)),
  ]);
  // The same for the check of the sender, once with its key.
  final signed = latin1.encode(signedMails['good']!);
  if (examine(signed, isWhole: true) is! NeedsKeys) throw StateError('no key');
  Finding check(Uint8List raw) => examine(
    raw,
    isWhole: true,
    keys: {
      's2048._domainkey.example.org.': foundTxt([signedKeys['s2048']!]),
    },
  );
  for (var i = 0; i < 5000; i++) {
    await runApart(signed, check, Duration.zero);
  }
  await Future.wait([
    for (var i = 0; i < 2000; i++)
      runApart(signed, check, Duration(microseconds: i * 10)),
  ]);
  // And for the reading view, which asks for domains and for how they look.
  final page = utf8.encode(
    'Content-Type: text/html\n\n'
    '${[for (var i = 0; i < 40; i++) '<a href="https://a$i.example/">www.b$i.com</a>'].join()}',
  );
  const known = ['bank.com', 'lantern.example'];
  if ((await viewMail(page, knownDomains: known)).view == null) {
    throw StateError('no view');
  }
  // It begins two isolates each time, one for the plain text alone.
  for (var i = 0; i < 700; i++) {
    await viewMail(page, knownDomains: known, limit: Duration.zero);
  }
  await Future.wait([
    for (var i = 0; i < 500; i++)
      viewMail(
        page,
        knownDomains: known,
        limit: Duration(microseconds: i * 10),
      ),
  ]);
  await _allGone();
  final before = await _after(5);
  stdout
    ..writeln(await _after(80) - before)
    ..writeln('done');
}
