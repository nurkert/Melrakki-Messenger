// SPDX-License-Identifier: AGPL-3.0-or-later
/// Started by reader_test.dart. Prints by how much the memory grows while 40
/// isolates are ended in the middle of their work.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/mail_reader.dart' show readApart;
import 'package:app_mail_native/app_mail_native.dart' show NativeMail;

const _size = 8000000;

/// Always holds the mail, and most of the time an answer of the same size.
ReadMail _readAgain(Uint8List raw) {
  final bytes = NativeMail(raw);
  while (true) {
    bytes.text(0, _size, encoding: 0, charset: '', longest: _size);
  }
}

Future<int> _after(int times) async {
  final raw = Uint8List(_size)..fillRange(0, _size, 0x41);
  for (var i = 0; i < times; i++) {
    await readApart(raw, _readAgain, Duration(milliseconds: 40 + i % 23));
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  return ProcessInfo.currentRss;
}

Future<void> main() async {
  final before = await _after(5);
  stdout.writeln(await _after(40) - before);
}
