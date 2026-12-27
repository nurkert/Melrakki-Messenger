// SPDX-License-Identifier: AGPL-3.0-or-later
// Needs (cd native && cargo build --release --locked) before.
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:enough_mail/enough_mail.dart' show MimeMessage;
import 'package:mail_libraries_prototype/addresses.dart';
import 'package:mail_libraries_prototype/checks.dart';
import 'package:test/test.dart';

/// The example of RFC 8463, A.2 and A.3: one Ed25519 and one RSA signature.
const rfc8463Keys = {
  'brisbane._domainkey.football.example.com.': ['v=DKIM1; k=ed25519; p=11qYAYKxCrfVS/7TyWQHOg7hcvPapiMlrwIaaPcHURo='],
  'test._domainkey.football.example.com.': [
    'v=DKIM1; k=rsa; p=MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDkHlOQoBTzWRiGs5V6NpP3idY6Wk08a5qhdR6wy5bdOKb2jLQiY/J16JYi0Qvx/b'
        'yYzCNb3W91y3FutACDfzwQ/BC/e/8uBsCR+yz1Lxj+PL6lHvqMKrM3rG4hstT5QjvHO9PzoxZyVYLzBfO2EeC3Ip3G+2kryOTIKT+l/K4w3QIDAQAB'
  ],
};
final rfc8463 = r'''
DKIM-Signature: v=1; a=ed25519-sha256; c=relaxed/relaxed;
 d=football.example.com; i=@football.example.com;
 q=dns/txt; s=brisbane; t=1528637909; h=from : to :
 subject : date : message-id : from : subject : date;
 bh=2jUSOH9NhtVGCQWNr9BrIAPreKQjO6Sn7XIkfJVOzv8=;
 b=/gCrinpcQOoIfuHNQIbq4pgh9kyIK3AQUdt9OdqQehSwhEIug4D11Bus
 Fa3bT3FY5OsU7ZbnKELq+eXdp1Q1Dw==
DKIM-Signature: v=1; a=rsa-sha256; c=relaxed/relaxed;
 d=football.example.com; i=@football.example.com;
 q=dns/txt; s=test; t=1528637909; h=from : to : subject :
 date : message-id : from : subject : date;
 bh=2jUSOH9NhtVGCQWNr9BrIAPreKQjO6Sn7XIkfJVOzv8=;
 b=F45dVWDfMbQDGHJFlXUNB2HKfbCeLRyhDXgFpEL8GwpsRe0IeIixNTe3
 DhCVlUrSjV4BwcVcOF6+FF3Zo9Rpo1tFOeS9mPYQTnGdaSGsgeefOsk2Jz
 dA+L10TeYt9BgDfQNZtKdN1WO//KgIqXP7OdEFE4LjFYNcUxZQ4FADY+8=
From: Joe SixPack <joe@football.example.com>
To: Suzie Q <suzie@shopping.example.net>
Subject: Is dinner ready?
Date: Fri, 11 Jul 2003 21:00:37 -0700 (PDT)
Message-ID: <20030712040037.46341.5F8J@football.example.com>

Hi.

We lost the game.  Are you hungry yet?

Joe.
'''.replaceAll('\n', '\r\n');

/// The example of RFC 6376, A.2, with the key of appendix C.
const rfc6376Keys = {
  'brisbane._domainkey.example.com.': [
    'v=DKIM1; p=MIGfMA0GCSqGSIb3DQEBAQUAA4GNADCBiQKBgQDwIRP/UC3SBsEmGqZ9ZJW3/DkMoGeLnQg1fWn7/zYtIxN2SnFCjxOCKG9v3b4jYfcTNh5ijS'
        'sq631uBItLa7od+v/RtdC2UzJ1lWT947qR+Rcac2gbto/NMqJ0fzfVjH4OuKhitdY9tf6mcwGjaNBcWToIMmPSPDdQPNUYckcQ2QIDAQAB'
  ],
};
final rfc6376 = r'''
DKIM-Signature: v=1; a=rsa-sha256; s=brisbane; d=example.com;
     c=simple/simple; q=dns/txt; i=joe@football.example.com;
     h=Received : From : To : Subject : Date : Message-ID;
     bh=2jUSOH9NhtVGCQWNr9BrIAPreKQjO6Sn7XIkfJVOzv8=;
     b=AuUoFEfDxTDkHlLXSZEpZj79LICEps6eda7W3deTVFOk4yAUoqOB
     4nujc7YopdG5dWLSdNg6xNAZpOPr+kHxt1IrE+NahM6L/LbvaHut
     KVdkLLkpVaVVQPzeRDI009SO2Il5Lu7rDNH6mZckBdrIx0orEtZV
     4bmp/YzhwvcubU4=;
Received: from client1.football.example.com  [192.0.2.1]
     by submitserver.example.com with SUBMISSION;
     Fri, 11 Jul 2003 21:01:54 -0700 (PDT)
From: Joe SixPack <joe@football.example.com>
To: Suzie Q <suzie@shopping.example.net>
Subject: Is dinner ready?
Date: Fri, 11 Jul 2003 21:00:37 -0700 (PDT)
Message-ID: <20030712040037.46341.5F8J@football.example.com>

Hi.

We lost the game.  Are you hungry yet?

Joe.
'''.replaceAll('\n', '\r\n');

List<String> results(String mail, Map<String, List<String>> keys) =>
    [for (final s in checkDkim(utf8.encode(mail), keys).signatures) s.result];

void main() {
  group('DKIM', () {
    test('the examples of the standards', () {
      expect(results(rfc8463, rfc8463Keys), ['pass', 'pass']);
      // The printed standard has two spaces where the signed mail had one, and one space too few
      // before each line that goes on. The hash and the signature show it.
      expect(results(rfc6376, rfc6376Keys), ['neutral']);
      expect(results(rfc6376.replaceFirst('game.  Are', 'game. Are').replaceAll('\n     ', '\n      '), rfc6376Keys), ['pass']);
    });

    test('without a key nothing is asked, and its name comes back', () {
      final checked = checkDkim(utf8.encode(rfc8463), const {});
      expect([for (final s in checked.signatures) s.result], ['no key', 'no key']);
      expect(checked.missing, rfc8463Keys.keys);
    });

    test('mails signed by openssl, right and wrong', () {
      final all = jsonDecode(File('test/data/signed.json').readAsStringSync()) as Map<String, dynamic>;
      final found = {
        for (final MapEntry(key: name, :value) in all.entries)
          name: checkDkim(utf8.encode((value as Map)['mail'] as String), {
            for (final MapEntry(:key, :value) in (value['keys'] as Map<String, dynamic>).entries) key: (value as List).cast<String>()
          }).signatures.single
      };
      found.forEach((name, signature) => print('$name: ${signature.result}, ${signature.why}'));
      expect({for (final MapEntry(:key, :value) in found.entries) if (value.result == 'pass') key},
          {'good', '4096 bits', '1024 bits', 'reports wanted', 'only From signed', 'a subdomain'});
      // Anybody can compute the secret half of such a key.
      expect(found['512 bits']!.result, 'short key');
      expect(found['testing']!.result, 'testing');
      expect(found['good']!.headers, containsAll(['List-Unsubscribe', 'List-Unsubscribe-Post']));
    });

    test('none of 1,000 changed mails passes', () {
      final random = Random(1);
      final start = rfc8463.indexOf('From: ');
      // Letters and signs of what is signed: not the spaces, which may change, nor the names of the headers.
      final places = [
        for (final line in RegExp(r'^(?:[A-Z][A-Za-z-]*: )?(.+)\r\n', multiLine: true).allMatches(rfc8463, start))
          for (var i = line.end - 2 - line[1]!.length; i < line.end - 2; i++)
            if (rfc8463[i] != ' ') i
      ];
      final passed = <String>[];
      for (var i = 0; i < 1000; i++) {
        final at = places[random.nextInt(places.length)];
        String other;
        do {
          other = String.fromCharCode(33 + random.nextInt(94));
        } while (other == rfc8463[at]);
        final changed = rfc8463.replaceRange(at, at + 1, other);
        if (results(changed, rfc8463Keys).contains('pass')) passed.add('$at: ${rfc8463[at]} -> $other');
      }
      expect(passed, isEmpty);
    });

    test('what can be added without breaking a signature', () {
      // A second From is caught, because the example signs that there is none.
      expect(results('From: Evil <evil@example.net>\r\n$rfc8463', rfc8463Keys), everyElement(isNot('pass')));
      // This one is not, so the reader has to refuse more than one From by itself.
      final all = jsonDecode(File('test/data/signed.json').readAsStringSync()) as Map<String, dynamic>;
      final good = all['good'] as Map<String, dynamic>;
      final keys = {for (final MapEntry(:key, :value) in (good['keys'] as Map<String, dynamic>).entries) key: (value as List).cast<String>()};
      for (final from in ['From: Evil <evil@example.net>', 'from : evil@example.net', 'FROM:\r\n evil@example.net']) {
        final checked = checkDkim(utf8.encode('$from\r\n${good['mail']}'), keys);
        expect((checked.signatures.single.result, checked.fromHeaders), ('pass', 2));
      }
      // Nor is a second subject, and everything that is not signed can be another one.
      List<String> open(String mail) {
        final signature = checkDkim(utf8.encode(mail), keys).signatures.single;
        expect(signature.result, 'pass');
        return signature.uncovered;
      }

      expect(open(good['mail'] as String), isEmpty);
      expect(open('Subject: Evil\r\n${good['mail']}'), ['subject']);
      expect(open('Content-Type: text/html\r\nREPLY-TO : evil@example.net\r\n${good['mail']}'), ['reply-to', 'content-type']);
      final only = (all['only From signed'] as Map<String, dynamic>)['mail'] as String;
      expect(open(only.replaceFirst('Subject: Signed', 'Subject: Pay here')), containsAll(['subject', 'to', 'date']));
    });

    test('a key that must not count', () {
      final all = jsonDecode(File('test/data/signed.json').readAsStringSync()) as Map<String, dynamic>;
      final good = all['good'] as Map<String, dynamic>;
      final MapEntry(key: name, :value) = (good['keys'] as Map<String, dynamic>).entries.single;
      final record = (value as List).single as String;
      List<String> withKey(List<String> records) => results(good['mail'] as String, {name: records});
      expect(withKey([record]), ['pass']);
      expect(withKey([record.replaceFirst(RegExp('p=.*'), 'p=')]), isNot(contains('pass')), reason: 'taken back');
      expect(withKey([record.replaceFirst('k=rsa', 'k=ed25519')]), isNot(contains('pass')));
      expect(withKey([record.replaceFirst('v=DKIM1', 'v=DKIM2')]), isNot(contains('pass')));
      expect(withKey(['h=sha1; ${record.replaceFirst('v=DKIM1; ', '')}']), isNot(contains('pass')), reason: 'only for SHA-1');
      expect(withKey(['s=other; ${record.replaceFirst('v=DKIM1; ', '')}']), isNot(contains('pass')), reason: 'not for mail');
      expect(withKey(['h=sha1 : sha256 ; s = email:x; ${record.replaceFirst('v=DKIM1; ', '')}']), ['pass']);
      expect(withKey(['nonsense']), isNot(contains('pass')));
      expect(withKey([]), isNot(contains('pass')));
    });

    test('hostile mails take little time', () {
      final one = rfc8463.substring(rfc8463.indexOf('DKIM', 10), rfc8463.indexOf('From: '));
      final many = {
        '10,000 signatures': one * 10000 + rfc8463,
        '100,000 names in h=': rfc8463.replaceFirst('h=from : to :', 'h=${'from : to : ' * 50000}'),
        '100,000 headers': 'X: y\r\n' * 100000 + rfc8463,
        '25 MB of empty lines': '$rfc8463${'\r\n' * 12500000}x',
        '25 MB in one line': '$rfc8463${'a' * 25000000}',
        'nothing': '',
        'only a header': 'DKIM-Signature:',
      };
      many.forEach((name, mail) {
        final bytes = latin1.encode(mail);
        final clock = Stopwatch()..start();
        final checked = checkDkim(bytes, rfc8463Keys);
        print('$name: ${clock.elapsedMilliseconds} ms, ${checked.signatures.length} signatures');
        expect(clock.elapsed, lessThan(const Duration(seconds: 2)));
      });
      final random = Random(2);
      for (var i = 0; i < 5000; i++) {
        final bytes = latin1.encode(rfc8463);
        for (var j = random.nextInt(20); j >= 0; j--) {
          bytes[random.nextInt(bytes.length)] = random.nextInt(256);
        }
        checkDkim(bytes, rfc8463Keys);
      }
    });
  });

  test('the test file of the Public Suffix List', () {
    final wrong = <String>[];
    var count = 0;
    for (final line in File('test/data/test_psl.txt').readAsLinesSync()) {
      final found = RegExp(r"^checkPublicSuffix\('([^']*)', (?:'([^']*)'|null)\);").firstMatch(line);
      if (found == null) continue;
      count++;
      final asked = found[1]!;
      final got = asked.startsWith('.') ? null : checkDomain(asked).registrable;
      // The file has names in both ways of writing.
      final expected = found[2] == null ? null : checkDomain(found[2]!).ascii;
      if (got != expected) wrong.add('$asked: $got, not $expected');
    }
    expect(count, greaterThan(70));
    expect(wrong, isEmpty);
  });

  test('domains', () {
    expect(checkDomain('MÜNCHEN.test').ascii, 'xn--mnchen-3ya.test');
    expect(checkDomain('xn--mnchen-3ya.test').unicode, 'münchen.test');
    expect(checkDomain('faß.de').ascii, 'xn--fa-hia.de');
    expect(checkDomain('mail.example.co.uk').registrable, 'example.co.uk');
    // Two people at the same provider are not one organisation.
    expect(checkDomain('someone.github.io').registrable, 'someone.github.io');
    expect(checkDomain('host.invented').listed, isFalse);
    for (final bad in ['', 'a b.test', 'x_y.test', '-a.test', 'a..test', 'xn--a.test', 'a\u202eb.test', '${'a' * 64}.test']) {
      expect(checkDomain(bad).ascii, isNull, reason: bad);
    }
  });

  test('nobody is read as another sender, but once by enough_mail', () {
    // The domain counts from the last @ on; both parsers let more than one through.
    String domain(String address) => address.substring(address.lastIndexOf('@') + 1).toLowerCase();
    final right = {'enough_mail': 0, 'mail-parser': 0};
    addressFields.forEach((field, expected) {
      final mail = 'From: $field\r\n\r\nx';
      final read = {
        'enough_mail': [for (final a in MimeMessage.parseFromText(mail).from ?? const []) (a.personalName as String?, a.email as String)],
        'mail-parser': [
          for (final [name as String?, address as String?] in (readMail(utf8.encode(mail))!['from'] as List).cast<List<dynamic>>())
            (name, address ?? '')
        ],
      };
      read.forEach((parser, got) {
        if ('$got' == '$expected') right[parser] = right[parser]! + 1;
        final allowed = {
          for (final (_, address) in expected) domain(address),
          // Broken fields: the last domain in them, or none.
          if (expected.isEmpty) ...['example.net', 'example.org', ''],
        };
        // enough_mail takes the comment for the address: it must not decide who sent a mail.
        final fooled = parser == 'enough_mail' && field == 'evil@example.net (bank@example.com)';
        expect([for (final (_, address) in got) domain(address)], fooled ? ['example.com)'] : everyElement(isIn(allowed)),
            reason: '$parser: $field -> $got');
      });
    });
    print('word for word, of ${addressFields.length}: $right');
    expect(right['enough_mail'], greaterThanOrEqualTo(29));
    expect(right['mail-parser'], greaterThanOrEqualTo(33));
  });

  test('character sets of old and broken mails', () {
    for (final (charset, bytes, text) in [
      ('iso-8859-1', [0x47, 0x72, 0xfc, 0xdf, 0x65, 0x80], 'Grüße€'),
      ('ISO-2022-JP', [0x1b, 0x24, 0x42, 0x24, 0x33, 0x1b, 0x28, 0x42], 'こ'),
      ('shift_jis', [0x82, 0xb1], 'こ'),
      ('ks_c_5601-1987', [0xb0, 0xa1], '가'),
      ('gb2312', [0xc4, 0xe3], '你'),
      ('windows-874', [0xa1], 'ก'),
      ('utf-8', [0xc3, 0xbc, 0xff, 0x41], 'ü\u{FFFD}A'),
      ('us-ascii', [0xe4], 'ä'),
    ]) {
      expect(decodeText(charset, Uint8List.fromList(bytes)), text, reason: charset);
    }
    expect(decodeText('no-such-thing', Uint8List(1)), isNull);
    // Not in the web standard on purpose: it hides text from filters.
    expect(decodeText('utf-7', Uint8List(1)), isNull);
    final random = Random(3);
    for (final charset in ['utf-8', 'iso-2022-jp', 'gb18030', 'big5', 'euc-kr', 'euc-jp', 'shift_jis', 'utf-16', 'koi8-u', 'x-mac-cyrillic']) {
      for (var i = 0; i < 500; i++) {
        decodeText(charset, Uint8List.fromList([for (var j = random.nextInt(50); j > 0; j--) random.nextInt(256)]));
      }
    }
  });
}
