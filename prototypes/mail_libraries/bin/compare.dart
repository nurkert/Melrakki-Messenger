// SPDX-License-Identifier: AGPL-3.0-or-later
// Libraries beside each other. By hand: dart run bin/compare.dart <folder>, which holds
// public_suffix_list.dat, IdnaTestV2.txt and charsets.json (test/data/make_charsets.py).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:charset/charset.dart' as other;
import 'package:enough_mail/enough_mail.dart';
// ignore: implementation_imports
import 'package:enough_mail/src/private/util/mail_address_parser.dart';
import 'package:mail_libraries_prototype/addresses.dart';
import 'package:mail_libraries_prototype/checks.dart';
import 'package:public_suffix/public_suffix.dart';
import 'package:punycoder/punycoder.dart';

T? attempt<T>(T? Function() act) {
  try {
    return act();
  } on Object {
    return null;
  }
}

void suffixes(String list) {
  final rules = SuffixRules.fromString(list);
  var right = 0, all = 0;
  final wrong = <String>[];
  for (final line in File('test/data/test_psl.txt').readAsLinesSync()) {
    final found = RegExp(r"^checkPublicSuffix\('([^']*)', (?:'([^']*)'|null)\);").firstMatch(line);
    if (found == null || found[1]!.startsWith('.')) continue;
    all++;
    final got = attempt(() => PublicSuffix(urlString: 'https://${found[1]}', suffixRules: rules).domain);
    got == found[2] ? right++ : wrong.add('${found[1]}: $got');
  }
  print('public_suffix 3.0.0: $right of $all; $wrong');
}

String _plain(String text) => text.replaceAllMapped(RegExp(r'\\u([0-9A-F]{4})|\\x\{([0-9A-F]+)\}'),
    (m) => String.fromCharCode(int.parse(m[1] ?? m[2]!, radix: 16)));

void domains(List<String> lines) {
  var all = 0, native = 0, dart = 0, dartLoose = 0;
  final wrong = <String>[];
  for (final line in lines) {
    final parts = line.split('#').first.split(';').map((p) => p.trim()).toList();
    if (parts.length < 7) continue;
    final source = _plain(parts[0] == '""' ? '' : parts[0]);
    // Lone halves of a character cannot come out of decoded bytes.
    if (source.runes.any((r) => r >= 0xd800 && r < 0xe000)) continue;
    final unicode = parts[1].isEmpty ? source : _plain(parts[1] == '""' ? '' : parts[1]);
    final ascii = parts[3].isEmpty ? unicode : _plain(parts[3] == '""' ? '' : parts[3]);
    final status = parts[4].isEmpty ? parts[2] : parts[4];
    final bad = status.isNotEmpty && status != '[]';
    all++;
    final ours = checkDomain(source).ascii;
    (bad ? ours == null : ours == ascii) ? native++ : wrong.add('$source -> $ours, not ${bad ? status : ascii}');
    final theirs = attempt(() => domainToAscii(source));
    if (bad ? theirs == null : theirs == ascii) dart++;
    if (!bad && theirs != ascii) dartLoose++;
  }
  print('idna (Rust): $native of $all right; ${wrong.take(8)}');
  print('punycoder 0.3.0: $dart of $all right, $dartLoose good names converted wrongly or refused');
}

void charsets(Map<String, dynamic> table) {
  print('| Character set | characters | wrong in encoding_rs | enough_mail 3.0.0 | charset 2.0.1 |\n|---|---|---|---|---|');
  table.forEach((name, pairs) {
    final codec = other.Charset.getByName(name);
    final all = (pairs as List).cast<List<dynamic>>();
    final end = name.startsWith('utf-16') ? (name.endsWith('be') ? [0, 10] : [10, 0]) : [10];
    final bytes = BytesBuilder();
    for (final [hex as String, _] in all) {
      bytes
        ..add([for (var i = 0; i < hex.length; i += 2) int.parse(hex.substring(i, i + 2), radix: 16)])
        ..add(end);
    }
    final text = bytes.takeBytes();
    int wrong(String? got) {
      final lines = (got ?? '').split('\n');
      var count = 0;
      for (var i = 0; i < all.length; i++) {
        if (i >= lines.length || lines[i] != all[i][1]) count++;
      }
      return count;
    }

    final mail = MimeMessage.parseFromText('Content-Type: text/plain; charset=$name\r\n'
        'Content-Transfer-Encoding: base64\r\n\r\n${base64.encode(text)}\r\n');
    print('| $name | ${all.length} | ${wrong(decodeText(name, text))} | ${wrong(attempt(mail.decodeTextPlainPart))} '
        '| ${codec == null ? 'unknown' : wrong(attempt(() => codec.decode(text)))} |');
  });
}

/// Mails that are made to cost much: time, and how much memory the process has at most.
void mails() {
  String nested(int depth) => 'From: a@example.org\r\n${[
        for (var i = 0; i < depth; i++) 'Content-Type: multipart/mixed; boundary="b$i"\r\n\r\n--b$i\r\n'
      ].join()}Content-Type: text/plain\r\n\r\nhello\r\n';
  final hostile = {
    'multiparts 40 deep': nested(40),
    'multiparts 10,000 deep': nested(10000),
    'mails in mails 10,000 deep': '${'Content-Type: message/rfc822\r\n\r\n' * 10000}hello',
    '200,000 parts': 'Content-Type: multipart/mixed; boundary=b\r\n\r\n${'--b\r\n\r\nx\r\n' * 200000}--b--\r\n',
    '1,000,000 headers': '${'X: y\r\n' * 1000000}\r\nhello',
    'a header of 10 MB': 'Subject: ${'a ' * 5000000}\r\n\r\nhello',
    '100,000 encoded words': 'Subject: ${'=?utf-8?q?a?= ' * 100000}\r\n\r\nhello',
    '100,000 addresses': 'From: ${'"a" <a@example.org>, ' * 100000}\r\n\r\nhello',
    '100,000 open quotes': 'From: ${'"<' * 100000}\r\n\r\nhello',
  };
  print('| Mail | MB | enough_mail 3.0.0, ms | mail-parser 1.0.4, ms |\n|---|---|---|---|');
  hostile.forEach((name, mail) {
    final bytes = utf8.encode(mail);
    final clock = Stopwatch()..start();
    String first;
    try {
      final read = MimeMessage.parseFromData(bytes)
        ..from
        ..decodeSubject()
        ..decodeTextPlainPart();
      first = '${clock.elapsedMilliseconds}, ${read.allPartsFlat.length} parts';
    } on Object catch (error) {
      first = '${clock.elapsedMilliseconds}, ${error.runtimeType}';
    }
    clock.reset();
    String second;
    try {
      final read = readMail(bytes);
      second = '${clock.elapsedMilliseconds}, ${read?['parts']} parts';
    } on Object catch (error) {
      second = '${clock.elapsedMilliseconds}, ${error.runtimeType}';
    }
    print('| $name | ${(bytes.length / 1e6).toStringAsFixed(1)} | $first | $second |');
  });
}

void main(List<String> arguments) {
  final folder = arguments.single;
  suffixes(File('$folder/public_suffix_list.dat').readAsStringSync());
  domains(File('$folder/IdnaTestV2.txt').readAsLinesSync());
  var right = 0;
  addressFields.forEach((field, expected) {
    final got = attempt(() => [for (final a in MailAddressParser.parseEmailAddresses(field)) (a.personalName, a.email)]);
    if ('$got' == '$expected') {
      right++;
    } else {
      print('address ${jsonEncode(field)}: $got, not $expected');
    }
  });
  print('addresses with enough_mail 3.0.0: $right of ${addressFields.length}');
  right = 0;
  addressFields.forEach((field, expected) {
    final got = [
      for (final [name as String?, address as String?] in (readMail(utf8.encode('From: $field\r\n\r\nx'))!['from'] as List).cast<List<dynamic>>())
        (name, address ?? '')
    ];
    if ('$got' == '$expected') {
      right++;
    } else {
      print('address ${jsonEncode(field)}: $got, not $expected');
    }
  });
  print('addresses with mail-parser 1.0.4: $right of ${addressFields.length}');
  mails();
  charsets(jsonDecode(File('$folder/charsets.json').readAsStringSync()) as Map<String, dynamic>);
}
