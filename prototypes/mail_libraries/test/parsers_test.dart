// SPDX-License-Identifier: AGPL-3.0-or-later
// Reads the same mails with mail-parser and with enough_mail. Needs
// (cd native && cargo build --release --locked) before. DETAILS=1 prints where they differ.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:enough_mail/mime.dart';
import 'package:mail_libraries_prototype/checks.dart';
import 'package:test/test.dart';

import '../../../packages/app_mail/test/corpus/hostile.dart';
import '../../../packages/app_mail/test/corpus/ordinary.dart';
import '../../../packages/app_mail/test/support/random_mails.dart';

typedef Reading = ({String subject, List<String> texts, List<String> names, int leaves});

String plain(String? text) => (text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();

Reading withMailParser(Uint8List raw) {
  final mail = readMail(raw)!;
  final leaves = (mail['leaves'] as List).cast<List<dynamic>>();
  return (
    subject: plain(mail['subject'] as String?),
    texts: [for (final leaf in leaves) if (leaf[0] != null) plain(leaf[0] as String)],
    names: [for (final leaf in leaves) if (leaf[1] != null) plain(leaf[1] as String)],
    leaves: leaves.length,
  );
}

Reading withEnoughMail(Uint8List raw) {
  final texts = <String>[], names = <String>[];
  var leaves = 0;
  void walk(MimePart part) {
    final parts = part.parts ?? const <MimePart>[];
    if (part.mediaType.isMultipart && parts.isNotEmpty) return parts.forEach(walk);
    if (part.mediaType.isMessage) return;
    leaves++;
    if (part.mediaType.isText) texts.add(plain(part.decodeContentText()));
    final name = part.decodeFileName();
    if (name != null) names.add(plain(name));
  }

  final mail = MimeMessage.parseFromData(raw);
  walk(mail);
  return (subject: plain(mail.decodeSubject()), texts: texts, names: names, leaves: leaves);
}

/// An honest mail as programs write it, and what stands in it.
(Uint8List, Reading) honest(int seed) {
  final random = Random(seed);
  T one<T>(List<T> all) => all[random.nextInt(all.length)];
  String words() => [for (var i = 1 + random.nextInt(30); i > 0; i--) one(['Grüße', 'an', 'alle', 'Größe', 'x=1', '€5', 'Привет', '你好', '--', '>a', '\u{1F98A}'])].join(' ');
  String lines(List<int> data) => base64.encode(data).replaceAllMapped(RegExp('.{76}'), (m) => '${m[0]}\r\n');
  String quoted(String text) => [for (final byte in utf8.encode(text)) '=${byte.toRadixString(16).toUpperCase().padLeft(2, '0')}']
      .join()
      .replaceAllMapped(RegExp('(?:=..){24}'), (m) => '${m[0]}=\r\n');
  final texts = <String>[], names = <String>[];
  var leaves = 0;
  String leaf() {
    leaves++;
    if (random.nextInt(3) == 0) {
      final name = '${one(['Rechnung', 'Grüße', 'a b'])}$leaves.pdf';
      names.add(name);
      final written = one([
        'filename="=?utf-8?B?${base64.encode(utf8.encode(name))}?="',
        "filename*=utf-8''${Uri.encodeComponent(name)}",
      ]);
      return 'Content-Type: application/pdf\r\nContent-Disposition: attachment; $written\r\nContent-Transfer-Encoding: base64\r\n\r\n${lines(utf8.encode(words()))}';
    }
    final text = words();
    texts.add(plain(text));
    final type = 'Content-Type: text/${one(['plain', 'html'])}; charset=${one(['utf-8', '"UTF-8"'])}';
    return switch (random.nextInt(3)) {
      0 => '$type\r\nContent-Transfer-Encoding: base64\r\n\r\n${lines(utf8.encode(text))}',
      1 => '$type\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n${quoted(text)}',
      _ => '$type\r\nContent-Transfer-Encoding: 8bit\r\n\r\n$text',
    };
  }

  String part(int depth) {
    if (depth > 3 || random.nextInt(3) == 0) return leaf();
    final border = '=_$seed.$depth.${random.nextInt(1000)}';
    final parts = [for (var i = 1 + random.nextInt(4); i > 0; i--) '--$border\r\n${part(depth + 1)}\r\n'];
    return 'Content-Type: multipart/${one(['mixed', 'alternative', 'related'])};\r\n boundary="$border"\r\n\r\n${parts.join()}--$border--\r\n';
  }

  final subject = words();
  final body = part(0);
  final encoded = [
    for (final rune in subject.runes.toList().slices(10)) '=?utf-8?B?${base64.encode(utf8.encode(String.fromCharCodes(rune)))}?='
  ].join('\r\n ');
  final raw = utf8.encode('From: A <a@example.org>\r\nSubject: $encoded\r\nMIME-Version: 1.0\r\n$body\r\n');
  return (raw, (subject: plain(subject), texts: texts, names: names, leaves: leaves));
}

extension on List<int> {
  Iterable<List<int>> slices(int size) sync* {
    for (var i = 0; i < length; i += size) {
      yield sublist(i, min(length, i + size));
    }
  }
}

/// Which of the four are the same.
List<bool> same(Reading a, Reading b) => [
      a.subject == b.subject,
      '${a.texts}' == '${b.texts}',
      '${a.names}' == '${b.names}',
      a.leaves == b.leaves,
    ];

void main() {
  final details = Platform.environment['DETAILS'] == '1';

  void count(String what, Iterable<(String, Reading, Reading)> all) {
    final equal = [0, 0, 0, 0];
    var number = 0, whole = 0;
    for (final (name, a, b) in all) {
      number++;
      final result = same(a, b);
      for (var i = 0; i < 4; i++) {
        if (result[i]) equal[i]++;
      }
      if (!result.contains(false)) {
        whole++;
      } else if (details) {
        print('$name\n  $a\n  $b');
      }
    }
    print('$what: $whole of $number the same; subject ${equal[0]}, texts ${equal[1]}, names ${equal[2]}, parts ${equal[3]}');
  }

  test('both read honest mails as they were written', () {
    final all = [for (var seed = 0; seed < 3000; seed++) honest(seed)];
    count('mail-parser', [for (final (i, (raw, meant)) in all.indexed) ('$i', meant, withMailParser(raw))]);
    count('enough_mail', [for (final (i, (raw, meant)) in all.indexed) ('$i', meant, withEnoughMail(raw))]);
    for (final (raw, meant) in all) {
      expect(same(meant, withMailParser(raw)), everyElement(isTrue));
    }
  });

  test('the corpus and damaged mails', () {
    Reading careful(Uint8List raw) {
      try {
        return withEnoughMail(raw);
      } on Object catch (e) {
        return (subject: 'fails: ${e.runtimeType}', texts: [], names: [], leaves: -1);
      }
    }

    count('corpus', [
      for (final mail in [...ordinary, ...hostile])
        if (!mail.fallback) (mail.name, withMailParser(mail.raw), careful(mail.raw)),
    ]);
    count('at random', [
      for (var seed = 0; seed < 3000; seed++) ('$seed', withMailParser(randomMail(seed)), careful(randomMail(seed))),
    ]);
  });
}
