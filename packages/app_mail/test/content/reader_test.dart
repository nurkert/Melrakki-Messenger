// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/mail_reader.dart' show readApart;
import 'package:app_mail_native/app_mail_native.dart' show NativeMail;
import 'package:test/test.dart';

import '../support/reading.dart';

void main() {
  test('a mail is read on another isolate', () async {
    final read = await readMail(mailOf('Subject: Hi\n\nText\n'));
    expect(read.head!.subject, 'Hi');
    expect(textOf(read as MailContent), 'Text\n');
    final here = Isolate.current.debugName;
    String? there;
    final port = ReceivePort()..listen((name) => there = name as String?);
    await readApart(
      Uint8List(0),
      _tellWhere(port.sendPort),
      ContentLimits.time,
    );
    await pumpEventQueue();
    port.close();
    expect(there, isNotNull);
    expect(there, isNot(here));
  });

  test('files are decoded from their place', () async {
    final raw = mailOf(
      'Content-Type: multipart/mixed; boundary=b\n\n--b\n'
      'Content-Type: a/b\nContent-Transfer-Encoding: base64\n\nAAEC\nAwQ=\n--b\n'
      'Content-Type: a/b\nContent-Transfer-Encoding: quoted-printable\n\na=3D=\nb\n--b\n'
      'Content-Type: a/b\n\na=3D\n--b--\n',
    );
    final files = (await readMail(raw) as MailContent).files;
    expect(await readFile(raw, files[0]), [0, 1, 2, 3, 4]);
    expect(utf8.decode(await readFile(raw, files[1])), 'a=b');
    expect(utf8.decode(await readFile(raw, files[2])), 'a=3D');
    expect(files[0].decodedSize, inInclusiveRange(5, 8));
  });

  test('a mail within a mail, also an encoded one, up to a depth', () async {
    String wrap(String mail, int i) {
      final encoded = i.isEven;
      return 'Subject: Outer $i\nContent-Type: message/rfc822\n'
          '${encoded ? 'Content-Transfer-Encoding: base64\n\n${base64.encode(mailOf(mail))}' : '\n$mail'}';
    }

    var mail = 'Subject: Inner\n\nText';
    for (var i = 0; i < 7; i++) {
      mail = wrap(mail, i);
    }
    var raw = mailOf(mail);
    var content = await readMail(raw) as MailContent;
    for (var depth = 1; depth <= ContentLimits.mails; depth++) {
      expect(content.head.subject, 'Outer ${7 - depth}');
      final file = content.files.single;
      expect(file.kind, FileKind.mail);
      final opened = await openMail(raw, file, depth: depth);
      raw = opened.raw;
      content = opened.mail as MailContent;
    }
    final last = await openMail(
      raw,
      content.files.single,
      depth: ContentLimits.mails + 1,
    );
    expect((last.mail as SourceOnly).reason, SourceReason.tooMuch);
    expect(last.raw, isNotEmpty);
  });

  test('whatever goes wrong, an answer comes', () async {
    final raw = mailOf('Subject: SECRET\n\nx');
    expect(
      await readApart(raw, _sleep, const Duration(milliseconds: 100)),
      isNull,
    );
    final printed = <String>[];
    await runZoned(
      () => expectLater(
        readApart(raw, _fail, ContentLimits.time),
        throwsA(predicate((e) => !'$e'.contains('SECRET'))),
      ),
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => printed.add(line),
      ),
    );
    expect(printed, isEmpty);
    expect(
      (await readMail(raw, limit: Duration.zero) as SourceOnly).reason,
      SourceReason.tookTooLong,
    );
    final large = Uint8List(ContentLimits.mail + 1);
    expect((await readMail(large) as SourceOnly).reason, SourceReason.tooMuch);
  });

  test('an isolate that is ended leaves nothing behind', () async {
    final raw = Uint8List(8000000)..fillRange(0, 8000000, 65);
    Future<int> after(int times) async {
      for (var i = 0; i < times; i++) {
        // Ended while it holds the mail, or an answer of the same size.
        await readApart(raw, _readAgain, Duration(milliseconds: 40 + i % 23));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      return ProcessInfo.currentRss;
    }

    final before = await after(5);
    // One for each of them would be 320 MB.
    expect(await after(40) - before, lessThan(160000000));
  });

  /// Runs a program that reads a hostile mail with a marker in every place, and
  /// looks at all it wrote.
  test('no word of a mail is printed', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'test/support/silent_reader.dart',
    ]);
    expect(result.exitCode, 0);
    expect('${result.stdout}', contains('done'));
    expect('${result.stdout}${result.stderr}', isNot(contains('ZEBRA')));
  });
}

ReadMail Function(Uint8List) _tellWhere(SendPort port) => (raw) {
  port.send(Isolate.current.debugName ?? 'without a name');
  return const SourceOnly(SourceReason.failed);
};

ReadMail _sleep(Uint8List raw) {
  sleep(const Duration(seconds: 1));
  return const SourceOnly(SourceReason.failed);
}

ReadMail _readAgain(Uint8List raw) {
  final bytes = NativeMail(raw);
  while (true) {
    bytes.text(0, raw.length, encoding: 0, charset: '', longest: raw.length);
  }
}

ReadMail _fail(Uint8List raw) => throw FormatException(utf8.decode(raw));
