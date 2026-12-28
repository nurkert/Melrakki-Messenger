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
import 'package:app_mail_native/app_mail_native.dart'
    show NativeMail, NativeRoom;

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
  await _allGone();
  final before = await _after(5);
  stdout
    ..writeln(await _after(80) - before)
    ..writeln('done');
}
