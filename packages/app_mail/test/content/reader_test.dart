// SPDX-License-Identifier: AGPL-3.0-or-later
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:app_mail/app_mail.dart';
import 'package:app_mail/src/content/mail_reader.dart' show readApart;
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
    const short = Duration(milliseconds: 100);
    expect(await readApart(raw, _neverEnds, short), isNull);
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
      (await readMail(
        raw,
        limit: short,
        read: _neverEnds,
      ) as SourceOnly).reason,
      SourceReason.tookTooLong,
    );
    final large = Uint8List(ContentLimits.mail + 1);
    expect((await readMail(large) as SourceOnly).reason, SourceReason.tooMuch);
  });

  /// In a process of its own: other tests need memory as well.
  test('an isolate that is ended leaves nothing behind', () async {
    final result = await Process.run(Platform.resolvedExecutable, [
      'run',
      'test/support/ended_reader.dart',
    ]);
    expect(result.exitCode, 0, reason: '${result.stderr}');
    final [grown, end, ...] = '${result.stdout}'.split('\n');
    expect(end, 'done');
    // One answer for each of them would be 640 MB. What Dart keeps for itself
    // changes by up to 140 MB.
    expect(int.parse(grown), lessThan(320000000));
    // Many thousand isolates take their time where much else runs.
  }, timeout: const Timeout(Duration(minutes: 5)));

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

/// Whatever the load, it cannot be done before the limit. It ends when its
/// isolate is ended.
ReadMail _neverEnds(Uint8List raw) {
  while (true) {}
}

ReadMail _fail(Uint8List raw) => throw FormatException(utf8.decode(raw));
