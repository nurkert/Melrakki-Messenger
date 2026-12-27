// SPDX-License-Identifier: AGPL-3.0-or-later
/// Started by reader_test.dart, which looks at what comes out.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/mail_reader.dart' show readApart;

import 'random_mails.dart';

ReadMail _fail(Uint8List raw) =>
    throw FormatException(String.fromCharCodes(raw));

Future<void> main() async {
  for (var seed = 0; seed < 300; seed++) {
    final raw = randomMail(seed, word: 'ZEBRA');
    final read = await readMail(raw);
    if (read is MailContent) {
      for (final file in read.files.take(2)) {
        try {
          await openMail(raw, file, depth: 1);
        } on Object catch (e) {
          stdout.writeln('$e');
        }
      }
    }
    await readHeads([raw, Uint8List(0)]);
  }
  // A fault of ours, with an error that has words of the mail.
  try {
    await readApart(randomMail(1, word: 'ZEBRA'), _fail, ContentLimits.time);
  } on Object catch (e) {
    stdout.writeln('$e');
  }
  stdout.writeln('done');
}
